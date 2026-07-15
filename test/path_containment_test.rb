# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/path_containment"

class PathContainmentTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("path-containment-test-")
    @project = File.join(@root, "project")
    FileUtils.mkdir_p(@project)
    @project = File.realpath(@project)
    @paths = Workbench::PathContainment.new(project_root: File.realpath(@project))
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_accepts_planned_nonexistent_management_paths
    assert_equal File.join(@project, ".agent"), @paths.agent_directory
    assert_equal File.join(@project, ".agent", "skills.yaml"), @paths.desired_state_file
    assert_equal File.join(@project, ".agent", "skills-lock.yaml"), @paths.lock_file
    assert_equal File.join(@project, ".agents", "skills", "example"),
      @paths.ordinary_skill_destination("example")
    assert_equal File.join(@project, ".agents", "skills", ".example-stage-123"),
      @paths.ordinary_skill_staging_path("example", ".example-stage-123")
  end

  def test_accepts_existing_management_paths_of_the_expected_type
    FileUtils.mkdir_p(File.join(@project, ".agent"))
    File.write(File.join(@project, ".agent", "skills.yaml"), "version: 1\n")
    File.write(File.join(@project, ".agent", "skills-lock.yaml"), "version: 1\n")
    FileUtils.mkdir_p(File.join(@project, ".agents", "skills", "example"))
    FileUtils.mkdir_p(File.join(@project, ".agents", "skills", ".example-stage-123"))

    assert @paths.agent_directory
    assert @paths.desired_state_file
    assert @paths.lock_file
    assert @paths.ordinary_skill_destination("example")
    assert @paths.ordinary_skill_staging_path("example", ".example-stage-123")
  end

  def test_accepts_regular_file_at_an_ordinary_destination_for_later_replacement
    destination = File.join(@project, ".agents", "skills", "example")
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "untracked content")

    assert_equal destination, @paths.ordinary_skill_destination("example")
  end

  def test_rejects_wrong_existing_types
    File.write(File.join(@project, ".agent"), "not a directory")

    assert_raises(Workbench::PathContainmentError) { @paths.agent_directory }
    assert_raises(Workbench::PathContainmentError) { @paths.desired_state_file }

    FileUtils.rm_f(File.join(@project, ".agent"))
    FileUtils.mkdir_p(File.join(@project, ".agent", "skills.yaml"))

    assert_raises(Workbench::PathContainmentError) { @paths.desired_state_file }
  end

  def test_rejects_symlinked_management_ancestor_without_changing_its_target
    outside = File.join(@root, "outside")
    FileUtils.mkdir_p(outside)
    marker = File.join(outside, "marker")
    File.write(marker, "unchanged")
    File.symlink(outside, File.join(@project, ".agent"))

    assert_raises(Workbench::PathContainmentError) { @paths.agent_directory }
    assert_raises(Workbench::PathContainmentError) { @paths.desired_state_file }
    assert_raises(Workbench::PathContainmentError) { @paths.lock_file }
    assert_equal "unchanged", File.read(marker)
    assert_equal ["marker"], Dir.children(outside)
  end

  def test_rejects_symlinked_skill_ancestor_for_destination_staging_and_removal
    outside = File.join(@root, "outside-skills")
    FileUtils.mkdir_p(outside)
    marker = File.join(outside, "marker")
    File.write(marker, "unchanged")
    FileUtils.mkdir_p(File.join(@project, ".agents"))
    File.symlink(outside, File.join(@project, ".agents", "skills"))

    assert_raises(Workbench::PathContainmentError) do
      @paths.ordinary_skill_destination("example")
    end
    assert_raises(Workbench::PathContainmentError) do
      @paths.ordinary_skill_staging_path("example", ".example-stage-123")
    end
    assert_raises(Workbench::PathContainmentError) do
      @paths.removal_target(".agents/skills/example")
    end
    assert_equal "unchanged", File.read(marker)
    assert_equal ["marker"], Dir.children(outside)
  end

  def test_rejects_final_destination_symlink_without_following_it
    target = File.join(@root, "target")
    FileUtils.mkdir_p(target)
    marker = File.join(target, "marker")
    File.write(marker, "unchanged")
    skills = File.join(@project, ".agents", "skills")
    FileUtils.mkdir_p(skills)
    File.symlink(target, File.join(skills, "example"))

    assert_raises(Workbench::PathContainmentError) do
      @paths.ordinary_skill_destination("example")
    end
    assert_raises(Workbench::PathContainmentError) do
      @paths.removal_target(".agents/skills/example")
    end
    assert_equal "unchanged", File.read(marker)
  end

  def test_rejects_dangling_final_symlink
    skills = File.join(@project, ".agents", "skills")
    FileUtils.mkdir_p(skills)
    File.symlink(File.join(@root, "missing"), File.join(skills, "example"))

    assert_raises(Workbench::PathContainmentError) do
      @paths.removal_target(".agents/skills/example")
    end
  end

  def test_removal_target_accepts_safe_existing_and_nonexistent_paths
    directory = File.join(@project, ".agents", "skills", "example")
    file = File.join(@project, ".codex", "agents", "sdd-example.md")
    FileUtils.mkdir_p(directory)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, "agent")

    assert_equal directory, @paths.removal_target(".agents/skills/example")
    assert_equal file, @paths.removal_target(".codex/agents/sdd-example.md")
    assert_equal File.join(@project, ".agents", "skills", "missing"),
      @paths.removal_target(".agents/skills/missing")
  end

  def test_rejects_traversal_absolute_and_root_removal_paths
    [
      "../outside",
      ".agents/../outside",
      "./.agents/skills/example",
      File.join(@root, "outside"),
      "",
      ".",
      "unsafe\0path",
    ].each do |path|
      assert_raises(Workbench::PathContainmentError, path) do
        @paths.removal_target(path)
      end
    end

    ["../example", "nested/example", ".", ""].each do |name|
      assert_raises(Workbench::PathContainmentError, name) do
        @paths.ordinary_skill_destination(name)
      end
    end
  end

  def test_staging_path_must_be_a_distinct_direct_sibling
    ["example", "../stage", "nested/stage", "", "."].each do |staging_name|
      assert_raises(Workbench::PathContainmentError, staging_name) do
        @paths.ordinary_skill_staging_path("example", staging_name)
      end
    end
  end

  def test_rejects_unsupported_final_entry_type
    fifo = File.join(@project, "unsafe-fifo")
    system("mkfifo", fifo, exception: true)

    assert_raises(Workbench::PathContainmentError) do
      @paths.removal_target("unsafe-fifo")
    end
  end
end
