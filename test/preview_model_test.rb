# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/preview_model"

class PreviewModelTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("preview-model-test-")
    @project = File.join(@root, "project")
    @source_root = File.join(@root, "source", "skills")
    FileUtils.mkdir_p([File.join(@project, ".agent"), @source_root])
    @catalog = catalog(%w[alpha example omega])
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_returns_canonical_yaml_ordered_actions_and_draft_scoped_revisions
    write_package("alpha", "canonical alpha\n")
    write_package("example", "canonical example\n")
    write_package("omega", "canonical omega\n")
    @catalog = catalog(%w[alpha example omega])
    write_desired([%w[source example]])
    write_destination("example", "canonical example\n")
    write_destination("omega", "local omega\n")
    write_destination("removed", "managed removed\n")
    write_lock("removed")
    expected = current_snapshot
    before = filesystem_state

    result = preview(
      draft: draft(%w[omega alpha example]),
      expected_catalog_revision: @catalog.revision,
      expected_project_revision: expected.revision,
    )

    assert_equal Workbench.serialize_desired_state(expected.desired_state), result.yaml_diff.before_yaml
    assert_equal <<~YAML, result.yaml_diff.after_yaml
      ---
      version: 1
      skills:
      - source: source
        name: alpha
      - source: source
        name: example
      - source: source
        name: omega
      bundles: []
    YAML
    assert_equal %w[add unchanged update remove], result.actions.map(&:action)
    assert_equal %w[alpha example omega removed], result.actions.map(&:name)
    assert_empty result.warnings
    assert_empty result.missing_items
    assert_equal @catalog.revision, result.catalog_revision
    assert_equal Workbench.build_project_snapshot(
      project_root: @project,
      catalog: @catalog,
      additional_desired_state: result.desired_state,
    ).revision, result.project_revision
    assert_equal before, filesystem_state
  end

  def test_identical_inputs_are_deterministic_and_domain_values_are_frozen
    write_package("example", "canonical\n")
    @catalog = catalog(%w[example])
    expected = current_snapshot
    arguments = {
      draft: draft(%w[example]),
      expected_catalog_revision: @catalog.revision,
      expected_project_revision: expected.revision,
    }

    first = preview(**arguments)
    second = preview(**arguments)

    assert_equal preview_payload(first), preview_payload(second)
    assert first.frozen?
    assert first.yaml_diff.frozen?
    assert first.actions.frozen?
    assert first.warnings.frozen?
    assert first.missing_items.frozen?
    assert first.desired_state.frozen?
  end

  def test_missing_selected_skill_is_reported_without_an_action
    write_package("example", "canonical\n")
    @catalog = catalog(%w[example])
    expected = current_snapshot

    result = preview(
      draft: draft(%w[missing]),
      expected_catalog_revision: @catalog.revision,
      expected_project_revision: expected.revision,
    )

    assert_empty result.actions
    missing = result.missing_items.fetch(0)
    assert_equal({ kind: "skill", source: "source", name: "missing" }, missing.to_h)
    warning = result.warnings.fetch(0)
    assert_equal "missing_skill", warning.code
    assert_equal "source", warning.source
    assert_equal "missing", warning.name
    assert_match("cannot be installed", warning.message)
  end

  def test_stale_revisions_are_rejected_before_draft_validation_or_planning
    before = filesystem_state

    catalog_error = assert_raises(Workbench::PreviewStaleError) do
      preview(
        draft: { "invalid" => true },
        expected_catalog_revision: "sha256:stale",
        expected_project_revision: "sha256:stale",
      )
    end
    assert_equal "catalog", catalog_error.input

    snapshot = current_snapshot
    project_error = assert_raises(Workbench::PreviewStaleError) do
      preview(
        draft: { "invalid" => true },
        expected_catalog_revision: @catalog.revision,
        expected_project_revision: "sha256:stale",
      )
    end
    assert_equal "project", project_error.input
    assert_equal snapshot.revision, project_error.actual_revision
    assert_equal before, filesystem_state
  end

  def test_invalid_draft_and_invalid_draft_source_produce_no_actions_or_writes
    expected = current_snapshot
    before = filesystem_state

    assert_raises(Workbench::DesiredStateError) do
      preview(
        draft: { "version" => 1, "skills" => [], "bundles" => [], "profile" => "dev" },
        expected_catalog_revision: @catalog.revision,
        expected_project_revision: expected.revision,
      )
    end

    write_package("example", "canonical\n")
    @catalog = catalog(%w[example])
    expected = current_snapshot
    FileUtils.rm_rf(File.join(@source_root, "example"))
    error = assert_raises(Workbench::PreviewInputError) do
      preview(
        draft: draft(%w[example]),
        expected_catalog_revision: @catalog.revision,
        expected_project_revision: expected.revision,
      )
    end
    assert_match("invalid_source_state", error.message)
    assert_equal before, filesystem_state
  end

  private

  def preview(**arguments)
    Workbench.preview_project(project_root: @project, catalog: @catalog, **arguments)
  end

  def current_snapshot
    Workbench.build_project_snapshot(project_root: @project, catalog: @catalog)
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
    File.write(File.join(path, "SKILL.md"), content)
  end

  def write_destination(name, content)
    path = File.join(@project, ".agents", "skills", name)
    FileUtils.mkdir_p(path)
    File.write(File.join(path, "SKILL.md"), content)
  end

  def write_desired(items)
    state = Workbench::DesiredState.new(
      skills: items.map do |source, name|
        package = @catalog.skills.find { |item| item.source == source && item.name == name }
        Workbench::DesiredStateItem.new(source: source, name: name, catalog_item: package)
      end,
      bundles: [],
    )
    File.write(File.join(@project, ".agent", "skills.yaml"), Workbench.serialize_desired_state(state))
  end

  def write_lock(name)
    entry = Workbench::AppliedLock::Entry.new(
      kind: "skill",
      source: "source",
      name: name,
      source_path: "skills/#{name}",
      owned_paths: [".agents/skills/#{name}"],
      source_digest: "sha256:#{'a' * 64}",
      installed_digest: "sha256:#{'a' * 64}",
    )
    state = Workbench::AppliedLock::State.new(
      version: 1,
      hash_algorithm: "sha256",
      manifest_version: 1,
      entries: [entry],
    )
    File.write(File.join(@project, ".agent", "skills-lock.yaml"), Workbench::AppliedLock.serialize(state))
  end

  def preview_payload(result)
    {
      yaml_diff: result.yaml_diff.to_h,
      actions: result.actions.map(&:to_h),
      warnings: result.warnings.map(&:to_h),
      missing_items: result.missing_items.map(&:to_h),
      catalog_revision: result.catalog_revision,
      project_revision: result.project_revision,
      desired_yaml: Workbench.serialize_desired_state(result.desired_state),
    }
  end

  def filesystem_state
    Dir.glob(File.join(@project, "**", "*"), File::FNM_DOTMATCH).sort.each_with_object([]) do |path, result|
      next if [".", ".."].include?(File.basename(path))

      stat = File.lstat(path)
      result << [
        path.delete_prefix(@project + File::SEPARATOR),
        stat.ftype,
        stat.mode,
        stat.file? ? File.binread(path) : nil,
      ]
    end
  end
end
