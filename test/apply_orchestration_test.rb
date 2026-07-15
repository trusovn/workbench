# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/apply_orchestration"

class ApplyOrchestrationTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("apply-orchestration-test-")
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

  def test_saves_desired_state_then_runs_selected_actions_before_removals_and_checkpoints_each
    write_destination("beta", "local beta\n")
    write_destination("removed", "managed removed\n")
    write_lock([lock_entry("removed")])
    preview = build_preview(%w[alpha beta])
    events = []
    desired_store = RecordingDesiredStore.new(@project, events)
    lock_store = RecordingLockStore.new(@project, events)
    installer = RecordingInstaller.new(@project, events, desired_path)
    remover = RecordingRemover.new(@project, events)

    result = apply(
      preview,
      desired_store: desired_store,
      lock_store: lock_store,
      installer: installer,
      remover: remover,
    )

    assert_nil result.failure
    assert_equal %w[alpha beta removed], result.completed_actions.map(&:name)
    assert_equal [
      "desired",
      "install:alpha", "lock:alpha,removed",
      "install:beta", "lock:alpha,beta,removed",
      "remove:removed", "lock:alpha,beta",
    ], events
    assert_equal preview.yaml_diff.after_yaml, File.read(desired_path)
    assert_equal %w[alpha beta], read_lock.entries.map(&:name)
  end

  def test_stops_at_first_action_failure_without_checkpointing_it
    write_destination("removed", "managed removed\n")
    write_lock([lock_entry("removed")])
    preview = build_preview(%w[alpha beta])
    events = []
    installer = RecordingInstaller.new(@project, events, desired_path, fail_name: "beta")
    lock_store = RecordingLockStore.new(@project, events)

    result = apply(preview, installer: installer, lock_store: lock_store,
      remover: RecordingRemover.new(@project, events))

    assert_equal %w[alpha], result.completed_actions.map(&:name)
    assert_equal "beta", result.failure.action.name
    assert_equal "materialize", result.failure.stage
    assert_match("injected beta failure", result.failure.message)
    assert_equal ["install:alpha", "lock:alpha,removed", "install:beta"], events
    assert_equal %w[alpha removed], read_lock.entries.map(&:name)
    assert_equal preview.yaml_diff.after_yaml, File.read(desired_path)
  end

  def test_rejects_a_stale_preview_before_writing
    preview = build_preview(%w[alpha])
    File.write(File.join(@source_root, "alpha", "changed"), "changed after preview\n")
    before = filesystem_state

    error = assert_raises(Workbench::PreviewStaleError) { apply(preview) }

    assert_equal "project", error.input
    assert_equal before, filesystem_state
    refute File.exist?(desired_path)
  end

  def test_desired_state_store_atomically_replaces_the_exact_canonical_yaml
    old_path = desired_path
    File.write(old_path, "old\n")
    old_inode = File.stat(old_path).ino
    state = Workbench.parse_desired_state(
      Workbench.serialize_desired_state(desired_state(%w[beta alpha])),
      catalog: @catalog,
    )

    Workbench::DesiredStateStore.new(project_root: @project).write(state)

    assert_equal Workbench.serialize_desired_state(state), File.read(old_path)
    refute_equal old_inode, File.stat(old_path).ino
    assert_empty Dir.children(File.dirname(old_path)).grep(/skills-.*\.tmp/)
  end

  private

  class RecordingDesiredStore
    def initialize(project, events)
      @delegate = Workbench::DesiredStateStore.new(project_root: project)
      @events = events
    end

    def write(state)
      @delegate.write(state).tap { @events << "desired" }
    end
  end

  class RecordingLockStore
    def initialize(project, events)
      @delegate = Workbench::AppliedLock::Store.new(project_root: project)
      @events = events
    end

    def read
      @delegate.read
    end

    def write(state)
      @delegate.write(state).tap do
        @events << "lock:#{state.entries.map(&:name).sort.join(',')}"
      end
    end
  end

  class RecordingInstaller
    def initialize(project, events, desired_path, fail_name: nil)
      @delegate = Workbench::OrdinaryInstall.new(project_root: project)
      @events = events
      @desired_path = desired_path
      @fail_name = fail_name
    end

    def install(action)
      raise "desired state was not saved" unless File.exist?(@desired_path)

      @events << "install:#{action.name}"
      raise Workbench::OrdinaryInstallError, "injected #{action.name} failure" if action.name == @fail_name

      @delegate.install(action)
    end
  end

  class RecordingRemover
    def initialize(project, events)
      @delegate = Workbench::OrdinaryRemove.new(project_root: project)
      @events = events
    end

    def remove(entry)
      @events << "remove:#{entry.name}"
      @delegate.remove(entry)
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
    current = Workbench.build_project_snapshot(project_root: @project, catalog: @catalog)
    Workbench.preview_project(
      project_root: @project,
      catalog: @catalog,
      draft: draft(names),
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

  def desired_state(names)
    Workbench::DesiredState.new(
      skills: names.map do |name|
        item = @catalog.skills.find { |candidate| candidate.name == name }
        Workbench::DesiredStateItem.new(source: "source", name: name, catalog_item: item)
      end,
      bundles: [],
    )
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
    File.write(File.join(path, "SKILL.md"), content)
  end

  def write_destination(name, content)
    path = File.join(@project, ".agents", "skills", name)
    FileUtils.mkdir_p(path)
    File.write(File.join(path, "SKILL.md"), content)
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

  def filesystem_state
    Dir.glob(File.join(@project, "**", "*"), File::FNM_DOTMATCH).sort.each_with_object([]) do |path, result|
      next if [".", ".."].include?(File.basename(path))

      stat = File.lstat(path)
      result << [path.delete_prefix(@project), stat.ftype, stat.file? ? File.binread(path) : nil]
    end
  end
end
