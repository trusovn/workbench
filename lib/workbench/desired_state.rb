# frozen_string_literal: true

require "tempfile"
require "yaml"
require_relative "catalog"
require_relative "errors"
require_relative "path_containment"
require_relative "source_registry"

module Workbench
  class DesiredStateItem
    attr_reader :source, :name, :catalog_item

    def initialize(source:, name:, catalog_item:)
      @source = source
      @name = name
      @catalog_item = catalog_item
    end

    def missing
      catalog_item.nil?
    end

    def to_h
      { source: source, name: name, missing: missing }
    end
  end

  DesiredState = Struct.new(:skills, :bundles, keyword_init: true)

  DESIRED_STATE_KEYS = %w[version skills bundles].freeze
  DESIRED_ITEM_KEYS = %w[source name].freeze

  def self.parse_desired_state(content, catalog:, path: nil)
    document = safe_load(content, filepath: path)
    location = path || "desired state"
    desired_state_error(location, "expected a mapping") unless document.is_a?(Hash)

    validate_exact_keys(document, DESIRED_STATE_KEYS, location)
    desired_state_error(location, "unsupported version #{document['version'].inspect}") unless document["version"] == 1

    catalog_skills = catalog.skills.to_h { |item| [[item.source, item.name], item] }
    catalog_bundles = catalog.bundles.to_h { |item| [[item.source, item.name], item] }
    ordinary_sources = catalog.skills.map(&:source).uniq
    bundle_sources = catalog.bundles.map(&:source).uniq
    diagnostic_sources = catalog.diagnostics.map(&:source).compact.uniq
    known_sources = ordinary_sources | bundle_sources | diagnostic_sources

    skills = parse_desired_items(
      document["skills"],
      section: "skills",
      location: location,
      catalog_items: catalog_skills,
      opposite_items: catalog_bundles,
      known_sources: known_sources,
      ordinary_sources: ordinary_sources | diagnostic_sources,
      bundle_sources: bundle_sources,
      allow_missing: true,
    )
    bundles = parse_desired_items(
      document["bundles"],
      section: "bundles",
      location: location,
      catalog_items: catalog_bundles,
      opposite_items: catalog_skills,
      known_sources: known_sources,
      ordinary_sources: ordinary_sources,
      bundle_sources: bundle_sources,
      allow_missing: false,
    )

    validate_destination_collisions(skills + bundles, location)
    DesiredState.new(
      skills: skills.sort_by { |item| [item.source, item.name] },
      bundles: bundles.sort_by { |item| [item.source, item.name] },
    )
  rescue Workbench::YamlError => e
    raise Workbench::DesiredStateError, e.message
  end

  def self.serialize_desired_state(state)
    YAML.dump(
      "version" => 1,
      "skills" => serialized_items(state.skills),
      "bundles" => serialized_items(state.bundles),
    )
  end

  class DesiredStateStore
    def initialize(project_root:)
      @containment = PathContainment.new(project_root: project_root)
    rescue Workbench::PathContainmentError => error
      raise Workbench::DesiredStateError, error.message
    end

    def write(state)
      content = Workbench.serialize_desired_state(state)
      directory = prepare_agent_directory
      temporary = Tempfile.new(["skills-", ".tmp"], directory)
      begin
        temporary.binmode
        temporary.write(content)
        temporary.flush
        temporary.fsync
        File.rename(temporary.path, desired_state_path)
      ensure
        temporary.close!
      end

      state
    rescue Workbench::DesiredStateError
      raise
    rescue Workbench::PathContainmentError, SystemCallError => error
      raise Workbench::DesiredStateError, "cannot write desired state: #{error.message}"
    end

    private

    def prepare_agent_directory
      directory = @containment.agent_directory
      begin
        stat = File.lstat(directory)
        unless stat.directory? && !stat.symlink?
          raise Workbench::DesiredStateError, "desired state directory is not a real directory: #{directory}"
        end
      rescue Errno::ENOENT
        Dir.mkdir(directory)
      end
      @containment.agent_directory
    end

    def desired_state_path
      @containment.desired_state_file
    end
  end

  def self.parse_desired_items(value, section:, location:, catalog_items:, opposite_items:,
    known_sources:, ordinary_sources:, bundle_sources:, allow_missing:)
    desired_state_error(location, "#{section}: expected a sequence") unless value.is_a?(Array)

    seen = {}
    value.each_with_index.map do |entry, index|
      item_location = "#{section}[#{index}]"
      desired_state_error(location, "#{item_location}: expected a mapping") unless entry.is_a?(Hash)
      validate_exact_keys(entry, DESIRED_ITEM_KEYS, location, prefix: item_location)

      source = entry["source"]
      name = entry["name"]
      unless source.is_a?(String) && !source.empty?
        desired_state_error(location, "#{item_location}: source must be a non-empty string")
      end
      unless name.is_a?(String) && !name.empty?
        desired_state_error(location, "#{item_location}: name must be a non-empty string")
      end

      pair = [source, name]
      if seen[pair]
        desired_state_error(location, "#{item_location}: duplicate item '#{source}/#{name}'")
      end
      seen[pair] = true

      catalog_item = catalog_items[pair]
      if catalog_item
        unless catalog_item.enabled
          desired_state_error(location, "#{item_location}: '#{source}/#{name}' is unavailable")
        end
        next DesiredStateItem.new(source: source, name: name, catalog_item: catalog_item)
      end

      if opposite_items.key?(pair)
        kind = section == "skills" ? "a bundle" : "an ordinary skill"
        desired_state_error(location, "#{item_location}: '#{source}/#{name}' is #{kind}")
      end
      unless known_sources.include?(source)
        desired_state_error(location, "#{item_location}: unknown source '#{source}'")
      end

      if section == "skills" && bundle_sources.include?(source) && !ordinary_sources.include?(source)
        desired_state_error(location, "#{item_location}: source '#{source}' declares bundles, not ordinary skills")
      end
      if section == "bundles"
        desired_state_error(location, "#{item_location}: unknown bundle '#{source}/#{name}'")
      end
      unless allow_missing
        desired_state_error(location, "#{item_location}: unknown item '#{source}/#{name}'")
      end

      DesiredStateItem.new(source: source, name: name, catalog_item: nil)
    end
  end
  private_class_method :parse_desired_items

  def self.validate_exact_keys(mapping, allowed, location, prefix: nil)
    unknown = mapping.keys - allowed
    missing = allowed - mapping.keys
    label = prefix ? "#{prefix}: " : ""
    desired_state_error(location, "#{label}unknown keys: #{unknown.map(&:to_s).sort.join(', ')}") unless unknown.empty?
    desired_state_error(location, "#{label}missing key: #{missing.first}") unless missing.empty?
  end
  private_class_method :validate_exact_keys

  def self.validate_destination_collisions(items, location)
    items.group_by(&:name).each do |name, matching|
      sources = matching.map(&:source).uniq.sort
      next if sources.length == 1

      desired_state_error(
        location,
        "destination name '#{name}' is selected from #{sources.join(' and ')}",
      )
    end
  end
  private_class_method :validate_destination_collisions

  def self.serialized_items(items)
    items.sort_by { |item| [item.source, item.name] }.map do |item|
      { "source" => item.source, "name" => item.name }
    end
  end
  private_class_method :serialized_items

  def self.desired_state_error(location, message)
    raise Workbench::DesiredStateError, "#{location}: #{message}"
  end
  private_class_method :desired_state_error
end
