# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "set"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/catalog"

class ProfileGroupsTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("profile-groups-test-")
    FileUtils.mkdir_p(File.join(@root, "profiles"))
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_profiles_are_ui_only_views_over_shared_catalog_items
    add_source("skills")
    write_skill("skills", "shared")
    write_skill("skills", "first-only")
    write_profile("first", source: "skills", include_names: %w[shared first-only])
    write_profile("second", source: "skills", include_names: %w[shared])

    result = catalog
    first, second = result.groups
    shared = result.skills.find { |skill| skill.name == "shared" }

    assert_same shared, first.items.find { |item| item.name == "shared" }
    assert_same shared, second.items.fetch(0)
    assert_equal :unchecked, first.selection_state(Set.new)
    selected = second.select(Set.new)
    assert_equal Set[["skills", "shared"]], selected
    assert_equal :indeterminate, first.selection_state(selected)
    assert_equal :checked, second.selection_state(selected)
    assert_equal Set[["skills", "shared"], ["skills", "first-only"]], first.select(selected)
    assert_empty first.clear(first.select(selected))
  end

  def test_group_actions_preserve_unrelated_flat_selections
    add_source("skills")
    write_skill("skills", "grouped")
    write_skill("skills", "unrelated")
    write_profile("group", source: "skills", include_names: %w[grouped])
    selected = Set[["skills", "unrelated"]]

    group = catalog.groups.fetch(0)

    assert_equal Set[["skills", "grouped"], ["skills", "unrelated"]], group.select(selected)
    assert_equal selected, group.clear(group.select(selected))
  end

  def test_sdd_is_one_complete_bundle_with_informational_nested_names
    add_bundle_source("sdd")
    write_skill("sdd", "sdd-start")
    write_skill("sdd", "sdd-tasks")
    write_profile(
      "sdd",
      source: "sdd",
      include_names: %w[sdd-tasks sdd-start],
      complete: true,
    )

    result = catalog
    group = result.groups.fetch(0)

    assert group.enabled
    assert_empty group.items
    assert_same result.bundles.fetch(0), group.bundle
    assert_equal %w[sdd-start sdd-tasks], group.nested_names
    assert_equal Set[["sdd", "sdd"]], group.select(Set.new)
    assert_equal :checked, group.selection_state(Set[["sdd", "sdd"]])
    refute_includes group.select(Set.new), ["sdd", "sdd-start"]
  end

  def test_incomplete_sdd_profile_is_disabled_without_disabling_bundle
    add_bundle_source("sdd")
    write_skill("sdd", "sdd-start")
    write_skill("sdd", "sdd-new")
    write_profile("sdd", source: "sdd", include_names: %w[sdd-start], complete: true)

    result = catalog
    group = result.groups.fetch(0)

    refute group.enabled
    assert result.bundles.fetch(0).enabled
    assert_includes group.diagnostics.map(&:code), "incomplete_bundle_group"
    assert_empty group.select(Set.new)
  end

  def test_sdd_profile_requires_complete_true
    add_bundle_source("sdd")
    write_skill("sdd", "sdd-start")
    write_profile("sdd", source: "sdd", include_names: %w[sdd-start])

    group = catalog.groups.fetch(0)

    refute group.enabled
    assert_includes group.diagnostics.map(&:code), "bundle_group_not_complete"
  end

  def test_broken_profile_disables_only_that_group
    add_source("skills")
    write_skill("skills", "valid")
    write_profile("valid", source: "skills", include_names: %w[valid])
    File.write(
      File.join(@root, "profiles", "broken.yaml"),
      "name: broken\nagents:\n  - codex\nskills:\n  - source: skills\n    include:\n      - missing\n",
    )

    result = catalog
    valid = result.groups.find { |group| group.name == "valid" }
    broken = result.groups.find { |group| group.name == "broken" }

    assert valid.enabled
    refute broken.enabled
    assert result.skills.fetch(0).enabled
    assert_includes broken.diagnostics.map(&:code), "unknown_profile_item"
    assert_empty broken.select(Set.new)
  end

  def test_agents_are_not_exposed_by_catalog_groups_or_selection
    add_source("skills")
    write_skill("skills", "valid")
    write_profile("group", source: "skills", include_names: %w[valid], agents: %w[codex custom-agent])

    group = catalog.groups.fetch(0)

    refute_respond_to group, :agents
    assert_equal Set[["skills", "valid"]], group.select(Set.new)
  end

  private

  def catalog
    Workbench.build_catalog(root: @root, registry_path: File.join(@root, "sources.yaml"))
  end

  def add_source(name)
    FileUtils.mkdir_p(File.join(@root, name, "skills"))
    append_registry("  #{name}:\n    path: #{name}\n    kind: skill-collection\n")
  end

  def add_bundle_source(name)
    FileUtils.mkdir_p(File.join(@root, name, "skills"))
    append_registry(
      "  #{name}:\n    path: #{name}\n    kind: skill-collection\n    materializer: sdd-installer\n",
    )
  end

  def append_registry(entry)
    path = File.join(@root, "sources.yaml")
    File.write(path, "sources:\n") unless File.exist?(path)
    File.open(path, "a") { |file| file.write(entry) }
  end

  def write_skill(source, name)
    package = File.join(@root, source, "skills", name)
    FileUtils.mkdir_p(package)
    File.write(
      File.join(package, "SKILL.md"),
      "---\nname: #{name}\ndescription: #{name}\n---\n# Instructions\n",
    )
  end

  def write_profile(name, source:, include_names:, complete: false, agents: %w[codex])
    complete_line = complete ? "    complete: true\n" : ""
    includes = include_names.map { |item| "      - #{item}\n" }.join
    File.write(
      File.join(@root, "profiles", "#{name}.yaml"),
      "name: #{name}\nagents:\n#{agents.map { |agent| "  - #{agent}\n" }.join}skills:\n" \
        "  - source: #{source}\n#{complete_line}    include:\n#{includes}",
    )
  end
end
