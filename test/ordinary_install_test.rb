# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/ordinary_install"

class OrdinaryInstallTest < Minitest::Test
  Action = Struct.new(
    :action,
    :name,
    :package_path,
    :source_digest,
    :destination,
    :destination_digest,
    :lock_entry,
    keyword_init: true,
  )

  def setup
    @root = Dir.mktmpdir("ordinary-install-test-")
    @project = File.join(@root, "project")
    @source = File.join(@root, "source", "skills", "example")
    FileUtils.mkdir_p([@project, File.join(@source, "nested")])
    File.write(File.join(@source, "SKILL.md"), "---\nname: example\ndescription: Example\n---\n")
    File.write(File.join(@source, "nested", "run.sh"), "#!/bin/sh\n")
    File.chmod(0o755, File.join(@source, "nested", "run.sh"))
    File.symlink("nested/run.sh", File.join(@source, "run"))
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_adds_an_exact_complete_copy_and_returns_a_verified_result
    lock_entry = Object.new
    result = install(action("add", lock_entry: lock_entry))

    assert_equal source_digest, manifest(destination)
    assert_equal "#!/bin/sh\n", File.read(File.join(destination, "nested", "run.sh"))
    assert File.executable?(File.join(destination, "nested", "run.sh"))
    assert_equal "nested/run.sh", File.readlink(File.join(destination, "run"))
    assert_equal "add", result.action
    assert_equal ".agents/skills/example", result.destination
    assert_equal source_digest, result.source_digest
    assert_equal source_digest, result.installed_digest
    assert_same lock_entry, result.lock_entry
    assert_empty staging_paths
  end

  def test_updates_only_the_named_destination
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "local.txt"), "replace me")
    adjacent = File.join(@project, ".agents", "skills", "unmanaged")
    FileUtils.mkdir_p(adjacent)
    File.write(File.join(adjacent, "keep.txt"), "unchanged")
    before = manifest(destination)

    result = install(action("update", destination_digest: before))

    assert_equal source_digest, result.installed_digest
    refute File.exist?(File.join(destination, "local.txt"))
    assert_equal "unchanged", File.read(File.join(adjacent, "keep.txt"))
    assert_empty staging_paths
  end

  def test_replaces_a_regular_file_destination
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "untracked file")
    before = Workbench::OrdinaryInstall.destination_digest(destination)

    install(action("update", destination_digest: before))

    assert File.directory?(destination)
    assert_equal source_digest, manifest(destination)
  end

  def test_rejects_unsupported_or_escaping_source_content_without_mutating_destination
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "keep.txt"), "unchanged")
    destination_before = manifest(destination)

    expected_source = source_digest
    fifo = File.join(@source, "fifo")
    system("mkfifo", fifo, exception: true)
    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("update", source_digest: expected_source, destination_digest: destination_before))
    end
    assert_equal destination_before, manifest(destination)
    assert_empty staging_paths

    FileUtils.rm_f(fifo)
    File.symlink("../../../../outside", File.join(@source, "escape"))
    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("update", source_digest: expected_source, destination_digest: destination_before))
    end
    assert_equal destination_before, manifest(destination)
    assert_empty staging_paths
  end

  def test_source_change_during_copy_fails_before_replacing_destination_and_cleans_staging
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "keep.txt"), "unchanged")
    destination_before = manifest(destination)
    expected_source = source_digest
    copier = lambda do |source, staged|
      FileUtils.copy_entry(source, staged, true, false, false)
      File.write(File.join(source, "changed.txt"), "changed during copy")
    end

    assert_raises(Workbench::OrdinaryInstallError) do
      install(
        action("update", source_digest: expected_source, destination_digest: destination_before),
        copier: copier,
      )
    end

    assert_equal destination_before, manifest(destination)
    assert_empty staging_paths
  end

  def test_stale_destination_and_symlinked_destination_fail_without_touching_adjacent_content
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "content"), "previewed")
    previewed = manifest(destination)
    File.write(File.join(destination, "content"), "changed later")

    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("update", destination_digest: previewed))
    end
    assert_equal "changed later", File.read(File.join(destination, "content"))
    assert_empty staging_paths

    FileUtils.rm_rf(destination)
    outside = File.join(@root, "outside")
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, "marker"), "unchanged")
    File.symlink(outside, destination)

    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("update", destination_digest: previewed))
    end
    assert_equal "unchanged", File.read(File.join(outside, "marker"))
    assert_empty staging_paths
  end

  def test_copy_failure_cleans_task_owned_staging_and_rejects_non_install_actions
    copier = lambda do |_source, staged|
      File.write(File.join(staged, "partial"), "partial")
      raise IOError, "injected copy failure"
    end

    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("add"), copier: copier)
    end
    refute File.exist?(destination)
    assert_empty staging_paths

    assert_raises(Workbench::OrdinaryInstallError) do
      install(action("remove"))
    end
  end

  private

  def action(kind, source_digest: nil, destination_digest: nil, lock_entry: nil)
    Action.new(
      action: kind,
      name: "example",
      package_path: @source,
      source_digest: source_digest || manifest(@source),
      destination: ".agents/skills/example",
      destination_digest: destination_digest,
      lock_entry: lock_entry,
    )
  end

  def install(item, copier: nil)
    options = { project_root: @project }
    options[:copier] = copier if copier
    Workbench::OrdinaryInstall.new(**options).install(item)
  end

  def destination
    File.join(@project, ".agents", "skills", "example")
  end

  def source_digest
    manifest(@source)
  end

  def manifest(path)
    Workbench::TreeManifest.build(path).digest
  end

  def staging_paths
    parent = File.join(@project, ".agents", "skills")
    return [] unless File.directory?(parent)

    Dir.children(parent).grep(/\A\.example-stage-/)
  end
end
