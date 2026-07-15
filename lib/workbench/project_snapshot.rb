# frozen_string_literal: true

require "digest"
require "json"
require_relative "applied_lock"
require_relative "desired_state"
require_relative "path_containment"
require_relative "tree_manifest"

module Workbench
  SnapshotDiagnostic = Struct.new(
    :code,
    :message,
    :path,
    :severity,
    :blocks_apply,
    :input_digest,
    keyword_init: true,
  )
  SnapshotSource = Struct.new(
    :kind,
    :source,
    :name,
    :source_path,
    :status,
    :digest,
    keyword_init: true,
  )
  SnapshotDestination = Struct.new(
    :path,
    :status,
    :type,
    :digest,
    keyword_init: true,
  )
  ProjectSnapshot = Struct.new(
    :catalog_revision,
    :desired_state,
    :lock_state,
    :sources,
    :destinations,
    :diagnostics,
    :revision,
    :apply_blocked,
    keyword_init: true,
  )

  class ProjectSnapshotBuilder
    BUNDLE_COMPONENTS = %w[install.sh skills agents].freeze

    def initialize(project_root:, catalog:, additional_desired_state: nil)
      @catalog = catalog
      @paths = PathContainment.new(project_root: project_root)
      @additional_desired_state = additional_desired_state
      @diagnostics = []
    end

    def build
      desired_state = read_desired_state
      lock_state = read_lock_state
      sources = snapshot_sources(desired_state, @additional_desired_state)
      destinations = snapshot_destinations(desired_state, @additional_desired_state, lock_state)
      diagnostics = @diagnostics.sort_by do |diagnostic|
        [diagnostic.code, diagnostic.path.to_s, diagnostic.message]
      end.freeze
      apply_blocked = diagnostics.any?(&:blocks_apply)
      revision = revision_for(
        desired_state: desired_state,
        lock_state: lock_state,
        sources: sources,
        destinations: destinations,
        diagnostics: diagnostics,
        apply_blocked: apply_blocked,
      )

      ProjectSnapshot.new(
        catalog_revision: @catalog.revision,
        desired_state: desired_state,
        lock_state: lock_state,
        sources: sources.freeze,
        destinations: destinations.freeze,
        diagnostics: diagnostics,
        revision: revision,
        apply_blocked: apply_blocked,
      ).freeze
    end

    private

    def read_desired_state
      content = read_optional_file(@paths.desired_state_file, "desired state")
      return DesiredState.new(skills: [], bundles: []).freeze if content.nil?

      Workbench.parse_desired_state(content, catalog: @catalog, path: ".agent/skills.yaml")
    rescue Workbench::DesiredStateError, Workbench::PathContainmentError, SystemCallError, ArgumentError => error
      add_input_diagnostic("invalid_desired_state", error, ".agent/skills.yaml", content)
      nil
    end

    def read_lock_state
      content = read_optional_file(@paths.lock_file, "applied lock")
      return AppliedLock.empty if content.nil?

      AppliedLock.parse(content, path: ".agent/skills-lock.yaml")
    rescue Workbench::AppliedLockError, Workbench::PathContainmentError, SystemCallError, ArgumentError => error
      add_input_diagnostic("invalid_applied_lock", error, ".agent/skills-lock.yaml", content)
      nil
    end

    def read_optional_file(path, label)
      flags = File::RDONLY | File::NOFOLLOW
      File.open(path, flags) do |file|
        stat = file.stat
        raise ArgumentError, "#{label} is not a regular file" unless stat.file?

        file.set_encoding(Encoding::UTF_8)
        file.read
      end
    rescue Errno::ENOENT
      nil
    end

    def add_input_diagnostic(code, error, path, content)
      @diagnostics << SnapshotDiagnostic.new(
        code: code,
        message: error.message,
        path: path,
        severity: "error",
        blocks_apply: true,
        input_digest: content && digest_string(content),
      ).freeze
    end

    def snapshot_sources(*desired_states)
      items = desired_states.compact.flat_map do |desired_state|
        desired_state.skills.map { |item| ["skill", item] } +
          desired_state.bundles.map { |item| ["bundle", item] }
      end
      items.uniq! { |kind, item| [kind, item.source, item.name] }
      items.map do |kind, item|
        snapshot_source(kind, item)
      end.sort_by { |source| [source.kind, source.source, source.name] }
    end

    def snapshot_source(kind, item)
      catalog_item = item.catalog_item
      unless catalog_item
        return SnapshotSource.new(
          kind: kind,
          source: item.source,
          name: item.name,
          source_path: nil,
          status: "missing",
          digest: nil,
        ).freeze
      end

      source_path = kind == "skill" ? "skills/#{catalog_item.source_directory}" : "install.sh"
      digest = if kind == "skill"
        TreeManifest.build(catalog_item.path).digest
      else
        bundle_digest(catalog_item.path)
      end
      SnapshotSource.new(
        kind: kind,
        source: item.source,
        name: item.name,
        source_path: source_path,
        status: "available",
        digest: digest,
      ).freeze
    rescue Workbench::TreeManifestError, SystemCallError, ArgumentError => error
      @diagnostics << SnapshotDiagnostic.new(
        code: "invalid_source_state",
        message: error.message,
        path: "#{item.source}/#{item.name}",
        severity: "error",
        blocks_apply: true,
        input_digest: nil,
      ).freeze
      SnapshotSource.new(
        kind: kind,
        source: item.source,
        name: item.name,
        source_path: source_path,
        status: "invalid",
        digest: nil,
      ).freeze
    end

    def bundle_digest(root)
      stat = File.lstat(root)
      raise ArgumentError, "bundle root is not a real directory" unless stat.directory? && !stat.symlink?
      root = File.realpath(root)

      payload = BUNDLE_COMPONENTS.map do |component|
        path = File.join(root, component)
        if component == "install.sh"
          file_stat = File.lstat(path)
          raise ArgumentError, "bundle installer is not a regular file" unless file_stat.file? && !file_stat.symlink?

          {
            "path" => component,
            "type" => "file",
            "executable_bits" => file_stat.mode & 0o111,
            "content_digest" => digest_file(path, file_stat),
          }
        else
          manifest = TreeManifest.build(path)
          { "path" => component, "type" => "directory", "digest" => manifest.digest }
        end
      end
      digest_json(
        "manifest_version" => TreeManifest::MANIFEST_VERSION,
        "hash_algorithm" => TreeManifest::HASH_ALGORITHM,
        "entries" => payload,
      )
    end

    def snapshot_destinations(desired_state, additional_desired_state, lock_state)
      relative_paths = []
      [desired_state, additional_desired_state].compact.each do |state|
        relative_paths.concat(state.skills.map { |item| ".agents/skills/#{item.name}" })
        relative_paths.concat(state.bundles.map { |item| ".agents/skills/#{item.name}" })
      end
      relative_paths.concat(lock_state.entries.flat_map(&:owned_paths)) if lock_state

      relative_paths.uniq.sort.map { |path| snapshot_destination(path) }
    end

    def snapshot_destination(relative_path)
      path = @paths.removal_target(relative_path)
      stat = File.lstat(path)
      if stat.directory?
        type = "directory"
        digest = TreeManifest.build(path).digest
      elsif stat.file?
        type = "file"
        digest = digest_json(
          "type" => type,
          "executable_bits" => stat.mode & 0o111,
          "content_digest" => digest_file(path, stat),
        )
      else
        raise ArgumentError, "destination has an unsupported type"
      end

      SnapshotDestination.new(
        path: relative_path,
        status: "present",
        type: type,
        digest: digest,
      ).freeze
    rescue Errno::ENOENT
      SnapshotDestination.new(
        path: relative_path,
        status: "absent",
        type: nil,
        digest: nil,
      ).freeze
    rescue Workbench::PathContainmentError, Workbench::TreeManifestError, SystemCallError, ArgumentError => error
      @diagnostics << SnapshotDiagnostic.new(
        code: "invalid_destination_state",
        message: error.message,
        path: relative_path,
        severity: "error",
        blocks_apply: true,
        input_digest: nil,
      ).freeze
      SnapshotDestination.new(
        path: relative_path,
        status: "invalid",
        type: nil,
        digest: nil,
      ).freeze
    end

    def digest_file(path, expected_stat)
      digest = Digest::SHA256.new
      flags = File::RDONLY | File::BINARY | File::NOFOLLOW
      File.open(path, flags) do |file|
        opened_stat = file.stat
        unless opened_stat.file? && opened_stat.dev == expected_stat.dev && opened_stat.ino == expected_stat.ino
          raise ArgumentError, "file changed while being read: #{path}"
        end
        while (chunk = file.read(64 * 1024))
          digest << chunk
        end
      end
      "sha256:#{digest.hexdigest}"
    end

    def revision_for(desired_state:, lock_state:, sources:, destinations:, diagnostics:, apply_blocked:)
      payload = {
        "catalog_revision" => @catalog.revision,
        "desired_state" => desired_payload(desired_state),
        "lock_state" => lock_payload(lock_state),
        "sources" => sources.map(&:to_h),
        "destinations" => destinations.map(&:to_h),
        "diagnostics" => diagnostics.map(&:to_h),
        "apply_blocked" => apply_blocked,
      }
      digest_json(payload)
    end

    def desired_payload(state)
      return nil unless state

      {
        "skills" => state.skills.map { |item| [item.source, item.name] },
        "bundles" => state.bundles.map { |item| [item.source, item.name] },
      }
    end

    def lock_payload(state)
      return nil unless state

      {
        "version" => state.version,
        "hash_algorithm" => state.hash_algorithm,
        "manifest_version" => state.manifest_version,
        "entries" => state.entries.map(&:to_h),
      }
    end

    def digest_string(content)
      "sha256:#{Digest::SHA256.hexdigest(content)}"
    end

    def digest_json(payload)
      "sha256:#{Digest::SHA256.hexdigest(JSON.generate(payload))}"
    end
  end

  def self.build_project_snapshot(project_root:, catalog:, additional_desired_state: nil)
    ProjectSnapshotBuilder.new(
      project_root: project_root,
      catalog: catalog,
      additional_desired_state: additional_desired_state,
    ).build
  end
end
