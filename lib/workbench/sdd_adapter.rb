# frozen_string_literal: true

require_relative "applied_lock"
require_relative "desired_state"
require_relative "project_snapshot"

module Workbench
  SddAction = Struct.new(
    :action,
    :source,
    :name,
    :materializer,
    :source_root,
    :source_path,
    :source_digest,
    :destination,
    :destination_digest,
    :reason,
    :argv,
    :lock_entry,
    keyword_init: true,
  )

  class SddAdapter
    MATERIALIZER = "sdd-installer"
    SOURCE = "sdd"
    NAME = "sdd"

    attr_reader :source_root, :project_root

    def initialize(catalog_item:, project_root:)
      unless catalog_item.source == SOURCE && catalog_item.name == NAME &&
          catalog_item.materializer == MATERIALIZER
        raise ArgumentError, "only sdd/sdd may use sdd-installer"
      end

      @source_root = catalog_item.path
      @project_root = project_root
    end

    def argv(action)
      unless %w[add update remove].include?(action)
        raise ArgumentError, "unsupported SDD action #{action.inspect}"
      end

      command = [
        File.join(source_root, "install.sh"),
        "codex",
        "--src", source_root,
        "--prefix", project_root,
      ]
      command << "--uninstall" if action == "remove"
      command.freeze
    end
  end

  class SddPlanner
    DESTINATION = ".agents/skills/sdd"

    def initialize(desired_state:, catalog_bundles:, sources:, destinations:, lock_state:, project_root:)
      @desired_items = desired_state.bundles
      @catalog_bundles = catalog_bundles
      @sources = sources.to_h { |source| [[source.kind, source.source, source.name], source] }
      @destinations = destinations.to_h { |destination| [destination.path, destination] }
      @locked_entries = lock_state.entries.select { |entry| entry.kind == "bundle" }
      @project_root = project_root
    end

    def plan
      validate_cardinality!
      item = @desired_items.first
      entry = @locked_entries.first

      action = item ? plan_selected(item, entry) : plan_deselected(entry)
      action ? [action].freeze : [].freeze
    end

    private

    def validate_cardinality!
      if @desired_items.length > 1 || @locked_entries.length > 1
        raise ArgumentError, "only one SDD bundle is supported"
      end
      @desired_items.each { |item| validate_identity!(item.source, item.name) }
      @locked_entries.each { |entry| validate_identity!(entry.source, entry.name) }
    end

    def validate_identity!(source, name)
      return if source == SddAdapter::SOURCE && name == SddAdapter::NAME

      raise ArgumentError, "only sdd/sdd may use sdd-installer"
    end

    def plan_selected(item, current_lock)
      raise ArgumentError, "canonical SDD bundle is not available" unless item.catalog_item

      adapter = SddAdapter.new(catalog_item: item.catalog_item, project_root: @project_root)
      source = @sources.fetch(["bundle", item.source, item.name])
      unless source.status == "available" && source.digest
        raise ArgumentError, "canonical source is not available for sdd/sdd"
      end

      destination = fetch_destination(DESTINATION)
      action, reason = selected_result(destination, current_lock, source.digest)
      build_action(
        action: action,
        reason: reason,
        adapter: adapter,
        source_digest: source.digest,
        destination: destination,
        lock_entry: current_lock,
      )
    end

    def plan_deselected(entry)
      return unless entry

      catalog_item = @catalog_bundles.find do |bundle|
        bundle.source == SddAdapter::SOURCE && bundle.name == SddAdapter::NAME
      end
      raise ArgumentError, "canonical SDD bundle is not available" unless catalog_item

      adapter = SddAdapter.new(catalog_item: catalog_item, project_root: @project_root)
      destination = fetch_destination(DESTINATION)
      build_action(
        action: "remove",
        reason: "deselected_locked_bundle",
        adapter: adapter,
        source_digest: entry.source_digest,
        destination: destination,
        lock_entry: entry,
      )
    end

    def selected_result(destination, current_lock, source_digest)
      return ["add", "destination_absent"] if destination.status == "absent"
      if current_lock && current_lock.source_digest == source_digest && owned_outputs_present?(current_lock)
        ["unchanged", "bundle_matches_source"]
      else
        ["update", "bundle_not_current"]
      end
    end

    def owned_outputs_present?(entry)
      entry.owned_paths.all? { |path| fetch_destination(path).status == "present" }
    end

    def fetch_destination(path)
      destination = @destinations.fetch(path)
      unless %w[present absent].include?(destination.status)
        raise ArgumentError, "destination is not plannable: #{path}"
      end
      destination
    end

    def build_action(action:, reason:, adapter:, source_digest:, destination:, lock_entry:)
      SddAction.new(
        action: action,
        source: SddAdapter::SOURCE,
        name: SddAdapter::NAME,
        materializer: SddAdapter::MATERIALIZER,
        source_root: adapter.source_root,
        source_path: "install.sh",
        source_digest: source_digest,
        destination: DESTINATION,
        destination_digest: destination.digest,
        reason: reason,
        argv: action == "unchanged" ? nil : adapter.argv(action),
        lock_entry: lock_entry,
      ).freeze
    end
  end

  def self.plan_sdd_bundle(desired_state:, catalog_bundles:, sources:, destinations:, lock_state:, project_root:)
    SddPlanner.new(
      desired_state: desired_state,
      catalog_bundles: catalog_bundles,
      sources: sources,
      destinations: destinations,
      lock_state: lock_state,
      project_root: project_root,
    ).plan
  end
end
