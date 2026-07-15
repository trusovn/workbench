# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/project_discovery"

class ProjectDiscoveryTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("project-discovery-test-")
    @repos = File.join(@root, "repos")
    FileUtils.mkdir_p(@repos)
    @discovery = Workbench::ProjectDiscovery.new(root: @root)
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_discovers_direct_non_git_directories_in_id_order
    FileUtils.mkdir_p(File.join(@repos, "zeta"))
    FileUtils.mkdir_p(File.join(@repos, "alpha"))

    projects = @discovery.projects

    assert_equal %w[alpha zeta], projects.map(&:id)
    assert_equal [
      File.realpath(File.join(@repos, "alpha")),
      File.realpath(File.join(@repos, "zeta")),
    ], projects.map(&:path)
  end

  def test_excludes_files_and_symlinks_even_when_a_symlink_points_inside_repos
    real_project = File.join(@repos, "real-project")
    FileUtils.mkdir_p(real_project)
    File.write(File.join(@repos, "notes.txt"), "not a project")
    File.symlink(real_project, File.join(@repos, "linked-project"))

    assert_equal ["real-project"], @discovery.projects.map(&:id)
  end

  def test_does_not_discover_nested_directories_as_projects
    FileUtils.mkdir_p(File.join(@repos, "parent", "nested"))

    assert_equal ["parent"], @discovery.projects.map(&:id)
  end

  def test_resolves_only_a_freshly_discovered_project_id
    project_path = File.join(@repos, "project")
    FileUtils.mkdir_p(project_path)

    project = @discovery.resolve("project")

    assert_equal "project", project.id
    assert_equal File.realpath(project_path), project.path
    assert_nil @discovery.resolve("missing")
    assert_nil @discovery.resolve("../project")
    assert_nil @discovery.resolve("project/nested")
  end

  def test_resolve_rejects_an_id_removed_after_an_earlier_scan
    project_path = File.join(@repos, "temporary")
    FileUtils.mkdir_p(project_path)
    assert_equal ["temporary"], @discovery.projects.map(&:id)

    FileUtils.rm_rf(project_path)

    assert_nil @discovery.resolve("temporary")
  end

  def test_each_scan_reflects_new_directories
    assert_empty @discovery.projects

    FileUtils.mkdir_p(File.join(@repos, "new-project"))

    assert_equal ["new-project"], @discovery.projects.map(&:id)
  end

  def test_discovery_does_not_require_or_invoke_git
    marker = File.join(@root, "git-was-invoked")
    bin = File.join(@root, "bin")
    FileUtils.mkdir_p(bin)
    git = File.join(bin, "git")
    File.write(git, "#!/bin/sh\ntouch \"#{marker}\"\nexit 99\n")
    FileUtils.chmod(0o755, git)
    FileUtils.mkdir_p(File.join(@repos, "plain-directory"))

    with_path(bin) do
      assert_equal ["plain-directory"], @discovery.projects.map(&:id)
    end
    refute File.exist?(marker), "discovery invoked git"
  end

  private

  def with_path(path)
    previous = ENV["PATH"]
    ENV["PATH"] = path
    yield
  ensure
    ENV["PATH"] = previous
  end
end
