# frozen_string_literal: true

require "digest"
require "json"
require_relative "skill_package"
require_relative "profile_groups"

module Workbench
  CatalogDiagnostic = Struct.new(
    :code,
    :message,
    :path,
    :severity,
    :source,
    :item,
    keyword_init: true,
  )
  CatalogSkill = Struct.new(
    :source,
    :source_directory,
    :path,
    :name,
    :description,
    :enabled,
    :diagnostics,
    keyword_init: true,
  )
  CatalogBundle = Struct.new(
    :source,
    :path,
    :name,
    :materializer,
    :enabled,
    :diagnostics,
    keyword_init: true,
  )
  CatalogResult = Struct.new(:skills, :bundles, :groups, :diagnostics, :revision, keyword_init: true)

  def self.build_catalog(root:, registry_path:)
    registry_scan = scan_source_registry(root, registry_path: registry_path)
    registry = registry_scan.sources
    skills = []
    bundles = []
    diagnostics = registry_scan.diagnostics.map do |diagnostic|
      CatalogDiagnostic.new(
        code: diagnostic.code,
        message: diagnostic.message,
        path: diagnostic.path,
        severity: diagnostic.severity,
        source: diagnostic.source,
        item: nil,
      )
    end

    registry.sort.each do |source_name, source|
      source_root = File.realpath(File.expand_path(source.fetch("path"), root))
      materializer = source["materializer"]

      if materializer
        bundles << CatalogBundle.new(
          source: source_name,
          path: source_root,
          name: source_name,
          materializer: materializer,
          enabled: true,
          diagnostics: [],
        )
        next
      end

      begin
        scan = discover_skill_packages(source_name: source_name, source_root: source_root)
      rescue SystemCallError => e
        diagnostics << CatalogDiagnostic.new(
          code: "source_scan_failed",
          message: e.message,
          path: source_root,
          severity: "error",
          source: source_name,
          item: nil,
        )
        next
      end

      source_diagnostics = scan.diagnostics.map do |diagnostic|
        catalog_diagnostic(diagnostic, source_name, source_root)
      end
      diagnostics.concat(source_diagnostics)

      scan.packages.each do |package|
        package_diagnostics = package.diagnostics.map do |diagnostic|
          catalog_diagnostic(diagnostic, source_name, source_root)
        end
        skills << CatalogSkill.new(
          source: package.source,
          source_directory: package.source_directory,
          path: package.path,
          name: package.name,
          description: package.description,
          enabled: true,
          diagnostics: package_diagnostics,
        )
      end
    end

    skills.sort_by! { |skill| [skill.source, skill.name, skill.source_directory] }
    bundles.sort_by! { |bundle| [bundle.source, bundle.name] }
    add_collision_diagnostics(skills, bundles, diagnostics)
    groups = build_profile_groups(
      root: root,
      profiles_path: File.join(root, "profiles"),
      registry: registry,
      skills: skills,
      bundles: bundles,
    )
    diagnostics.concat(groups.flat_map(&:diagnostics))
    diagnostics.sort_by! do |diagnostic|
      [diagnostic.source.to_s, diagnostic.item.to_s, diagnostic.code, diagnostic.path.to_s, diagnostic.message]
    end

    revision = catalog_revision(root, skills, bundles, groups, diagnostics)
    CatalogResult.new(
      skills: skills,
      bundles: bundles,
      groups: groups,
      diagnostics: diagnostics,
      revision: revision,
    )
  rescue Workbench::RegistryError => e
    diagnostics = [CatalogDiagnostic.new(
      code: "invalid_source_registry",
      message: e.message,
      path: registry_path,
      severity: "error",
      source: nil,
      item: nil,
    )]
    CatalogResult.new(
      skills: [],
      bundles: [],
      groups: [],
      diagnostics: diagnostics,
      revision: catalog_revision(root, [], [], [], diagnostics),
    )
  end

  def self.catalog_diagnostic(diagnostic, source_name, source_root)
    skills_root = File.join(source_root, "skills")
    item = if diagnostic.path.start_with?(skills_root + File::SEPARATOR)
      diagnostic.path.delete_prefix(skills_root + File::SEPARATOR).split(File::SEPARATOR, 2).first
    end

    CatalogDiagnostic.new(
      code: diagnostic.code,
      message: diagnostic.message,
      path: diagnostic.path,
      severity: diagnostic.severity,
      source: source_name,
      item: item,
    )
  end
  private_class_method :catalog_diagnostic

  def self.add_collision_diagnostics(skills, bundles, diagnostics)
    entries = skills + bundles
    entries.group_by(&:name).each do |name, matching|
      next if matching.length == 1

      participants = matching.map { |entry| "#{entry.source}/#{entry.name}" }.sort.join(", ")
      matching.each do |entry|
        entry.enabled = false
        diagnostic = CatalogDiagnostic.new(
          code: "destination_name_collision",
          message: "destination name '#{name}' is provided by #{participants}",
          path: entry.path,
          severity: "error",
          source: entry.source,
          item: entry.name,
        )
        entry.diagnostics << diagnostic
        diagnostics << diagnostic
      end
    end
  end
  private_class_method :add_collision_diagnostics

  def self.catalog_revision(root, skills, bundles, groups, diagnostics)
    payload = {
      "skills" => skills.map do |skill|
        {
          "source" => skill.source,
          "source_directory" => skill.source_directory,
          "name" => skill.name,
          "description" => skill.description,
          "enabled" => skill.enabled,
          "diagnostics" => skill.diagnostics.map { |diagnostic| revision_diagnostic(root, diagnostic) },
        }
      end,
      "bundles" => bundles.map do |bundle|
        {
          "source" => bundle.source,
          "name" => bundle.name,
          "materializer" => bundle.materializer,
          "enabled" => bundle.enabled,
          "diagnostics" => bundle.diagnostics.map { |diagnostic| revision_diagnostic(root, diagnostic) },
        }
      end,
      "groups" => groups.map do |group|
        {
          "name" => group.name,
          "items" => group.items.map { |item| { "source" => item.source, "name" => item.name } },
          "bundle" => group.bundle && { "source" => group.bundle.source, "name" => group.bundle.name },
          "nested_names" => group.nested_names,
          "enabled" => group.enabled,
          "diagnostics" => group.diagnostics.map { |diagnostic| revision_diagnostic(root, diagnostic) },
        }
      end,
      "diagnostics" => diagnostics.map { |diagnostic| revision_diagnostic(root, diagnostic) },
    }
    "sha256:#{Digest::SHA256.hexdigest(JSON.generate(payload))}"
  end
  private_class_method :catalog_revision

  def self.revision_diagnostic(root, diagnostic)
    {
      "code" => diagnostic.code,
      "message" => diagnostic.message,
      "path" => root_relative_path(root, diagnostic.path),
      "severity" => diagnostic.severity,
      "source" => diagnostic.source,
      "item" => diagnostic.item,
    }
  end
  private_class_method :revision_diagnostic

  def self.root_relative_path(root, path)
    root_path = File.expand_path(root)
    expanded_path = File.expand_path(path)
    return "." if expanded_path == root_path
    return expanded_path.delete_prefix(root_path + File::SEPARATOR) if expanded_path.start_with?(root_path + File::SEPARATOR)

    expanded_path
  end
  private_class_method :root_relative_path
end
