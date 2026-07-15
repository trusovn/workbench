require "minitest/autorun"
require "open3"
require "shellwords"
require "fileutils"
require "tmpdir"

# Characterization tests for `work skills plan` and `work skills apply`.
# All fixtures are temporary copies of the real repository;
# the real worktree is never modified.

ROOT = File.expand_path("..", __dir__)
WORK  = File.join(ROOT, "bin", "work")

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Build a disposable root fixture and return the temporary directory path.
# If +block+ is given, the fixture path is yielded for one-time setup.
def with_fixture(&block)
  tmpdir = Dir.mktmpdir("workbench-test-")
  # Copy essential files/dirs that every fixture needs.
  FileUtils.cp_r(File.join(ROOT, ".gitignore"), File.join(tmpdir, ".gitignore"))
  FileUtils.cp_r(File.join(ROOT, "bin"),      File.join(tmpdir, "bin"))
  FileUtils.cp_r(File.join(ROOT, "sources.yaml"), File.join(tmpdir, "sources.yaml"))
  FileUtils.cp_r(File.join(ROOT, "skill-sources"), File.join(tmpdir, "skill-sources"))
  FileUtils.cp_r(File.join(ROOT, "repos"),     File.join(tmpdir, "repos"))
  FileUtils.cp_r(File.join(ROOT, ".git"),      File.join(tmpdir, ".git"))
  begin
    yield tmpdir if block_given?
    tmpdir
  ensure
    FileUtils.rm_rf(tmpdir)
  end
end

def run_work(tmpdir, *args)
  stdout, stderr, status = Open3.capture3(
    "ruby", "bin/work", "--root", Shellwords.escape(tmpdir), *args,
    chdir: tmpdir
  )
  [stdout.strip, stderr.strip, status]
end

# ---------------------------------------------------------------------------
# 1. Skills plan — happy path (valid project with profile)
# ---------------------------------------------------------------------------

class SkillsPlanHappyPathTest < Minitest::Test
  def setup
    @project = Dir.mktmpdir("planned-project-")
    # The project must be an independent Git repository; project_path()
    # calls git_root() which rejects anything without a .git.
    Open3.capture2e("git", "init", chdir: @project)
    Open3.capture2e("git", "config", "user.email", "test@test.com", chdir: @project)
    Open3.capture2e("git", "config", "user.name", "Test", chdir: @project)
    # Create the project profile that references workbench profiles by name.
    profile_path = File.join(@project, ".agent", "profile.yaml")
    FileUtils.mkdir_p(File.dirname(profile_path))
    File.write(profile_path, "profiles:\n  - sdd\n")
    # Commit so git_root() succeeds.
    Open3.capture2e("git", "add", ".", chdir: @project)
    Open3.capture2e("git", "commit", "-m", "initial", chdir: @project)
  end

  def teardown
    FileUtils.rm_rf(@project)
  end

  def test_exits_zero
    stdout, stderr, status = run_work(ROOT, "skills", "plan", @project)
    assert_equal 0, status.exitstatus
    assert_empty stderr
  end

  def test_outputs_cd_to_project
    stdout, _stderr, _status = run_work(ROOT, "skills", "plan", @project)
    assert_match(/\Acd /, stdout)
  end

  def test_outputs_npx_install_command
    stdout, _stderr, _status = run_work(ROOT, "skills", "plan", @project)
    assert_match(/npx --yes skills add/, stdout)
  end

  def test_npx_command_contains_source_path
    stdout, _stderr, _status = run_work(ROOT, "skills", "plan", @project)
    assert_match(/skill-sources\/sdd/, stdout)
  end

  def test_npx_command_contains_skills
    stdout, _stderr, _status = run_work(ROOT, "skills", "plan", @project)
    assert_match(/--skill sdd-/, stdout)
  end

  def test_npx_command_contains_agents
    stdout, _stderr, _status = run_work(ROOT, "skills", "plan", @project)
    assert_match(/--agent codex/, stdout)
    assert_match(/--agent claude-code/, stdout)
  end

  def test_npx_command_contains_copy_and_yes
    assert_match(/--copy --yes/, run_work(ROOT, "skills", "plan", @project)[0])
  end
end

# ---------------------------------------------------------------------------
# 2. Skills apply — failure paths
# ---------------------------------------------------------------------------

class SkillsApplyFailureTest < Minitest::Test
  def test_missing_project_argument
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "apply")
      assert_equal 1, status.exitstatus
      assert_match(/unknown or incomplete command/, stderr)
    end
  end

  def test_empty_project_argument
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "apply", "")
      assert_equal 1, status.exitstatus
      assert_match(/PROJECT is required/, stderr)
    end
  end

  def test_nonexistent_project_directory
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "apply", "/no/such/dir")
      assert_equal 1, status.exitstatus
      assert_match(/project directory does not exist/, stderr)
    end
  end

  def test_project_without_profile
    with_fixture do |tmpdir|
      project = Dir.mktmpdir("standalone-project-")
      begin
        stdout, stderr, status = run_work(tmpdir, "skills", "apply", project)
        assert_equal 1, status.exitstatus
        # The work script checks git_root; standalone dir is not a git repo
        assert_match(/not an independent Git repository|project profile does not exist/, stderr)
      ensure
        FileUtils.rm_rf(project)
      end
    end
  end

  def test_unknown_profile
    with_fixture do |tmpdir|
      # The fixture must contain at least one profile so that
      # profile_registry() returns a registry instead of "no profiles found".
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "placeholder.yaml"),
        "name: placeholder\nagents:\n  - codex\nskills:\n  - source: personal-skills\n    include:\n      - idea-brief\n")

      project = Dir.mktmpdir("unknown-profile-project-")
      # Must be a git repo for project_path() to succeed past git_root check.
      Open3.capture2e("git", "init", chdir: project)
      Open3.capture2e("git", "config", "user.email", "test@test.com", chdir: project)
      Open3.capture2e("git", "config", "user.name", "Test", chdir: project)
      profile_path = File.join(project, ".agent", "profile.yaml")
      FileUtils.mkdir_p(File.dirname(profile_path))
      File.write(profile_path, "profiles:\n  - nonexistent\n")
      Open3.capture2e("git", "add", ".", chdir: project)
      Open3.capture2e("git", "commit", "-m", "initial", chdir: project)
      begin
        stdout, stderr, status = run_work(tmpdir, "skills", "apply", project)
        assert_equal 1, status.exitstatus
        assert_match(/unknown profile/, stderr)
      ensure
        FileUtils.rm_rf(project)
      end
    end
  end
end
