# frozen_string_literal: true

require "minitest/autorun"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/ordinary_planner"

class OrdinaryPlannerTest < Minitest::Test
  SOURCE_DIGEST = "sha256:#{'a' * 64}"
  OTHER_DIGEST = "sha256:#{'b' * 64}"
  DESTINATION = ".agents/skills/example"

  def test_selected_absent_destination_is_added
    action = plan(selected: true, destination: "absent").fetch(0)

    assert_action(action, "add", "destination_absent", "upsert")
    assert_nil action.destination_digest
    assert_equal expected_lock_entry.to_h, action.lock_entry.to_h
  end

  def test_selected_equal_untracked_destination_is_unchanged_and_records_ownership
    action = plan(selected: true, destination: "present", destination_digest: SOURCE_DIGEST).fetch(0)

    assert_action(action, "unchanged", "destination_matches_source", "upsert")
    assert_equal SOURCE_DIGEST, action.destination_digest
    assert_equal expected_lock_entry.to_h, action.lock_entry.to_h
  end

  def test_selected_equal_tracked_destination_is_unchanged_without_lock_change
    action = plan(
      selected: true,
      destination: "present",
      destination_digest: SOURCE_DIGEST,
      lock_entry: expected_lock_entry,
    ).fetch(0)

    assert_action(action, "unchanged", "destination_matches_source", "none")
  end

  def test_selected_different_destination_is_updated_even_when_untracked
    action = plan(selected: true, destination: "present", destination_digest: OTHER_DIGEST).fetch(0)

    assert_action(action, "update", "destination_differs_from_source", "upsert")
    assert_equal OTHER_DIGEST, action.destination_digest
  end

  def test_selected_different_tracked_destination_still_checkpoints_ownership
    action = plan(
      selected: true,
      destination: "present",
      destination_digest: OTHER_DIGEST,
      lock_entry: expected_lock_entry,
    ).fetch(0)

    assert_action(action, "update", "destination_differs_from_source", "upsert")
  end

  def test_deselected_locked_present_destination_is_removed
    entry = expected_lock_entry
    action = plan(
      selected: false,
      destination: "present",
      destination_digest: OTHER_DIGEST,
      lock_entry: entry,
    ).fetch(0)

    assert_action(action, "remove", "deselected_locked_destination_present", "remove")
    assert_equal OTHER_DIGEST, action.destination_digest
    assert_same entry, action.lock_entry
  end

  def test_deselected_locked_absent_destination_removes_only_stale_lock_ownership
    action = plan(selected: false, destination: "absent", lock_entry: expected_lock_entry).fetch(0)

    assert_action(action, "remove", "deselected_locked_destination_absent", "remove")
    assert_nil action.destination_digest
  end

  def test_unselected_unlocked_destination_is_ignored
    assert_empty plan(selected: false, destination: "present", destination_digest: OTHER_DIGEST)
  end

  def test_actions_are_deterministic_and_the_planner_does_not_mutate_inputs
    desired = desired_state(selected: true)
    sources = [source]
    destinations = [build_destination("absent")]
    lock = lock_state([])
    before = [desired.skills.dup, sources.dup, destinations.dup, lock.entries.dup]

    first = Workbench.plan_ordinary_skills(
      desired_state: desired,
      sources: sources,
      destinations: destinations,
      lock_state: lock,
    )
    second = Workbench.plan_ordinary_skills(
      desired_state: desired,
      sources: sources,
      destinations: destinations,
      lock_state: lock,
    )

    assert_equal first.map(&:to_h), second.map(&:to_h)
    assert_equal before, [desired.skills, sources, destinations, lock.entries]
    assert first.all?(&:frozen?)
  end

  private

  def plan(selected:, destination:, destination_digest: nil, lock_entry: nil)
    Workbench.plan_ordinary_skills(
      desired_state: desired_state(selected: selected),
      sources: selected ? [source] : [],
      destinations: [build_destination(destination, destination_digest)],
      lock_state: lock_state(lock_entry ? [lock_entry] : []),
    )
  end

  def desired_state(selected:)
    items = selected ? [desired_item] : []
    Workbench::DesiredState.new(skills: items, bundles: [])
  end

  def desired_item
    package = Workbench::CatalogSkill.new(
      source: "source", source_directory: "source-dir", path: "/canonical/skills/source-dir",
      name: "example", description: "Example", enabled: true, diagnostics: [],
    )
    Workbench::DesiredStateItem.new(source: "source", name: "example", catalog_item: package)
  end

  def source
    Workbench::SnapshotSource.new(
      kind: "skill", source: "source", name: "example", source_path: "skills/source-dir",
      status: "available", digest: SOURCE_DIGEST,
    )
  end

  def build_destination(status, digest = nil)
    Workbench::SnapshotDestination.new(
      path: DESTINATION,
      status: status,
      type: status == "present" ? "directory" : nil,
      digest: digest,
    )
  end

  def lock_state(entries)
    Workbench::AppliedLock::State.new(
      version: 1, hash_algorithm: "sha256", manifest_version: 1, entries: entries,
    )
  end

  def expected_lock_entry
    Workbench::AppliedLock::Entry.new(
      kind: "skill", source: "source", name: "example", source_path: "skills/source-dir",
      owned_paths: [DESTINATION], source_digest: SOURCE_DIGEST, installed_digest: SOURCE_DIGEST,
    ).freeze
  end

  def assert_action(action, expected_action, reason, lock_change)
    assert_equal expected_action, action.action
    assert_equal "source", action.source
    assert_equal "example", action.name
    assert_equal "/canonical/skills/source-dir", action.package_path unless expected_action == "remove"
    assert_equal "skills/source-dir", action.source_path
    assert_equal SOURCE_DIGEST, action.source_digest
    assert_equal DESTINATION, action.destination
    assert_equal reason, action.reason
    assert_equal lock_change, action.lock_change
  end
end
