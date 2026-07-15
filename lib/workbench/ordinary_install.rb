# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "errors"
require_relative "path_containment"
require_relative "tree_manifest"

module Workbench
  OrdinaryInstallResult = Struct.new(
    :action,
    :destination,
    :source_digest,
    :installed_digest,
    :lock_entry,
    keyword_init: true,
  )

  class OrdinaryInstall
    def self.destination_digest(path)
      stat = File.lstat(path)
      if stat.directory? && !stat.symlink?
        TreeManifest.build(path).digest
      elsif stat.file? && !stat.symlink?
        content_digest = Digest::SHA256.new
        flags = File::RDONLY | File::BINARY | File::NOFOLLOW
        File.open(path, flags) do |file|
          opened_stat = file.stat
          unless opened_stat.file? && opened_stat.dev == stat.dev && opened_stat.ino == stat.ino
            raise OrdinaryInstallError, "destination changed while being read: #{path}"
          end
          while (chunk = file.read(64 * 1024))
            content_digest << chunk
          end
        end
        payload = {
          "type" => "file",
          "executable_bits" => stat.mode & 0o111,
          "content_digest" => "sha256:#{content_digest.hexdigest}",
        }
        "sha256:#{Digest::SHA256.hexdigest(JSON.generate(payload))}"
      else
        raise OrdinaryInstallError, "destination has an unsafe type: #{path}"
      end
    rescue SystemCallError, JSON::GeneratorError => error
      raise OrdinaryInstallError, "cannot inspect destination #{path}: #{error.message}"
    end

    def initialize(project_root:, copier: nil)
      @paths = PathContainment.new(project_root: project_root)
      @copier = copier || lambda do |source, staged|
        FileUtils.copy_entry(source, staged, true, false, false)
      end
    end

    def install(action)
      validate_action!(action)
      source = action.package_path
      expected_source_digest = action.source_digest
      destination = @paths.ordinary_skill_destination(action.name)
      unless action.destination == ".agents/skills/#{action.name}"
        raise OrdinaryInstallError, "ordinary action destination does not match its skill name"
      end

      verify_source!(source, expected_source_digest)
      verify_destination!(action)

      created_directories = []
      staged = nil
      succeeded = false
      begin
        parent = prepare_destination_parent!(destination, created_directories)
        staged = create_staging_directory!(action.name, parent)
        @copier.call(source, staged)
        verify_staged!(staged, expected_source_digest)
        verify_source!(source, expected_source_digest)
        verify_destination!(action)

        remove_destination!(destination) if action.action == "update"
        File.rename(staged, destination)
        staged = nil

        installed_digest = TreeManifest.build(destination).digest
        unless installed_digest == expected_source_digest
          raise OrdinaryInstallError, "installed skill digest does not match the canonical source"
        end

        succeeded = true
        OrdinaryInstallResult.new(
          action: action.action,
          destination: action.destination,
          source_digest: expected_source_digest,
          installed_digest: installed_digest,
          lock_entry: action.lock_entry,
        ).freeze
      rescue OrdinaryInstallError
        raise
      rescue PathContainmentError, TreeManifestError, SystemCallError, IOError => error
        raise OrdinaryInstallError, "ordinary #{action.action} failed for #{action.name}: #{error.message}"
      ensure
        cleanup_staging(staged)
        cleanup_created_directories(created_directories) unless succeeded
      end
    rescue PathContainmentError, TreeManifestError, SystemCallError, ArgumentError => error
      raise OrdinaryInstallError, "ordinary install validation failed: #{error.message}"
    end

    private

    def validate_action!(action)
      unless %w[add update].include?(action.action)
        raise OrdinaryInstallError, "ordinary install accepts only add or update actions"
      end
      unless action.package_path.is_a?(String) && action.source_digest.is_a?(String)
        raise OrdinaryInstallError, "ordinary action is missing canonical source identity"
      end
      if action.action == "add" && action.destination_digest
        raise OrdinaryInstallError, "add action must expect an absent destination"
      end
      if action.action == "update" && !action.destination_digest.is_a?(String)
        raise OrdinaryInstallError, "update action must include the expected destination digest"
      end
    rescue NoMethodError => error
      raise OrdinaryInstallError, "invalid ordinary action: #{error.message}"
    end

    def verify_source!(source, expected_digest)
      actual_digest = TreeManifest.build(source).digest
      return if actual_digest == expected_digest

      raise OrdinaryInstallError, "canonical source changed before installation"
    end

    def verify_destination!(action)
      destination = @paths.ordinary_skill_destination(action.name)
      File.lstat(destination)
      if action.action == "add"
        raise OrdinaryInstallError, "add destination is no longer absent"
      end

      actual_digest = self.class.destination_digest(destination)
      return if actual_digest == action.destination_digest

      raise OrdinaryInstallError, "update destination changed before installation"
    rescue Errno::ENOENT
      return if action.action == "add"

      raise OrdinaryInstallError, "update destination is no longer present"
    end

    def prepare_destination_parent!(destination, created_directories)
      [".agents", ".agents/skills"].each do |relative_path|
        path = @paths.removal_target(relative_path)
        begin
          stat = File.lstat(path)
          unless stat.directory? && !stat.symlink?
            raise OrdinaryInstallError, "management ancestor is not a real directory: #{relative_path}"
          end
        rescue Errno::ENOENT
          Dir.mkdir(path)
          created_directories << path
        end
        @paths.removal_target(relative_path)
      end
      File.dirname(destination)
    end

    def create_staging_directory!(skill_name, parent)
      staged = Dir.mktmpdir([".#{skill_name}-stage-", ""], parent)
      validated = @paths.ordinary_skill_staging_path(skill_name, File.basename(staged))
      unless staged == validated
        raise OrdinaryInstallError, "staging path did not resolve to the expected sibling"
      end
      staged
    rescue StandardError
      cleanup_staging(staged)
      raise
    end

    def verify_staged!(staged, expected_digest)
      actual_digest = TreeManifest.build(staged).digest
      return if actual_digest == expected_digest

      raise OrdinaryInstallError, "staged skill digest does not match the canonical source"
    end

    def remove_destination!(destination)
      stat = File.lstat(destination)
      if stat.directory? && !stat.symlink?
        FileUtils.remove_entry_secure(destination)
      elsif stat.file? && !stat.symlink?
        File.unlink(destination)
      else
        raise OrdinaryInstallError, "destination has an unsafe type: #{destination}"
      end
    end

    def cleanup_staging(staged)
      return unless staged

      stat = File.lstat(staged)
      FileUtils.remove_entry_secure(staged) if stat.directory? && !stat.symlink?
    rescue SystemCallError
      nil
    end

    def cleanup_created_directories(paths)
      paths.reverse_each do |path|
        Dir.rmdir(path)
      rescue SystemCallError
        nil
      end
    end
  end
end
