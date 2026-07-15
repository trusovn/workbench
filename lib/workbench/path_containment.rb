# frozen_string_literal: true

require_relative "errors"

module Workbench
  class PathContainment
    def initialize(project_root:)
      @project_root = File.realpath(project_root)
      root_stat = File.lstat(@project_root)
      raise PathContainmentError, "project root is not a real directory" unless root_stat.directory? && !root_stat.symlink?
    rescue SystemCallError => error
      raise PathContainmentError, "cannot inspect project root: #{error.message}"
    end

    def agent_directory
      contained_path(".agent", expected: :directory)
    end

    def desired_state_file
      contained_path(".agent/skills.yaml", expected: :file)
    end

    def lock_file
      contained_path(".agent/skills-lock.yaml", expected: :file)
    end

    def ordinary_skill_destination(skill_name)
      validate_component!(skill_name, "skill name")
      contained_path(File.join(".agents", "skills", skill_name), expected: :entry)
    end

    def ordinary_skill_staging_path(skill_name, staging_name)
      validate_component!(skill_name, "skill name")
      validate_component!(staging_name, "staging name")
      if staging_name == skill_name
        raise PathContainmentError, "staging path must differ from the destination"
      end

      contained_path(File.join(".agents", "skills", staging_name), expected: :directory)
    end

    def removal_target(project_relative_path)
      contained_path(project_relative_path, expected: :entry)
    end

    private

    def contained_path(relative_path, expected:)
      components = validate_relative_path!(relative_path)
      absolute_path = File.join(@project_root, *components)
      current = @project_root
      nearest_existing = @project_root

      components.each_with_index do |component, index|
        current = File.join(current, component)
        stat = File.lstat(current)
        final = index == components.length - 1

        raise PathContainmentError, "symlinked management path: #{relative_path}" if stat.symlink?

        if final
          validate_final_type!(stat, expected, relative_path)
        elsif !stat.directory?
          raise PathContainmentError, "management ancestor is not a directory: #{relative_path}"
        end

        nearest_existing = current
      rescue Errno::ENOENT
        break
      rescue SystemCallError => error
        raise PathContainmentError, "cannot inspect management path #{relative_path}: #{error.message}"
      end

      existing_real = File.realpath(nearest_existing)
      unless contained_or_root?(existing_real)
        raise PathContainmentError, "management path escapes project root: #{relative_path}"
      end

      absolute_path
    rescue SystemCallError => error
      raise PathContainmentError, "cannot resolve management path #{relative_path}: #{error.message}"
    end

    def validate_relative_path!(relative_path)
      unless relative_path.is_a?(String) && !relative_path.empty?
        raise PathContainmentError, "management path must be a non-empty relative path"
      end
      if relative_path.include?("\0")
        raise PathContainmentError, "management path contains a null byte"
      end
      if relative_path.start_with?(File::SEPARATOR) ||
          (File::ALT_SEPARATOR && relative_path.start_with?(File::ALT_SEPARATOR))
        raise PathContainmentError, "management path must be relative: #{relative_path}"
      end

      components = relative_path.split(File::SEPARATOR, -1)
      if components.any? { |component| component.empty? || component == "." || component == ".." }
        raise PathContainmentError, "management path contains an unsafe component: #{relative_path}"
      end

      components
    end

    def validate_component!(component, label)
      components = validate_relative_path!(component)
      return if components.length == 1

      raise PathContainmentError, "#{label} must be one path component"
    end

    def validate_final_type!(stat, expected, relative_path)
      valid = case expected
      when :directory
        stat.directory?
      when :file
        stat.file?
      when :entry
        stat.directory? || stat.file?
      else
        false
      end
      return if valid

      raise PathContainmentError, "management path has an unsafe type: #{relative_path}"
    end

    def contained_or_root?(path)
      path == @project_root || path.start_with?(@project_root + File::SEPARATOR)
    end
  end
end
