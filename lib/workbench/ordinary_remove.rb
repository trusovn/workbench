# frozen_string_literal: true

require "fileutils"
require_relative "applied_lock"
require_relative "errors"
require_relative "path_containment"

module Workbench
  OrdinaryRemoveResult = Struct.new(
    :action,
    :destination,
    :destination_was_present,
    :lock_entry,
    keyword_init: true,
  )

  class OrdinaryRemove
    def initialize(project_root:)
      @paths = PathContainment.new(project_root: project_root)
    rescue PathContainmentError => error
      raise OrdinaryRemoveError, "ordinary remove validation failed: #{error.message}"
    end

    def remove(lock_entry)
      entry = validate_lock_entry!(lock_entry)
      relative_path = entry.owned_paths.fetch(0)
      destination = validated_destination(entry, relative_path)
      destination_was_present = remove_destination(destination)
      verify_absent!(destination)

      OrdinaryRemoveResult.new(
        action: "remove",
        destination: relative_path,
        destination_was_present: destination_was_present,
        lock_entry: entry,
      ).freeze
    rescue OrdinaryRemoveError
      raise
    rescue AppliedLockError, PathContainmentError, SystemCallError, NoMethodError => error
      raise OrdinaryRemoveError, "ordinary remove validation failed: #{error.message}"
    end

    private

    def validate_lock_entry!(lock_entry)
      state = AppliedLock::State.new(
        version: AppliedLock::VERSION,
        hash_algorithm: TreeManifest::HASH_ALGORITHM,
        manifest_version: TreeManifest::MANIFEST_VERSION,
        entries: [lock_entry],
      )
      entry = AppliedLock.parse(AppliedLock.serialize(state)).entries.fetch(0)
      unless entry.kind == "skill"
        raise OrdinaryRemoveError, "ordinary remove requires a skill lock entry"
      end

      entry
    end

    def validated_destination(entry, relative_path)
      destination = @paths.removal_target(relative_path)
      expected = @paths.ordinary_skill_destination(entry.name)
      unless destination == expected
        raise OrdinaryRemoveError, "owned path is not the ordinary skill destination"
      end

      destination
    end

    def remove_destination(destination)
      stat = File.lstat(destination)
      if stat.directory? && !stat.symlink?
        FileUtils.remove_entry_secure(destination)
      elsif stat.file? && !stat.symlink?
        File.unlink(destination)
      else
        raise OrdinaryRemoveError, "owned destination has an unsafe type: #{destination}"
      end
      true
    rescue Errno::ENOENT
      false
    end

    def verify_absent!(destination)
      File.lstat(destination)
      raise OrdinaryRemoveError, "owned destination is still present after removal"
    rescue Errno::ENOENT
      nil
    end
  end
end
