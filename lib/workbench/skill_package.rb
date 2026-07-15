# frozen_string_literal: true

require_relative "source_registry"

module Workbench
  SkillDiagnostic = Struct.new(:code, :message, :path, :severity, keyword_init: true)
  SkillPackage = Struct.new(
    :source,
    :source_directory,
    :path,
    :name,
    :description,
    :diagnostics,
    keyword_init: true,
  )
  SkillPackageScan = Struct.new(:packages, :diagnostics, keyword_init: true)

  SKILL_NAME_PATTERN = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/.freeze

  def self.discover_skill_packages(source_name:, source_root:)
    packages = []
    diagnostics = []
    skills_path = File.join(File.realpath(source_root), "skills")

    begin
      skills_stat = File.lstat(skills_path)
    rescue Errno::ENOENT
      return SkillPackageScan.new(packages: packages, diagnostics: diagnostics)
    end
    unless skills_stat.directory?
      diagnostics << skill_diagnostic(
        "unsafe_skills_directory",
        "skills path must be a real directory",
        skills_path,
      )
      return SkillPackageScan.new(packages: packages, diagnostics: diagnostics)
    end

    Dir.children(skills_path).sort.each do |source_directory|
      package_path = File.join(skills_path, source_directory)
      package_stat = File.lstat(package_path)

      if package_stat.symlink?
        diagnostics << skill_diagnostic(
          "unsafe_package_directory",
          "package directory must not be a symlink",
          package_path,
        )
        next
      end
      next unless package_stat.directory?

      skill_path = File.join(package_path, "SKILL.md")
      begin
        File.lstat(skill_path)
      rescue Errno::ENOENT
        next
      end

      package, candidate_diagnostics = validate_skill_package(
        source_name,
        source_directory,
        package_path,
        skill_path,
      )
      diagnostics.concat(candidate_diagnostics)
      packages << package if package
    end

    SkillPackageScan.new(packages: packages, diagnostics: diagnostics)
  end

  def self.validate_skill_package(source_name, source_directory, package_path, skill_path)
    diagnostics = validate_package_entries(package_path)
    return [nil, diagnostics] if diagnostics.any? { |diagnostic| diagnostic.severity == "error" }

    metadata = parse_skill_frontmatter(skill_path, diagnostics)

    name = metadata.is_a?(Hash) ? metadata["name"] : nil
    description = metadata.is_a?(Hash) ? metadata["description"] : nil

    if metadata
      if !name.is_a?(String) || name.empty?
        diagnostics << skill_diagnostic("missing_name", "frontmatter requires a non-empty name", skill_path)
      elsif name.length > 64 || !SKILL_NAME_PATTERN.match?(name)
        diagnostics << skill_diagnostic(
          "invalid_name",
          "name must be 1-64 lowercase letters, numbers, or single hyphens",
          skill_path,
        )
      end

      unless description.is_a?(String) && !description.strip.empty?
        diagnostics << skill_diagnostic(
          "missing_description",
          "frontmatter requires a non-empty description",
          skill_path,
        )
      end
    end

    return [nil, diagnostics] if diagnostics.any? { |diagnostic| diagnostic.severity == "error" }

    if source_directory != name
      diagnostics << SkillDiagnostic.new(
        code: "name_mismatch",
        message: "source directory '#{source_directory}' differs from install name '#{name}'",
        path: package_path,
        severity: "warning",
      )
    end

    package = SkillPackage.new(
      source: source_name,
      source_directory: source_directory,
      path: File.realpath(package_path),
      name: name,
      description: description,
      diagnostics: diagnostics.dup,
    )
    [package, diagnostics]
  end
  private_class_method :validate_skill_package

  def self.parse_skill_frontmatter(skill_path, diagnostics)
    content = File.read(skill_path, encoding: "UTF-8")
    match = content.match(/\A---[ \t]*\r?\n(.*?)^---[ \t]*\r?(?:\n|\z)/m)
    unless match
      diagnostics << skill_diagnostic(
        "missing_frontmatter",
        "SKILL.md must begin with YAML frontmatter",
        skill_path,
      )
      return nil
    end

    metadata = safe_load(match[1], filepath: skill_path)
    unless metadata.is_a?(Hash)
      diagnostics << skill_diagnostic(
        "invalid_frontmatter",
        "SKILL.md frontmatter must be a mapping",
        skill_path,
      )
      return nil
    end
    metadata
  rescue Workbench::YamlError, ArgumentError, SystemCallError => e
    diagnostics << skill_diagnostic("invalid_frontmatter", e.message, skill_path)
    nil
  end
  private_class_method :parse_skill_frontmatter

  def self.validate_package_entries(package_path)
    diagnostics = []
    package_real = File.realpath(package_path)
    pending = Dir.children(package_path).sort.map { |entry| File.join(package_path, entry) }

    until pending.empty?
      path = pending.shift
      stat = File.lstat(path)

      if stat.directory?
        children = Dir.children(path).sort.map { |entry| File.join(path, entry) }
        pending = children + pending
      elsif stat.file?
        next
      elsif stat.symlink?
        validate_package_symlink(path, package_real, diagnostics)
      else
        diagnostics << skill_diagnostic(
          "unsupported_package_entry",
          "package entry must be a regular file, directory, or contained symlink",
          path,
        )
      end
    end

    diagnostics
  end
  private_class_method :validate_package_entries

  def self.validate_package_symlink(path, package_real, diagnostics)
    target = File.readlink(path)
    if target.start_with?(File::SEPARATOR)
      diagnostics << skill_diagnostic(
        "unsafe_package_entry",
        "package symlink must use a relative target",
        path,
      )
      return
    end

    target_real = File.realpath(path)
    return if contained_path?(target_real, package_real)

    diagnostics << skill_diagnostic(
      "unsafe_package_entry",
      "package symlink target escapes the package",
      path,
    )
  rescue Errno::ENOENT, Errno::ELOOP
    diagnostics << skill_diagnostic(
      "unsafe_package_entry",
      "package symlink target is missing or cyclic",
      path,
    )
  end
  private_class_method :validate_package_symlink

  def self.contained_path?(path, root)
    path == root || path.start_with?(root + File::SEPARATOR)
  end
  private_class_method :contained_path?

  def self.skill_diagnostic(code, message, path)
    SkillDiagnostic.new(code: code, message: message, path: path, severity: "error")
  end
  private_class_method :skill_diagnostic
end
