# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"
require "yaml"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/apply_orchestration"

class ApplyRecoveryTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("apply-recovery-test-")
    @project = File.join(@root, "project")
    @source_root = File.join(@root, "source", "skills")
    FileUtils.mkdir_p([File.join(@project, ".agent"), @source_root])
    write_package("alpha", "canonical alpha\n")
    write_package("beta", "canonical beta\n")
    @catalog = catalog(%w[alpha beta])
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_copy_failure_keeps_earlier_checkpoint_and_fresh_preview_converges_without_touching_unmanaged_content
    write_destination("removed", "managed removed\n")
    write_lock([lock_entry("removed")])
    preserved = write_preserved_content
    preview = build_preview(%w[alpha beta])
    installer = Workbench::OrdinaryInstall.new(
      project_root: @project,
      copier: lambda do |source, staged|
        FileUtils.copy_entry(source, staged, true, false, false)
        raise IOError, "injected copy failure" if File.basename(source) == "beta"
      end,
    )

    result = apply(preview, installer: installer)

    assert_equal %w[alpha], result.completed_actions.map(&:name)
    assert_equal ["beta", "materialize"], [result.failure.action.name, result.failure.stage]
    assert_match("injected copy failure", result.failure.message)
    assert_equal preview.yaml_diff.after_yaml, File.binread(desired_path)
    assert_equal %w[alpha removed], read_lock.entries.map(&:name).sort
    assert_equal package_digest("alpha"), destination_digest("alpha")
    refute File.exist?(destination("beta"))
    assert File.exist?(destination("removed"))
    assert_preserved_content(preserved)

    repair = build_saved_preview
    assert_equal [
      ["alpha", "unchanged", "none"],
      ["beta", "add", "upsert"],
      ["removed", "remove", "remove"],
    ], action_summary(repair)

    retried = apply(repair)

    assert_nil retried.failure
    assert_equal %w[alpha beta removed], retried.completed_actions.map(&:name)
    assert_equal %w[alpha beta], read_lock.entries.map(&:name).sort
    assert_equal package_digest("beta"), destination_digest("beta")
    refute File.exist?(destination("removed"))
    assert_preserved_content(preserved)
  end

  def test_replace_failure_does_not_checkpoint_the_failed_update_and_retry_repairs_it
    write_destination("beta", "local beta\n")
    beta_before = File.binread(File.join(destination("beta"), "SKILL.md"))
    preview = build_preview(%w[alpha beta])

    result = apply(
      preview,
      installer: ReplaceFailingInstaller.new(project_root: @project, fail_name: "beta"),
    )

    assert_equal %w[alpha], result.completed_actions.map(&:name)
    assert_equal ["beta", "materialize"], [result.failure.action.name, result.failure.stage]
    assert_match("injected replace failure", result.failure.message)
    assert_equal %w[alpha], read_lock.entries.map(&:name)
    assert_equal beta_before, File.binread(File.join(destination("beta"), "SKILL.md"))
    assert_empty staging_paths("beta")

    repair = build_saved_preview
    assert_equal [
      ["alpha", "unchanged", "none"],
      ["beta", "update", "upsert"],
    ], action_summary(repair)
    assert_nil apply(repair).failure
    assert_equal %w[alpha beta], read_lock.entries.map(&:name).sort
    assert_equal package_digest("beta"), destination_digest("beta")
  end

  def test_checkpoint_failure_leaves_materialized_action_unowned_until_preview_and_retry_checkpoint_it
    preview = build_preview(%w[alpha beta])
    lock_store = FailingCheckpointStore.new(@project, fail_name: "beta")

    result = apply(preview, lock_store: lock_store)

    assert_equal %w[alpha], result.completed_actions.map(&:name)
    assert_equal ["beta", "checkpoint"], [result.failure.action.name, result.failure.stage]
    assert_match("injected beta checkpoint failure", result.failure.message)
    assert_equal %w[alpha], read_lock.entries.map(&:name)
    assert_equal package_digest("alpha"), destination_digest("alpha")
    assert_equal package_digest("beta"), destination_digest("beta")
    assert_equal preview.yaml_diff.after_yaml, File.binread(desired_path)

    repair = build_saved_preview
    assert_equal [
      ["alpha", "unchanged", "none"],
      ["beta", "unchanged", "upsert"],
    ], action_summary(repair)
    assert_nil apply(repair).failure
    assert_equal %w[alpha beta], read_lock.entries.map(&:name).sort
  end

  def test_source_change_during_copy_is_detected_before_destination_replacement
    write_destination("beta", "local beta\n")
    destination_before = destination_digest("beta")
    preview = build_preview(%w[beta])
    installer = Workbench::OrdinaryInstall.new(
      project_root: @project,
      copier: lambda do |source, staged|
        FileUtils.copy_entry(source, staged, true, false, false)
        File.write(File.join(source, "changed-during-copy"), "changed\n")
      end,
    )

    result = apply(preview, installer: installer)

    assert_empty result.completed_actions
    assert_equal ["beta", "materialize"], [result.failure.action.name, result.failure.stage]
    assert_match("canonical source changed before installation", result.failure.message)
    assert_equal destination_before, destination_digest("beta")
    assert_empty read_lock.entries
    assert_empty staging_paths("beta")
  end

  def test_destination_digest_is_rechecked_after_copy_immediately_before_replacement
    write_destination("beta", "previewed beta\n")
    preview = build_preview(%w[beta])
    installer = Workbench::OrdinaryInstall.new(
      project_root: @project,
      copier: lambda do |source, staged|
        FileUtils.copy_entry(source, staged, true, false, false)
        File.write(File.join(destination("beta"), "SKILL.md"), "external edit during copy\n")
      end,
    )

    result = apply(preview, installer: installer)

    assert_empty result.completed_actions
    assert_equal ["beta", "materialize"], [result.failure.action.name, result.failure.stage]
    assert_match("update destination changed before installation", result.failure.message)
    assert_equal "external edit during copy\n", File.binread(File.join(destination("beta"), "SKILL.md"))
    assert_empty read_lock.entries
    assert_empty staging_paths("beta")
  end

  def test_destination_path_is_rechecked_after_copy_immediately_before_replacement
    write_destination("beta", "previewed beta\n")
    outside = File.join(@root, "outside")
    FileUtils.mkdir_p(outside)
    File.binwrite(File.join(outside, "keep.bin"), "outside\x00bytes".b)
    preview = build_preview(%w[beta])
    installer = Workbench::OrdinaryInstall.new(
      project_root: @project,
      copier: lambda do |source, staged|
        FileUtils.copy_entry(source, staged, true, false, false)
        FileUtils.rm_rf(destination("beta"))
        File.symlink(outside, destination("beta"))
      end,
    )

    result = apply(preview, installer: installer)

    assert_empty result.completed_actions
    assert_equal ["beta", "materialize"], [result.failure.action.name, result.failure.stage]
    assert_match(/symlink|real directory/, result.failure.message)
    assert File.symlink?(destination("beta"))
    assert_equal "outside\x00bytes".b, File.binread(File.join(outside, "keep.bin"))
    assert_empty read_lock.entries
    assert_empty staging_paths("beta")
  end

  private

  class ReplaceFailingInstaller < Workbench::OrdinaryInstall
    def initialize(project_root:, fail_name:)
      @fail_name = fail_name
      super(project_root: project_root)
    end

    private

    def remove_destination!(destination)
      if File.basename(destination) == @fail_name
        raise IOError, "injected replace failure"
      end

      super
    end
  end

  class FailingCheckpointStore
    def initialize(project, fail_name:)
      @delegate = Workbench::AppliedLock::Store.new(project_root: project)
      @fail_name = fail_name
    end

    def read
      @delegate.read
    end

    def write(state)
      if state.entries.any? { |entry| entry.name == @fail_name }
        raise Workbench::AppliedLockError, "injected #{@fail_name} checkpoint failure"
      end

      @delegate.write(state)
    end
  end

  def apply(preview, **dependencies)
    Workbench.apply_preview(
      project_root: @project,
      catalog: @catalog,
      preview: preview,
      **dependencies,
    )
  end

  def build_preview(names)
    build_preview_for_draft(draft(names))
  end

  def build_saved_preview
    document = YAML.safe_load(File.binread(desired_path), aliases: false)
    build_preview_for_draft(document)
  end

  def build_preview_for_draft(document)
    current = Workbench.build_project_snapshot(project_root: @project, catalog: @catalog)
    Workbench.preview_project(
      project_root: @project,
      catalog: @catalog,
      draft: document,
      expected_catalog_revision: @catalog.revision,
      expected_project_revision: current.revision,
    )
  end

  def draft(names)
    {
      "version" => 1,
      "skills" => names.map { |name| { "source" => "source", "name" => name } },
      "bundles" => [],
    }
  end

  def catalog(names)
    Workbench::CatalogResult.new(
      skills: names.map do |name|
        Workbench::CatalogSkill.new(
          source: "source",
          source_directory: name,
          path: File.join(@source_root, name),
          name: name,
          description: name,
          enabled: true,
          diagnostics: [],
        )
      end,
      bundles: [],
      groups: [],
      diagnostics: [],
      revision: "sha256:catalog",
    )
  end

  def write_package(name, content)
    path = File.join(@source_root, name)
    FileUtils.mkdir_p(path)
    File.binwrite(File.join(path, "SKILL.md"), content)
  end

  def write_destination(name, content)
    FileUtils.mkdir_p(destination(name))
    File.binwrite(File.join(destination(name), "SKILL.md"), content)
  end

  def destination(name)
    File.join(@project, ".agents", "skills", name)
  end

  def destination_digest(name)
    Workbench::OrdinaryInstall.destination_digest(destination(name))
  end

  def package_digest(name)
    Workbench::TreeManifest.build(File.join(@source_root, name)).digest
  end

  def lock_entry(name)
    digest = "sha256:#{'a' * 64}"
    Workbench::AppliedLock::Entry.new(
      kind: "skill",
      source: "source",
      name: name,
      source_path: "skills/#{name}",
      owned_paths: [".agents/skills/#{name}"],
      source_digest: digest,
      installed_digest: digest,
    )
  end

  def write_lock(entries)
    state = Workbench::AppliedLock::State.new(
      version: 1,
      hash_algorithm: "sha256",
      manifest_version: 1,
      entries: entries,
    )
    Workbench::AppliedLock::Store.new(project_root: @project).write(state)
  end

  def read_lock
    Workbench::AppliedLock::Store.new(project_root: @project).read
  end

  def desired_path
    File.join(@project, ".agent", "skills.yaml")
  end

  def action_summary(preview)
    preview.actions.map { |action| [action.name, action.action, action.lock_change] }
  end

  def staging_paths(name)
    Dir.glob(File.join(@project, ".agents", "skills", ".#{name}-stage-*"))
  end

  def write_preserved_content
    paths = {
      File.join(destination("local-only"), "SKILL.md") => "local\x00skill".b,
      File.join(@project, ".agents", "adjacent.bin") => "adjacent\xffcontent".b,
      File.join(@project, "project-note.bin") => "project\x00note".b,
    }
    paths.each do |path, content|
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, content)
    end
    paths
  end

  def assert_preserved_content(expected)
    expected.each do |path, content|
      assert_equal content, File.binread(path), "expected #{path} to remain byte-for-byte intact"
    end
  end
end
