# frozen_string_literal: true

require_relative "applied_lock"
require_relative "desired_state"
require_relative "project_snapshot"

module Workbench
  OrdinaryAction = Struct.new(
    :action,
    :source,
    :name,
    :package_path,
    :source_path,
    :source_digest,
    :destination,
    :destination_digest,
    :reason,
    :lock_change,
    :lock_entry,
    keyword_init: true,
  )

  class OrdinaryPlanner
    def initialize(desired_state:, sources:, destinations:, lock_state:)
      @desired_items = desired_state.skills.sort_by { |item| [item.source, item.name] }
      @sources = sources.to_h { |source| [[source.kind, source.source, source.name], source] }
      @destinations = destinations.to_h { |destination| [destination.path, destination] }
      @locked_entries = lock_state.entries
        .select { |entry| entry.kind == "skill" }
        .sort_by { |entry| [entry.source, entry.name] }
      @locked_by_path = @locked_entries.to_h { |entry| [entry.owned_paths.fetch(0), entry] }
    end

    def plan
      selected_paths = @desired_items.to_h do |item|
        [destination_path(item.name), true]
      end
      actions = @desired_items.each_with_object([]) do |item, result|
        action = plan_selected(item)
        result << action if action
      end
      actions.concat(plan_deselected(selected_paths))
      actions.freeze
    end

    private

    def plan_selected(item)
      # A safely parsed reference can outlive its canonical package. Preview
      # reports it as missing; it must not authorize either installation or
      # removal while it remains selected.
      return nil unless item.catalog_item

      source = @sources.fetch(["skill", item.source, item.name])
      unless source.status == "available" && source.digest
        raise ArgumentError, "canonical source is not available for #{item.source}/#{item.name}"
      end

      destination_path = destination_path(item.name)
      destination = fetch_destination(destination_path)
      current_lock = @locked_by_path[destination_path]
      target_lock = lock_entry(item, source, destination_path)
      action, reason = selected_result(destination, source.digest)
      lock_change = if action == "unchanged" && same_lock?(current_lock, target_lock)
        "none"
      else
        "upsert"
      end

      OrdinaryAction.new(
        action: action,
        source: item.source,
        name: item.name,
        package_path: item.catalog_item.path,
        source_path: source.source_path,
        source_digest: source.digest,
        destination: destination_path,
        destination_digest: destination.digest,
        reason: reason,
        lock_change: lock_change,
        lock_entry: target_lock,
      ).freeze
    end

    def plan_deselected(selected_paths)
      @locked_entries.each_with_object([]) do |entry, actions|
        destination_path = entry.owned_paths.fetch(0)
        next if selected_paths.key?(destination_path)

        destination = fetch_destination(destination_path)
        reason = if destination.status == "present"
          "deselected_locked_destination_present"
        else
          "deselected_locked_destination_absent"
        end

        actions << OrdinaryAction.new(
          action: "remove",
          source: entry.source,
          name: entry.name,
          package_path: nil,
          source_path: entry.source_path,
          source_digest: entry.source_digest,
          destination: destination_path,
          destination_digest: destination.digest,
          reason: reason,
          lock_change: "remove",
          lock_entry: entry,
        ).freeze
      end
    end

    def selected_result(destination, source_digest)
      return ["add", "destination_absent"] if destination.status == "absent"
      if destination.digest == source_digest
        ["unchanged", "destination_matches_source"]
      else
        ["update", "destination_differs_from_source"]
      end
    end

    def fetch_destination(path)
      destination = @destinations.fetch(path)
      unless %w[present absent].include?(destination.status)
        raise ArgumentError, "destination is not plannable: #{path}"
      end
      destination
    end

    def lock_entry(item, source, destination_path)
      AppliedLock::Entry.new(
        kind: "skill",
        source: item.source,
        name: item.name,
        source_path: source.source_path,
        owned_paths: [destination_path].freeze,
        source_digest: source.digest,
        installed_digest: source.digest,
      ).freeze
    end

    def same_lock?(current, target)
      current && current.to_h == target.to_h
    end

    def destination_path(name)
      ".agents/skills/#{name}"
    end
  end

  def self.plan_ordinary_skills(desired_state:, sources:, destinations:, lock_state:)
    OrdinaryPlanner.new(
      desired_state: desired_state,
      sources: sources,
      destinations: destinations,
      lock_state: lock_state,
    ).plan
  end
end
