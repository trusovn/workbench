# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/preview_model"

class SddPlannerTest < Minitest::Test
  SOURCE_DIGEST = "sha256:#{'a' * 64}"
  OLD_DIGEST = "sha256:#{'b' * 64}"
  DESTINATION = ".agents/skills/sdd"

  def test_selected_absent_bundle_is_one_add_with_server_owned_install_argv
    action = plan(selected: true, destination: "absent").fetch(0)

    assert_action(action, "add", "destination_absent", install_argv)
  end

  def test_selected_untracked_present_bundle_is_updated_with_the_same_argv
    action = plan(selected: true, destination: "present").fetch(0)

    assert_action(action, "update", "bundle_not_current", install_argv)
  end

  def test_selected_bundle_with_changed_complete_source_digest_is_updated
    action = plan(
      selected: true,
      destination: "present",
      lock_entry: lock_entry(source_digest: OLD_DIGEST),
    ).fetch(0)

    assert_action(action, "update", "bundle_not_current", install_argv)
  end

  def test_selected_current_bundle_is_unchanged_without_argv
    action = plan(
      selected: true,
      destination: "present",
      lock_entry: lock_entry,
    ).fetch(0)

    assert_action(action, "unchanged", "bundle_matches_source", nil)
  end

  def test_missing_recorded_output_repairs_the_bundle
    entry = lock_entry(owned_paths: [DESTINATION, ".codex/agents/sdd-example.toml"])
    action = plan(
      selected: true,
      destination: "present",
      lock_entry: entry,
      extra_destinations: [build_destination(".codex/agents/sdd-example.toml", "absent")],
    ).fetch(0)

    assert_action(action, "update", "bundle_not_current", install_argv)
  end

  def test_deselected_locked_bundle_is_removed_with_only_the_uninstall_option_added
    action = plan(
      selected: false,
      destination: "present",
      lock_entry: lock_entry,
    ).fetch(0)

    assert_action(action, "remove", "deselected_locked_bundle", install_argv + ["--uninstall"])
  end

  def test_unselected_unlocked_bundle_has_no_action
    assert_empty plan(selected: false, destination: "present")
  end

  def test_only_the_exact_sdd_identity_and_materializer_can_reach_the_adapter
    [
      bundle(source: "other"),
      bundle(name: "other"),
      bundle(materializer: "copy"),
    ].each do |catalog_item|
      error = assert_raises(ArgumentError) do
        Workbench::SddAdapter.new(catalog_item: catalog_item, project_root: @project_root)
      end
      assert_match("only sdd/sdd may use sdd-installer", error.message)
    end
  end

  def test_preview_contains_exactly_one_sdd_action_with_the_complete_source_digest
    root = Dir.mktmpdir("sdd-preview-")
    source_root = File.join(root, "sdd")
    project_root = File.join(root, "project")
    FileUtils.mkdir_p([
      File.join(source_root, "skills"),
      File.join(source_root, "agents"),
      File.join(project_root, ".agent"),
    ])
    File.write(File.join(source_root, "install.sh"), "#!/bin/sh\n")
    File.write(File.join(source_root, "skills", "skill.md"), "skill\n")
    File.write(File.join(source_root, "agents", "agent.md"), "agent\n")
    catalog_item = Workbench::CatalogBundle.new(
      source: "sdd", path: source_root, name: "sdd", materializer: "sdd-installer",
      enabled: true, diagnostics: [],
    )
    catalog = Workbench::CatalogResult.new(
      skills: [], bundles: [catalog_item], groups: [], diagnostics: [], revision: "sha256:catalog",
    )
    current = Workbench.build_project_snapshot(project_root: project_root, catalog: catalog)

    result = Workbench.preview_project(
      project_root: project_root,
      catalog: catalog,
      draft: {
        "version" => 1,
        "skills" => [],
        "bundles" => [{ "source" => "sdd", "name" => "sdd" }],
      },
      expected_catalog_revision: catalog.revision,
      expected_project_revision: current.revision,
    )

    action = result.actions.fetch(0)
    assert_equal 1, result.actions.length
    assert_equal "add", action.action
    assert_equal Workbench.build_project_snapshot(
      project_root: project_root,
      catalog: catalog,
      additional_desired_state: result.desired_state,
    ).sources.fetch(0).digest, action.source_digest
    assert_equal [
      File.join(source_root, "install.sh"), "codex", "--src", source_root,
      "--prefix", project_root,
    ], action.argv
  ensure
    FileUtils.rm_rf(root) if root
  end

  private

  def plan(selected:, destination:, lock_entry: nil, extra_destinations: [])
    @source_root = "/canonical/sdd"
    @project_root = "/projects/example"
    catalog_item = bundle
    desired = Workbench::DesiredState.new(
      skills: [],
      bundles: selected ? [Workbench::DesiredStateItem.new(
        source: "sdd", name: "sdd", catalog_item: catalog_item,
      )] : [],
    )
    sources = selected ? [Workbench::SnapshotSource.new(
      kind: "bundle", source: "sdd", name: "sdd", source_path: "install.sh",
      status: "available", digest: SOURCE_DIGEST,
    )] : []
    destinations = [build_destination(DESTINATION, destination)] + extra_destinations

    Workbench.plan_sdd_bundle(
      desired_state: desired,
      catalog_bundles: [catalog_item],
      sources: sources,
      destinations: destinations,
      lock_state: lock_state(lock_entry ? [lock_entry] : []),
      project_root: @project_root,
    )
  end

  def bundle(source: "sdd", name: "sdd", materializer: "sdd-installer")
    Workbench::CatalogBundle.new(
      source: source,
      path: @source_root || "/canonical/sdd",
      name: name,
      materializer: materializer,
      enabled: true,
      diagnostics: [],
    )
  end

  def build_destination(path, status)
    Workbench::SnapshotDestination.new(
      path: path,
      status: status,
      type: status == "present" ? "directory" : nil,
      digest: status == "present" ? OLD_DIGEST : nil,
    )
  end

  def lock_entry(source_digest: SOURCE_DIGEST, owned_paths: [DESTINATION])
    Workbench::AppliedLock::Entry.new(
      kind: "bundle",
      source: "sdd",
      name: "sdd",
      source_path: "install.sh",
      owned_paths: owned_paths,
      source_digest: source_digest,
      installed_digest: nil,
    ).freeze
  end

  def lock_state(entries)
    Workbench::AppliedLock::State.new(
      version: 1,
      hash_algorithm: "sha256",
      manifest_version: 1,
      entries: entries,
    )
  end

  def install_argv
    [
      File.join(@source_root, "install.sh"),
      "codex",
      "--src", @source_root,
      "--prefix", @project_root,
    ]
  end

  def assert_action(action, expected_action, reason, argv)
    assert_equal expected_action, action.action
    assert_equal "sdd", action.source
    assert_equal "sdd", action.name
    assert_equal "sdd-installer", action.materializer
    assert_equal "install.sh", action.source_path
    assert_equal DESTINATION, action.destination
    assert_equal reason, action.reason
    argv ? assert_equal(argv, action.argv) : assert_nil(action.argv)
  end
end
