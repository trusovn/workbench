# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/apply_orchestration"

class SddMaterializationTest < Minitest::Test
  EXPECTED_AGENTS = %w[
    sdd-analyst.toml
    sdd-critic.toml
    sdd-devils-advocate.toml
    sdd-domain-investigator.toml
    sdd-explorer.toml
    sdd-implementer.toml
    sdd-researcher.toml
    sdd-reviewer.toml
    sdd-strategist.toml
    sdd-test-author.toml
  ].freeze

  def setup
    @root = Dir.mktmpdir("sdd-materialization-test-")
    @project = File.join(@root, "project")
    @source = File.join(@root, "sdd")
    FileUtils.mkdir_p([
      File.join(@project, ".agent"),
      File.join(@source, "skills", "specify"),
      File.join(@source, "agents"),
    ])
    File.write(File.join(@source, "install.sh"), "#!/bin/sh\n")
    File.chmod(0o755, File.join(@source, "install.sh"))
    File.write(File.join(@source, "skills", "specify", "SKILL.md"), "canonical skill\n")
    File.write(File.join(@source, "agents", "analyst.md"), "canonical agent\n")
    @catalog = catalog
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_install_executes_exact_argv_and_checkpoints_exact_verified_outputs
    runner = InstallerRunner.new(@source, @project)

    result = apply(preview(selected: true), runner)

    assert_nil result.failure
    assert_equal [expected_argv], runner.argvs
    assert_equal ["sdd"], result.completed_actions.map(&:name)
    entry = read_lock.entries.fetch(0)
    assert_equal "bundle", entry.kind
    assert_equal expected_owned_paths, entry.owned_paths
    assert_equal bundle_digest, entry.source_digest
    assert_nil entry.installed_digest

    unchanged_runner = InstallerRunner.new(@source, @project, success: false)
    unchanged = apply(preview(selected: true), unchanged_runner)
    assert_nil unchanged.failure
    assert_equal ["unchanged"], unchanged.completed_actions.map(&:action)
    assert_empty unchanged_runner.argvs
  end

  def test_reinstall_and_uninstall_converge_as_one_checkpointed_entry
    install_runner = InstallerRunner.new(@source, @project)
    assert_nil apply(preview(selected: true), install_runner).failure
    File.write(File.join(@project, ".agents", "skills", "sdd", "skills", "specify", "SKILL.md"), "edited\n")

    reinstall_runner = InstallerRunner.new(@source, @project)
    reinstall = apply(preview(selected: true), reinstall_runner)

    assert_nil reinstall.failure
    assert_equal [expected_argv], reinstall_runner.argvs
    assert_equal "canonical skill\n", File.read(
      File.join(@project, ".agents", "skills", "sdd", "skills", "specify", "SKILL.md"),
    )
    assert_equal expected_owned_paths, read_lock.entries.fetch(0).owned_paths

    remove_runner = InstallerRunner.new(@source, @project)
    removed = apply(preview(selected: false), remove_runner)

    assert_nil removed.failure
    assert_equal [expected_argv + ["--uninstall"]], remove_runner.argvs
    assert_empty read_lock.entries
    expected_owned_paths.each { |path| refute File.exist?(File.join(@project, path)) }
  end

  def test_runner_failure_does_not_advance_the_lock
    runner = InstallerRunner.new(@source, @project, success: false)

    result = apply(preview(selected: true), runner)

    assert_equal "materialize", result.failure.stage
    assert_match("installer exited 7", result.failure.message)
    assert_empty result.completed_actions
    assert_empty read_lock.entries
  end

  def test_missing_or_unexpected_output_does_not_advance_the_lock
    [{ missing: "sdd-reviewer.toml" }, { extra: "sdd-unexpected.toml" }].each do |fault|
      reset_project_state
      runner = InstallerRunner.new(@source, @project, **fault)

      result = apply(preview(selected: true), runner)

      assert_equal "materialize", result.failure.stage
      assert_empty result.completed_actions
      assert_empty read_lock.entries
    end
  end

  def test_source_change_during_runner_does_not_advance_the_lock
    runner = InstallerRunner.new(@source, @project, mutate_source: true)

    result = apply(preview(selected: true), runner)

    assert_equal "materialize", result.failure.stage
    assert_match("canonical SDD source changed during materialization", result.failure.message)
    assert_empty read_lock.entries
  end

  private

  class Result
    attr_reader :stdout, :stderr, :exitstatus

    def initialize(success:, stdout: "", stderr: "")
      @success = success
      @stdout = stdout
      @stderr = stderr
      @exitstatus = success ? 0 : 7
    end

    def success?
      @success
    end
  end

  class InstallerRunner
    attr_reader :argvs

    def initialize(source, project, success: true, missing: nil, extra: nil, mutate_source: false)
      @source = source
      @project = project
      @success = success
      @missing = missing
      @extra = extra
      @mutate_source = mutate_source
      @argvs = []
    end

    def call(argv)
      @argvs << argv
      return Result.new(success: false, stderr: "injected failure") unless @success

      argv.last == "--uninstall" ? uninstall : install
      if @mutate_source
        File.open(File.join(@source, "agents", "analyst.md"), "a") { |file| file.write("changed\n") }
      end
      Result.new(success: true)
    end

    private

    def install
      uninstall
      bundle = File.join(@project, ".agents", "skills", "sdd")
      FileUtils.mkdir_p(bundle)
      FileUtils.cp_r(File.join(@source, "skills"), bundle)
      FileUtils.cp_r(File.join(@source, "agents"), bundle)
      agents = File.join(@project, ".codex", "agents")
      FileUtils.mkdir_p(agents)
      (EXPECTED_AGENTS - [@missing]).each do |name|
        File.write(File.join(agents, name), "generated #{name}\n")
      end
      File.write(File.join(agents, @extra), "unexpected\n") if @extra
    end

    def uninstall
      FileUtils.rm_rf(File.join(@project, ".agents", "skills", "sdd"))
      EXPECTED_AGENTS.each { |name| FileUtils.rm_f(File.join(@project, ".codex", "agents", name)) }
    end
  end

  def apply(preview_result, runner)
    Workbench.apply_preview(
      project_root: @project,
      catalog: @catalog,
      preview: preview_result,
      process_runner: runner,
    )
  end

  def preview(selected:)
    current = Workbench.build_project_snapshot(project_root: @project, catalog: @catalog)
    Workbench.preview_project(
      project_root: @project,
      catalog: @catalog,
      draft: {
        "version" => 1,
        "skills" => [],
        "bundles" => selected ? [{ "source" => "sdd", "name" => "sdd" }] : [],
      },
      expected_catalog_revision: @catalog.revision,
      expected_project_revision: current.revision,
    )
  end

  def catalog
    bundle = Workbench::CatalogBundle.new(
      source: "sdd", path: @source, name: "sdd", materializer: "sdd-installer",
      enabled: true, diagnostics: [],
    )
    Workbench::CatalogResult.new(
      skills: [], bundles: [bundle], groups: [], diagnostics: [], revision: "sha256:catalog",
    )
  end

  def expected_argv
    [File.join(@source, "install.sh"), "codex", "--src", @source, "--prefix", @project]
  end

  def expected_owned_paths
    ([".agents/skills/sdd"] + EXPECTED_AGENTS.map { |name| ".codex/agents/#{name}" }).sort
  end

  def read_lock
    Workbench::AppliedLock::Store.new(project_root: @project).read
  end

  def bundle_digest
    state = Workbench::DesiredState.new(
      skills: [],
      bundles: [Workbench::DesiredStateItem.new(
        source: "sdd", name: "sdd", catalog_item: @catalog.bundles.fetch(0),
      )],
    )
    Workbench.build_project_snapshot(
      project_root: @project, catalog: @catalog, additional_desired_state: state,
    ).sources.fetch(0).digest
  end

  def reset_project_state
    FileUtils.rm_rf(File.join(@project, ".agents"))
    FileUtils.rm_rf(File.join(@project, ".codex"))
    FileUtils.rm_f(File.join(@project, ".agent", "skills.yaml"))
    FileUtils.rm_f(File.join(@project, ".agent", "skills-lock.yaml"))
  end
end
