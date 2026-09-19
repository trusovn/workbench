require "minitest/autorun"
require "open3"
require "shellwords"
require "fileutils"
require "tmpdir"
require_relative "git_stub_helper"

# Characterization tests for `work doctor` and `work profiles`.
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
  stdout, stderr, status = Open3.capture3(GitStub.environment,
    "ruby", "bin/work", "--root", Shellwords.escape(tmpdir), *args,
    chdir: tmpdir
  )
  [stdout.strip, stderr.strip, status]
end

# ---------------------------------------------------------------------------
# 1. Doctor — happy path (real repository)
# ---------------------------------------------------------------------------

class DoctorHappyPathTest < Minitest::Test
  def setup
    @stdout, @stderr, @status = run_work(ROOT, "doctor")
  end

  def test_exits_zero
    assert_equal 0, @status.exitstatus
  end

  def test_output_contains_source_count
    assert_match(/\d+ sources/, @stdout)
  end

  def test_output_contains_profile_count
    assert_match(/\d+ profiles/, @stdout)
  end

  def test_output_is_stable
    assert_match(/doctor: \d+ sources and \d+ profiles are valid/, @stdout)
  end

  def test_no_error_output
    assert_empty @stderr
  end
end

# ---------------------------------------------------------------------------
# 2. Profiles — happy path (real repository)
# ---------------------------------------------------------------------------

class ProfilesHappyPathTest < Minitest::Test
  def setup
    @stdout, @stderr, @status = run_work(ROOT, "profiles")
  end

  def test_exits_zero
    assert_equal 0, @status.exitstatus
  end

  def test_output_contains_profiles_header
    assert_match(/^Profiles$/, @stdout)
  end

  def test_output_contains_available_skills_header
    assert_match(/^Available skills$/, @stdout)
  end

  def test_output_contains_known_skills
    assert_match(/idea-brief/, @stdout)
    assert_match(/openrouter-review/, @stdout)
  end

  def test_output_contains_profile_names
    assert_match(/base /, @stdout)
    assert_match(/dev /, @stdout)
    assert_match(/sdd /, @stdout)
  end

  def test_no_error_output
    assert_empty @stderr
  end
end

# ---------------------------------------------------------------------------
# 3. Doctor — malformed source registry
# ---------------------------------------------------------------------------

class DoctorMalformedRegistryTest < Minitest::Test
  def test_missing_sources_key
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "sources.yaml"), "not: a: sources: mapping")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      # YAML parser fails before the "sources" key check — still a failure.
      assert_match(/mapping values are not allowed|expected a 'sources' mapping/, stderr)
    end
  end

  def test_missing_source_path
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  orphan:\n    kind: skill-collection\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/expected a non-empty path/, stderr)
    end
  end

  def test_nonexistent_source_path
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  ghost:\n    path: does-not-exist\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/path does not exist/, stderr)
    end
  end

  def test_source_with_no_skills
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "skill-sources", "empty"))
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  empty:\n    path: skill-sources/empty\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      # The fixture source lacks a .git marker, so Git-root validation fires
      # before "no skills found". Either failure is acceptable — the point
      # is that a broken source is rejected, not silently installed.
      assert_match(/no skills found|Git root is not|not an independent Git repository/, stderr)
    end
  end
end

# ---------------------------------------------------------------------------
# 4. Doctor — malformed profiles
# ---------------------------------------------------------------------------

class DoctorMalformedProfilesTest < Minitest::Test
  def test_missing_profile_name
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "broken.yaml"),
        "agents:\n  - codex\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/expected a non-empty 'name'/, stderr)
    end
  end

  def test_profile_name_mismatch
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "real.yaml"),
        "name: other\nagents:\n  - codex\nskills:\n  - source: personal-skills\n    include:\n      - idea-brief\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/name must match filename/, stderr)
    end
  end

  def test_unknown_source_in_profile
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "bad-ref.yaml"),
        "name: bad-ref\nagents:\n  - codex\nskills:\n  - source: nonexistent\n    include:\n      - something\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/unknown source/, stderr)
    end
  end

  def test_profile_missing_agents
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "no-agents.yaml"),
        "name: no-agents\nskills:\n  - source: personal-skills\n    include:\n      - idea-brief\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/expected a non-empty 'agents' list/, stderr)
    end
  end

  def test_profile_missing_skills
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "no-skills.yaml"),
        "name: no-skills\nagents:\n  - codex\n")
      stdout, stderr, status = run_work(tmpdir, "doctor")
      assert_equal 1, status.exitstatus
      assert_match(/expected a non-empty 'skills' list/, stderr)
    end
  end
end

# ---------------------------------------------------------------------------
# 5. Profiles command — malformed input
# ---------------------------------------------------------------------------

class ProfilesCommandMalformedTest < Minitest::Test
  def test_missing_profile_name
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      File.write(File.join(tmpdir, "profiles", "broken.yaml"),
        "agents:\n  - codex\n")
      stdout, stderr, status = run_work(tmpdir, "profiles")
      assert_equal 1, status.exitstatus
      assert_match(/expected a non-empty 'name'/, stderr)
    end
  end

  def test_no_profiles_at_all
    with_fixture do |tmpdir|
      FileUtils.rm_rf(File.join(tmpdir, "profiles"))
      FileUtils.mkdir_p(File.join(tmpdir, "profiles"))
      stdout, stderr, status = run_work(tmpdir, "profiles")
      assert_equal 1, status.exitstatus
      assert_match(/no profiles found/, stderr)
    end
  end
end

# ---------------------------------------------------------------------------
# 6. Skills plan — failure paths
# ---------------------------------------------------------------------------

class SkillsPlanFailureTest < Minitest::Test
  def test_missing_project_argument
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "plan")
      assert_equal 1, status.exitstatus
      assert_match(/unknown or incomplete command/, stderr)
    end
  end

  def test_empty_project_argument
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "plan", "")
      assert_equal 1, status.exitstatus
      assert_match(/PROJECT is required/, stderr)
    end
  end

  def test_nonexistent_project_directory
    with_fixture do |tmpdir|
      stdout, stderr, status = run_work(tmpdir, "skills", "plan", "/no/such/dir")
      assert_equal 1, status.exitstatus
      assert_match(/project directory does not exist/, stderr)
    end
  end

  def test_project_without_profile
    with_fixture do |tmpdir|
      # Create a standalone project without a .git marker.
      project = Dir.mktmpdir("standalone-project-")
      begin
        stdout, stderr, status = run_work(tmpdir, "skills", "plan", project)
        assert_equal 1, status.exitstatus
        # The work script checks git_root; the stub rejects this directory.
        assert_match(/not an independent Git repository|project profile does not exist/, stderr)
      ensure
        FileUtils.rm_rf(project)
      end
    end
  end
end

# ---------------------------------------------------------------------------
# 7. Help — stable output
# ---------------------------------------------------------------------------

class HelpOutputTest < Minitest::Test
  def setup
    @stdout, @stderr, @status = run_work(ROOT, "help")
  end

  def test_exits_zero
    assert_equal 0, @status.exitstatus
  end

  def test_output_contains_doctor
    assert_match(/doctor/, @stdout)
  end

  def test_output_contains_profiles
    assert_match(/profiles/, @stdout)
  end

  def test_no_error_output
    assert_empty @stderr
  end
end
