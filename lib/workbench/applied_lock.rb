# frozen_string_literal: true

require "tempfile"
require "yaml"
require_relative "errors"
require_relative "path_containment"
require_relative "source_registry"
require_relative "tree_manifest"

module Workbench
  module AppliedLock
    VERSION = 1
    ENTRY_KINDS = %w[skill bundle].freeze
    TOP_LEVEL_KEYS = %w[version hash_algorithm manifest_version entries].freeze
    COMMON_ENTRY_KEYS = %w[kind source name source_path owned_paths source_digest].freeze
    SKILL_ENTRY_KEYS = (COMMON_ENTRY_KEYS + %w[installed_digest]).freeze
    BUNDLE_ENTRY_KEYS = COMMON_ENTRY_KEYS
    DIGEST_PATTERN = /\Asha256:[0-9a-f]{64}\z/.freeze

    Entry = Struct.new(
      :kind,
      :source,
      :name,
      :source_path,
      :owned_paths,
      :source_digest,
      :installed_digest,
      keyword_init: true,
    )
    State = Struct.new(:version, :hash_algorithm, :manifest_version, :entries, keyword_init: true)

    def self.empty
      State.new(
        version: VERSION,
        hash_algorithm: TreeManifest::HASH_ALGORITHM,
        manifest_version: TreeManifest::MANIFEST_VERSION,
        entries: [],
      ).freeze
    end

    def self.parse(content, path: nil)
      location = path || "applied lock"
      document = Workbench.safe_load(content, filepath: path)
      lock_error(location, "expected a mapping") unless document.is_a?(Hash)
      validate_exact_keys(document, TOP_LEVEL_KEYS, location)

      unless document["version"] == VERSION
        lock_error(location, "unsupported version #{document['version'].inspect}")
      end
      unless document["hash_algorithm"] == TreeManifest::HASH_ALGORITHM
        lock_error(location, "unsupported hash algorithm #{document['hash_algorithm'].inspect}")
      end
      unless document["manifest_version"] == TreeManifest::MANIFEST_VERSION
        lock_error(location, "unsupported manifest version #{document['manifest_version'].inspect}")
      end

      raw_entries = document["entries"]
      lock_error(location, "entries: expected a sequence") unless raw_entries.is_a?(Array)
      entries = raw_entries.each_with_index.map do |raw_entry, index|
        parse_entry(raw_entry, index, location)
      end
      validate_uniqueness(entries, location)

      State.new(
        version: VERSION,
        hash_algorithm: TreeManifest::HASH_ALGORITHM,
        manifest_version: TreeManifest::MANIFEST_VERSION,
        entries: canonical_entries(entries).freeze,
      ).freeze
    rescue Workbench::YamlError => error
      raise Workbench::AppliedLockError, error.message
    end

    def self.serialize(state)
      normalized = normalize_state(state)
      YAML.dump(
        "version" => VERSION,
        "hash_algorithm" => TreeManifest::HASH_ALGORITHM,
        "manifest_version" => TreeManifest::MANIFEST_VERSION,
        "entries" => normalized.entries.map { |entry| serialize_entry(entry) },
      )
    end

    class Store
      def initialize(project_root:)
        @containment = PathContainment.new(project_root: project_root)
      rescue Workbench::PathContainmentError => error
        raise Workbench::AppliedLockError, error.message
      end

      def read
        path = lock_path
        flags = File::RDONLY | File::NOFOLLOW
        content = File.open(path, flags) do |file|
          stat = file.stat
          raise Workbench::AppliedLockError, "applied lock is not a regular file: #{path}" unless stat.file?

          file.set_encoding(Encoding::UTF_8)
          file.read
        end
        AppliedLock.parse(content, path: path)
      rescue Errno::ENOENT
        AppliedLock.empty
      rescue Workbench::AppliedLockError
        raise
      rescue SystemCallError, ArgumentError => error
        raise Workbench::AppliedLockError, "cannot read applied lock: #{error.message}"
      end

      def write(state)
        content = AppliedLock.serialize(state)
        directory = agent_directory
        directory_stat = File.lstat(directory)
        unless directory_stat.directory? && !directory_stat.symlink?
          raise Workbench::AppliedLockError, "applied lock directory is not a real directory: #{directory}"
        end

        temporary = Tempfile.new(["skills-lock-", ".tmp"], directory)
        begin
          temporary.binmode
          temporary.write(content)
          temporary.flush
          temporary.fsync
          destination = lock_path
          File.rename(temporary.path, destination)
        ensure
          temporary.close!
        end

        state
      rescue Workbench::AppliedLockError
        raise
      rescue Workbench::PathContainmentError, SystemCallError => error
        raise Workbench::AppliedLockError, "cannot write applied lock: #{error.message}"
      end

      private

      def agent_directory
        @containment.agent_directory
      rescue Workbench::PathContainmentError => error
        raise Workbench::AppliedLockError, error.message
      end

      def lock_path
        @containment.lock_file
      rescue Workbench::PathContainmentError => error
        raise Workbench::AppliedLockError, error.message
      end
    end

    def self.parse_entry(raw_entry, index, location)
      entry_location = "entries[#{index}]"
      lock_error(location, "#{entry_location}: expected a mapping") unless raw_entry.is_a?(Hash)

      kind = raw_entry["kind"]
      unless ENTRY_KINDS.include?(kind)
        lock_error(location, "#{entry_location}: unknown kind #{kind.inspect}")
      end
      allowed_keys = kind == "skill" ? SKILL_ENTRY_KEYS : BUNDLE_ENTRY_KEYS
      validate_exact_keys(raw_entry, allowed_keys, location, prefix: entry_location)

      source = non_empty_string(raw_entry["source"], "source", entry_location, location)
      name = non_empty_string(raw_entry["name"], "name", entry_location, location)
      source_path = clean_relative_path(raw_entry["source_path"], "source_path", entry_location, location)
      owned_paths = parse_owned_paths(raw_entry["owned_paths"], kind, name, entry_location, location)
      source_digest = digest(raw_entry["source_digest"], "source_digest", entry_location, location)
      installed_digest = if kind == "skill"
        digest(raw_entry["installed_digest"], "installed_digest", entry_location, location)
      end

      Entry.new(
        kind: kind,
        source: source,
        name: name,
        source_path: source_path,
        owned_paths: owned_paths.freeze,
        source_digest: source_digest,
        installed_digest: installed_digest,
      ).freeze
    end
    private_class_method :parse_entry

    def self.parse_owned_paths(value, kind, name, entry_location, location)
      unless value.is_a?(Array) && !value.empty?
        lock_error(location, "#{entry_location}: owned_paths must be a non-empty sequence")
      end

      paths = value.each_with_index.map do |path, index|
        clean = clean_relative_path(path, "owned_paths[#{index}]", entry_location, location)
        valid = if kind == "skill"
          clean == ".agents/skills/#{name}"
        else
          bundle_owned_path?(clean, name)
        end
        lock_error(location, "#{entry_location}: invalid owned path #{clean.inspect} for #{kind} '#{name}'") unless valid
        clean
      end
      if paths.uniq.length != paths.length
        lock_error(location, "#{entry_location}: duplicate owned path")
      end
      if kind == "skill" && paths.length != 1
        lock_error(location, "#{entry_location}: a skill must own exactly one destination")
      end

      paths.sort
    end
    private_class_method :parse_owned_paths

    def self.bundle_owned_path?(path, name)
      components = path.split("/")
      return true if components == [".agents", "skills", name]

      components.length == 3 &&
        components[0, 2] == [".codex", "agents"] &&
        components[2].start_with?("#{name}-")
    end
    private_class_method :bundle_owned_path?

    def self.clean_relative_path(value, field, entry_location, location)
      unless value.is_a?(String) && !value.empty? && !value.include?("\0") && !value.include?("\\")
        lock_error(location, "#{entry_location}: #{field} must be a clean relative path")
      end
      components = value.split("/", -1)
      if value.start_with?("/") || components.any? { |component| component.empty? || component == "." || component == ".." }
        lock_error(location, "#{entry_location}: #{field} must be a clean relative path")
      end

      value
    end
    private_class_method :clean_relative_path

    def self.non_empty_string(value, field, entry_location, location)
      unless value.is_a?(String) && !value.empty?
        lock_error(location, "#{entry_location}: #{field} must be a non-empty string")
      end
      value
    end
    private_class_method :non_empty_string

    def self.digest(value, field, entry_location, location)
      unless value.is_a?(String) && DIGEST_PATTERN.match?(value)
        lock_error(location, "#{entry_location}: #{field} must be a sha256 digest")
      end
      value
    end
    private_class_method :digest

    def self.validate_uniqueness(entries, location)
      identities = {}
      owners = {}
      entries.each_with_index do |entry, index|
        identity = [entry.kind, entry.source, entry.name]
        lock_error(location, "entries[#{index}]: duplicate entry") if identities[identity]
        identities[identity] = true

        entry.owned_paths.each do |path|
          if owners.key?(path)
            lock_error(location, "entries[#{index}]: path #{path.inspect} is owned by multiple entries")
          end
          owners[path] = identity
        end
      end
    end
    private_class_method :validate_uniqueness

    def self.validate_exact_keys(mapping, allowed, location, prefix: nil)
      unknown = mapping.keys - allowed
      missing = allowed - mapping.keys
      label = prefix ? "#{prefix}: " : ""
      unless unknown.empty?
        lock_error(location, "#{label}unknown keys: #{unknown.map(&:to_s).sort.join(', ')}")
      end
      lock_error(location, "#{label}missing key: #{missing.first}") unless missing.empty?
    end
    private_class_method :validate_exact_keys

    def self.normalize_state(state)
      unless state.respond_to?(:version) && state.respond_to?(:hash_algorithm) &&
          state.respond_to?(:manifest_version) && state.respond_to?(:entries)
        lock_error("applied lock", "expected an applied lock state")
      end

      raw_entries = state.entries
      lock_error("applied lock", "entries: expected a sequence") unless raw_entries.is_a?(Array)
      raw = {
        "version" => state.version,
        "hash_algorithm" => state.hash_algorithm,
        "manifest_version" => state.manifest_version,
        "entries" => raw_entries.map do |entry|
          result = {
            "kind" => entry.kind,
            "source" => entry.source,
            "name" => entry.name,
            "source_path" => entry.source_path,
            "owned_paths" => entry.owned_paths,
            "source_digest" => entry.source_digest,
          }
          result["installed_digest"] = entry.installed_digest if entry.kind == "skill"
          result
        end,
      }
      parse(YAML.dump(raw))
    end
    private_class_method :normalize_state

    def self.canonical_entries(entries)
      entries.sort_by { |entry| [entry.kind, entry.source, entry.name] }
    end
    private_class_method :canonical_entries

    def self.serialize_entry(entry)
      serialized = {
        "kind" => entry.kind,
        "source" => entry.source,
        "name" => entry.name,
        "source_path" => entry.source_path,
        "owned_paths" => entry.owned_paths,
        "source_digest" => entry.source_digest,
      }
      serialized["installed_digest"] = entry.installed_digest if entry.kind == "skill"
      serialized
    end
    private_class_method :serialize_entry

    def self.lock_error(location, message)
      raise Workbench::AppliedLockError, "#{location}: #{message}"
    end
    private_class_method :lock_error
  end
end
