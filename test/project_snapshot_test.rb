# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/project_snapshot"

class ProjectSnapshotTest < Minitest::Test
  DIGEST = "sha256:#{'a' * 64}"

  def setup
    @root = Dir.mktmpdir("project-snapshot-test-")
    @project = File.join(@root, "project")
    @package = File.join(@root, "source", "skills", "example")
    FileUtils.mkdir_p([File.join(@project, ".agent"), @package])
    File.write(File.join(@package, "SKILL.md"), "instructions\n")
    @catalog_revision = "sha256:catalog-a"
    @catalog = catalog
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_unchanged_inputs_produce_the_same_revision_without_writes
    write_desired([%w[source example]])
    before = filesystem_state(@project)

    first = snapshot
    second = snapshot

    assert_equal first.revision, second.revision
    assert_equal before, filesystem_state(@project)
    assert_equal @catalog.revision, first.catalog_revision
    assert_equal [%w[source example]], first.desired_state.skills.map { |item| [item.source, item.name] }
    assert_equal DIGEST, first.lock_state.entries.fetch(0).source_digest if first.lock_state.entries.any?
    assert_empty first.diagnostics
    refute first.apply_blocked
  end

  def test_selection_catalog_source_destination_and_lock_changes_alter_revision
    baseline = snapshot.revision

    write_desired([%w[source example]])
    selection_revision = snapshot.revision
    refute_equal baseline, selection_revision

    @catalog_revision = "sha256:catalog-b"
    @catalog = catalog
    catalog_revision = snapshot.revision
    refute_equal selection_revision, catalog_revision

    File.write(File.join(@package, "SKILL.md"), "changed source\n")
    source_revision = snapshot.revision
    refute_equal catalog_revision, source_revision

    destination = File.join(@project, ".agents", "skills", "example")
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "SKILL.md"), "installed\n")
    destination_revision = snapshot.revision
    refute_equal source_revision, destination_revision

    write_lock
    refute_equal destination_revision, snapshot.revision
  end

  def test_unrelated_project_content_does_not_change_revision
    write_desired([%w[source example]])
    first = snapshot.revision

    File.write(File.join(@project, "README.md"), "unrelated\n")

    assert_equal first, snapshot.revision
  end

  def test_invalid_desired_state_is_a_structured_blocking_diagnostic
    path = File.join(@project, ".agent", "skills.yaml")
    File.write(path, "version: 2\nskills: []\nbundles: []\n")

    result = snapshot

    assert_nil result.desired_state
    assert result.apply_blocked
    diagnostic = result.diagnostics.find { |item| item.code == "invalid_desired_state" }
    refute_nil diagnostic
    assert diagnostic.blocks_apply
    assert_equal ".agent/skills.yaml", diagnostic.path
    assert_match("unsupported version 2", diagnostic.message)
  end

  def test_invalid_lock_explicitly_blocks_apply_and_affects_revision
    path = File.join(@project, ".agent", "skills-lock.yaml")
    File.write(path, "version: 1\nentries: []\n")
    first = snapshot

    assert_nil first.lock_state
    assert first.apply_blocked
    diagnostic = first.diagnostics.find { |item| item.code == "invalid_applied_lock" }
    refute_nil diagnostic
    assert diagnostic.blocks_apply
    assert_equal ".agent/skills-lock.yaml", diagnostic.path

    File.write(path, "version: 2\nentries: []\n")
    refute_equal first.revision, snapshot.revision
  end

  def test_locked_destination_is_observed_even_when_not_selected
    write_lock
    destination = File.join(@project, ".agents", "skills", "example")
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "SKILL.md"), "first\n")
    first = snapshot

    File.write(File.join(destination, "SKILL.md"), "second\n")
    second = snapshot

    refute_equal first.revision, second.revision
    assert_equal [".agents/skills/example"], second.destinations.map(&:path)
    assert_equal "present", second.destinations.fetch(0).status
  end

  def test_bundle_digest_covers_only_installer_skills_and_agents
    bundle_root = File.join(@root, "sdd")
    FileUtils.mkdir_p([File.join(bundle_root, "skills"), File.join(bundle_root, "agents")])
    File.write(File.join(bundle_root, "install.sh"), "#!/bin/sh\n")
    File.write(File.join(bundle_root, "skills", "skill.md"), "skill\n")
    File.write(File.join(bundle_root, "agents", "agent.md"), "agent\n")
    File.write(File.join(bundle_root, "README.md"), "ignored\n")
    @catalog = Workbench::CatalogResult.new(
      skills: [],
      bundles: [Workbench::CatalogBundle.new(
        source: "sdd", path: bundle_root, name: "sdd", materializer: "sdd-installer",
        enabled: true, diagnostics: [],
      )],
      groups: [], diagnostics: [], revision: @catalog_revision,
    )
    write_desired([], bundles: [%w[sdd sdd]])
    first = snapshot.revision

    File.write(File.join(bundle_root, "README.md"), "unrelated change\n")
    assert_equal first, snapshot.revision

    File.write(File.join(bundle_root, "install.sh"), "#!/bin/sh\nexit 1\n")
    refute_equal first, snapshot.revision
  end

  private

  def snapshot
    Workbench.build_project_snapshot(project_root: @project, catalog: @catalog)
  end

  def catalog
    Workbench::CatalogResult.new(
      skills: [Workbench::CatalogSkill.new(
        source: "source", source_directory: "example", path: @package,
        name: "example", description: "Example", enabled: true, diagnostics: [],
      )],
      bundles: [], groups: [], diagnostics: [], revision: @catalog_revision,
    )
  end

  def write_desired(skills, bundles: [])
    state = Workbench::DesiredState.new(
      skills: skills.map { |source, name| item(source, name, @catalog.skills) },
      bundles: bundles.map { |source, name| item(source, name, @catalog.bundles) },
    )
    File.write(File.join(@project, ".agent", "skills.yaml"), Workbench.serialize_desired_state(state))
  end

  def item(source, name, candidates)
    catalog_item = candidates.find { |candidate| candidate.source == source && candidate.name == name }
    Workbench::DesiredStateItem.new(source: source, name: name, catalog_item: catalog_item)
  end

  def write_lock
    entry = Workbench::AppliedLock::Entry.new(
      kind: "skill", source: "source", name: "example", source_path: "skills/example",
      owned_paths: [".agents/skills/example"], source_digest: DIGEST, installed_digest: DIGEST,
    )
    state = Workbench::AppliedLock::State.new(
      version: 1, hash_algorithm: "sha256", manifest_version: 1, entries: [entry],
    )
    File.write(File.join(@project, ".agent", "skills-lock.yaml"), Workbench::AppliedLock.serialize(state))
  end

  def filesystem_state(root)
    Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).sort.each_with_object([]) do |path, result|
      next if [".", ".."].include?(File.basename(path))

      stat = File.lstat(path)
      relative = path.delete_prefix(root + File::SEPARATOR)
      content = File.binread(path) if stat.file?
      result << [relative, stat.ftype, stat.mode, content]
    end
  end
end
