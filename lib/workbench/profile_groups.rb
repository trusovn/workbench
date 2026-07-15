# frozen_string_literal: true

require "set"
require_relative "skill_package"

module Workbench
  ProfileGroupDiagnostic = Struct.new(
    :code, :message, :path, :severity, :source, :item,
    keyword_init: true,
  )

  class CatalogProfileGroup
    attr_reader :name, :items, :bundle, :nested_names, :diagnostics

    def initialize(name:, items:, bundle:, nested_names:, diagnostics:)
      @name = name
      @items = items.freeze
      @bundle = bundle
      @nested_names = nested_names.freeze
      @diagnostics = diagnostics
    end

    def enabled
      diagnostics.none? { |diagnostic| diagnostic.severity == "error" }
    end

    def selection_state(selection)
      selected = identities.count { |identity| selection.include?(identity) }
      return :unchecked if selected.zero?
      return :checked if selected == identities.length

      :indeterminate
    end

    def select(selection)
      enabled ? selection | identities : selection.dup
    end

    def clear(selection)
      enabled ? selection - identities : selection.dup
    end

    private

    def identities
      @identities ||= Set.new(
        bundle ? [[bundle.source, bundle.name]] : items.map { |item| [item.source, item.name] },
      ).freeze
    end
  end

  def self.build_profile_groups(root:, profiles_path:, registry:, skills:, bundles:)
    return [] unless Dir.exist?(profiles_path)

    skill_index = skills.to_h { |skill| [[skill.source, skill.name], skill] }
    bundle_index = bundles.to_h { |bundle| [bundle.source, bundle] }
    groups = Dir[File.join(profiles_path, "*.yaml")].sort.map do |path|
      build_profile_group(root, path, registry, skill_index, bundle_index)
    end

    groups.group_by(&:name).each_value do |matches|
      next if matches.one?

      matches.each do |group|
        group.diagnostics << group_diagnostic(
          "duplicate_profile_name",
          "profile name '#{group.name}' is declared more than once",
          profiles_path,
        )
      end
    end
    groups.sort_by(&:name)
  end

  def self.build_profile_group(root, path, registry, skill_index, bundle_index)
    filename = File.basename(path, ".yaml")
    profile = safe_load_file(path)
    diagnostics = []
    unless profile.is_a?(Hash)
      return profile_group(filename, diagnostics << group_diagnostic("invalid_profile", "profile must be a mapping", path))
    end

    name = profile["name"]
    unless name.is_a?(String) && !name.empty?
      diagnostics << group_diagnostic("invalid_profile_name", "profile requires a non-empty name", path)
      name = filename
    end
    if name != filename
      diagnostics << group_diagnostic(
        "profile_name_mismatch",
        "profile name '#{name}' must match filename '#{filename}'",
        path,
      )
    end

    selections = profile["skills"]
    unless selections.is_a?(Array) && !selections.empty?
      diagnostics << group_diagnostic("invalid_profile_skills", "profile requires a non-empty skills list", path)
      selections = []
    end

    items = []
    bundle = nil
    nested_names = []
    selections.each do |selection|
      unless selection.is_a?(Hash)
        diagnostics << group_diagnostic("invalid_profile_selection", "profile selection must be a mapping", path)
        next
      end

      source = selection["source"]
      included = selection["include"]
      unless source.is_a?(String) && registry.key?(source)
        diagnostics << group_diagnostic(
          "unknown_profile_source", "profile references unknown source '#{source}'", path, source: source,
        )
        next
      end
      unless valid_includes?(included)
        diagnostics << group_diagnostic(
          "invalid_profile_include", "profile source '#{source}' requires a non-empty list of names", path, source: source,
        )
        next
      end

      if registry.fetch(source)["materializer"]
        bundle = bundle_index[source]
        nested_names.concat(included)
        validate_bundle_group(root, path, source, registry.fetch(source), selection, diagnostics)
      else
        included.each do |item_name|
          item = skill_index[[source, item_name]]
          if item
            items << item
            diagnostics << group_diagnostic(
              "disabled_profile_item", "profile item '#{source}/#{item_name}' is disabled", path,
              source: source, item: item_name,
            ) unless item.enabled
          else
            diagnostics << group_diagnostic(
              "unknown_profile_item", "profile references unavailable item '#{source}/#{item_name}'", path,
              source: source, item: item_name,
            )
          end
        end
      end
    end

    bundle_count = selections.count do |selection|
      selection.is_a?(Hash) && registry[selection["source"]]&.fetch("materializer", nil)
    end
    if bundle_count.positive? && (bundle_count != 1 || selections.length != 1 || bundle.nil?)
      diagnostics << group_diagnostic(
        "mixed_bundle_group", "a bundle profile must contain exactly one available bundle selection", path,
      )
    end

    profile_group(
      name,
      diagnostics,
      items: items.uniq.sort_by { |item| [item.source, item.name] },
      bundle: bundle,
      nested_names: nested_names.uniq.sort,
    )
  rescue Workbench::YamlError, SystemCallError => e
    profile_group(filename, [group_diagnostic("invalid_profile", e.message, path)])
  end
  private_class_method :build_profile_group

  def self.validate_bundle_group(root, path, source, source_entry, selection, diagnostics)
    unless selection["complete"] == true
      diagnostics << group_diagnostic(
        "bundle_group_not_complete", "bundle profile '#{source}' requires complete: true", path, source: source,
      )
    end

    source_root = File.realpath(File.expand_path(source_entry.fetch("path"), root))
    scan = discover_skill_packages(source_name: source, source_root: source_root)
    scan.diagnostics.each do |diagnostic|
      diagnostics << group_diagnostic(
        diagnostic.severity == "error" ? "invalid_bundle_contents" : diagnostic.code,
        diagnostic.message,
        diagnostic.path,
        source: source,
        severity: diagnostic.severity,
      )
    end

    included = selection.fetch("include")
    available = scan.packages.map(&:name).sort
    return if included.sort == available

    diagnostics << group_diagnostic(
      "incomplete_bundle_group",
      "complete bundle '#{source}' must list exactly: #{available.join(', ')}",
      path,
      source: source,
    )
  rescue SystemCallError => e
    diagnostics << group_diagnostic("invalid_bundle_contents", e.message, path, source: source)
  end
  private_class_method :validate_bundle_group

  def self.valid_includes?(included)
    included.is_a?(Array) && !included.empty? &&
      included.uniq.length == included.length &&
      included.all? { |name| name.is_a?(String) && !name.empty? }
  end
  private_class_method :valid_includes?

  def self.profile_group(name, diagnostics, items: [], bundle: nil, nested_names: [])
    CatalogProfileGroup.new(
      name: name,
      items: items,
      bundle: bundle,
      nested_names: nested_names,
      diagnostics: diagnostics,
    )
  end
  private_class_method :profile_group

  def self.group_diagnostic(code, message, path, source: nil, item: nil, severity: "error")
    ProfileGroupDiagnostic.new(
      code: code,
      message: message,
      path: path,
      severity: severity,
      source: source,
      item: item,
    )
  end
  private_class_method :group_diagnostic
end
