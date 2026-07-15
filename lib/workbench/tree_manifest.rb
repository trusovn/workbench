# frozen_string_literal: true

require "digest"
require "json"
require_relative "errors"

module Workbench
  ManifestEntry = Struct.new(
    :path,
    :type,
    :executable_bits,
    :link_target,
    :content_digest,
    keyword_init: true,
  )
  ManifestResult = Struct.new(
    :manifest_version,
    :hash_algorithm,
    :entries,
    :digest,
    keyword_init: true,
  )

  class TreeManifest
    MANIFEST_VERSION = 1
    HASH_ALGORITHM = "sha256"
    DIGEST_PREFIX = "#{HASH_ALGORITHM}:"

    def self.build(root)
      new(root).build
    end

    def initialize(root)
      @root = File.expand_path(root)
    end

    def build
      validate_root!
      entries = collect_entries.freeze
      payload = {
        "manifest_version" => MANIFEST_VERSION,
        "hash_algorithm" => HASH_ALGORITHM,
        "entries" => entries.map { |entry| entry_payload(entry) },
      }
      digest = DIGEST_PREFIX + Digest::SHA256.hexdigest(JSON.generate(payload))

      ManifestResult.new(
        manifest_version: MANIFEST_VERSION,
        hash_algorithm: HASH_ALGORITHM,
        entries: entries,
        digest: digest,
      ).freeze
    rescue SystemCallError, JSON::GeneratorError => error
      raise TreeManifestError, "cannot compute tree manifest for #{@root}: #{error.message}"
    end

    private

    def validate_root!
      stat = File.lstat(@root)
      unless stat.directory? && !stat.symlink?
        raise TreeManifestError, "tree root must be a real directory: #{@root}"
      end

      @root = File.realpath(@root)
    end

    def collect_entries
      entries = [entry_for(@root, ".", File.lstat(@root))]
      pending = Dir.children(@root).sort.map { |name| [File.join(@root, name), [name]] }

      until pending.empty?
        absolute_path, components = pending.shift
        stat = File.lstat(absolute_path)
        relative_path = components.join("/")
        entries << entry_for(absolute_path, relative_path, stat)

        next unless stat.directory?

        children = Dir.children(absolute_path).sort.map do |name|
          [File.join(absolute_path, name), components + [name]]
        end
        pending = children + pending
      end

      entries.freeze
    end

    def entry_for(absolute_path, relative_path, stat)
      attributes = {
        path: relative_path,
        executable_bits: stat.mode & 0o111,
      }

      entry = if stat.directory?
        ManifestEntry.new(**attributes, type: "directory")
      elsif stat.file?
        ManifestEntry.new(
          **attributes,
          type: "file",
          content_digest: digest_file(absolute_path, stat),
        )
      elsif stat.symlink?
        target = File.readlink(absolute_path)
        validate_link_target!(absolute_path, relative_path, target)
        ManifestEntry.new(**attributes, type: "symlink", link_target: target)
      else
        raise TreeManifestError, "unsupported tree entry type: #{relative_path}"
      end

      entry.freeze
    end

    def digest_file(path, expected_stat)
      digest = Digest::SHA256.new
      flags = File::RDONLY | File::BINARY | File::NOFOLLOW
      File.open(path, flags) do |file|
        opened_stat = file.stat
        unless opened_stat.file? && opened_stat.dev == expected_stat.dev && opened_stat.ino == expected_stat.ino
          raise TreeManifestError, "tree entry changed while being read: #{path}"
        end

        while (chunk = file.read(64 * 1024))
          digest << chunk
        end
      end
      DIGEST_PREFIX + digest.hexdigest
    end

    def validate_link_target!(path, relative_path, target)
      if target.start_with?(File::SEPARATOR) ||
          (File::ALT_SEPARATOR && target.start_with?(File::ALT_SEPARATOR))
        raise TreeManifestError, "tree symlink target must be relative: #{relative_path}"
      end

      expanded_target = File.expand_path(target, File.dirname(path))
      return if expanded_target == @root || expanded_target.start_with?(@root + File::SEPARATOR)

      raise TreeManifestError, "tree symlink target escapes the root: #{relative_path}"
    end

    def entry_payload(entry)
      {
        "path" => entry.path,
        "type" => entry.type,
        "executable_bits" => entry.executable_bits,
        "link_target" => entry.link_target,
        "content_digest" => entry.content_digest,
      }
    end
  end
end
