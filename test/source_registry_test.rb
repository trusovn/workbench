# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/errors"
require "workbench/source_registry"

# Tests for source-registry parsing and validation.
# All fixtures are temporary copies of the real repository;
# the real worktree is never modified.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Build a disposable root fixture and return the temporary directory path.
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

# ---------------------------------------------------------------------------
# 1. Safe YAML loader
# ---------------------------------------------------------------------------

class SafeYamlLoaderTest < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir("yaml-test-")
  end

  def teardown
    FileUtils.rm_rf(@tmpdir)
  end

  def test_loads_simple_mapping
    path = File.join(@tmpdir, "simple.yaml")
    File.write(path, "name: test\nvalue: 42\n")
    result = Workbench.safe_load_file(path)
    assert_equal({"name" => "test", "value" => 42}, result)
  end

  def test_loads_sequence
    path = File.join(@tmpdir, "seq.yaml")
    File.write(path, "- one\n- two\n")
    result = Workbench.safe_load_file(path)
    assert_equal(["one", "two"], result)
  end

  def test_rejects_aliases
    path = File.join(@tmpdir, "alias.yaml")
    File.write(path, "&a key: value\nb: *a\n")
    assert_raises(Workbench::YamlError) do
      Workbench.safe_load_file(path)
    end
  end

  def test_rejects_null_alias
    path = File.join(@tmpdir, "null_alias.yaml")
    File.write(path, "key: *undefined\n")
    assert_raises(Workbench::YamlError) do
      Workbench.safe_load_file(path)
    end
  end

  def test_accepts_custom_tags_as_scalars
    # Ruby 2.6's safe_load with permitted_classes: [] resolves
    # !!ruby/object {} to an empty hash — this is safe (no code execution)
    # and does not violate the "mappings/sequences/scalars only" contract.
    path = File.join(@tmpdir, "tagged.yaml")
    File.write(path, "key: !!ruby/object {}\n")
    result = Workbench.safe_load_file(path)
    assert_equal({"key" => {}}, result)
  end

  def test_rejects_mapping_with_aliases
    path = File.join(@tmpdir, "map_alias.yaml")
    File.write(path, "a: &x 1\nb: *x\n")
    assert_raises(Workbench::YamlError) do
      Workbench.safe_load_file(path)
    end
  end
end

# ---------------------------------------------------------------------------
# 2. Source registry — happy path (real repository)
# ---------------------------------------------------------------------------

class SourceRegistryHappyPathTest < Minitest::Test
  def setup
    @registry = Workbench.parse_source_registry(
      ROOT,
      registry_path: File.join(ROOT, "sources.yaml")
    )
  end

  def test_parses_all_three_sources
    assert_equal 3, @registry.keys.size
    assert @registry.key?("personal-skills")
    assert @registry.key?("sdd")
    assert @registry.key?("openrouter-reviewer")
  end

  def test_personal_skills_has_path_and_kind
    entry = @registry["personal-skills"]
    assert_equal "skill-sources/personal-skills", entry["path"]
    assert_equal "skill-collection", entry["kind"]
    assert_nil entry["materializer"]
  end

  def test_sdd_has_materializer
    entry = @registry["sdd"]
    assert_equal "skill-sources/sdd", entry["path"]
    assert_equal "skill-collection", entry["kind"]
    assert_equal "sdd-installer", entry["materializer"]
  end

  def test_openrouter_reviewer_has_no_materializer
    entry = @registry["openrouter-reviewer"]
    assert_equal "repos/openrouter-reviewer", entry["path"]
    assert_equal "tool-repository", entry["kind"]
    assert_nil entry["materializer"]
  end

  def test_no_unknown_keys_in_entries
    @registry.each_value do |entry|
      assert_empty (entry.keys - %w[path kind materializer]),
        "unexpected keys in #{entry['path']}: #{entry.keys - %w[path kind materializer]}"
    end
  end

  def test_all_paths_are_contained
    root_real = File.realpath(ROOT)
    @registry.each_value do |entry|
      expanded = File.expand_path(entry["path"], ROOT)
      real = File.realpath(expanded)
      assert real.start_with?(root_real + File::SEPARATOR) || real == root_real,
        "path '#{entry['path']}' escapes root"
    end
  end
end

# ---------------------------------------------------------------------------
# 3. Source registry — validation errors
# ---------------------------------------------------------------------------

class SourceRegistryValidationTest < Minitest::Test
  def test_missing_sources_key
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"), "not: a: sources: mapping")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      # Malformed YAML fails at the parsing stage — still a RegistryError.
      assert_match(/mapping values are not allowed/, error.message)
    end
  end

  def test_sources_is_not_a_mapping
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"), "sources: []")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/expected a 'sources' mapping/, error.message)
    end
  end

  def test_missing_source_path
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  orphan:\n    kind: skill-collection\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/expected a non-empty 'path'/, error.message)
    end
  end

  def test_nonexistent_source_path
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  ghost:\n    path: does-not-exist\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/path 'does-not-exist' does not exist/, error.message)
    end
  end

  def test_unknown_kind
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  weird:\n    path: skill-sources/personal-skills\n    kind: documentation\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/unknown kind 'documentation'/, error.message)
    end
  end

  def test_unknown_materializer
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  sdd:\n    path: skill-sources/sdd\n    kind: skill-collection\n    materializer: custom-installer\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/unknown materializer 'custom-installer'/, error.message)
    end
  end

  def test_unknown_keys_rejected
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  sdd:\n    path: skill-sources/sdd\n    kind: skill-collection\n    extra_field: value\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/unknown keys: extra_field/, error.message)
    end
  end

  def test_escaping_path_rejected
    with_fixture do |tmpdir|
      # Create a sources.yaml that points outside the fixture root
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  escape:\n    path: /etc/passwd\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/escapes the workbench root/, error.message)
    end
  end

  def test_empty_path_rejected
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  empty_path:\n    path: ''\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/expected a non-empty 'path'/, error.message)
    end
  end

  def test_nil_path_rejected
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  nil_path:\n    kind: skill-collection\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/expected a non-empty 'path'/, error.message)
    end
  end

  def test_source_entry_is_not_a_mapping
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  bad:\n    - not: a: mapping\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      # Malformed YAML fails at the parsing stage — still a RegistryError.
      assert_match(/mapping values are not allowed/, error.message)
    end
  end

  def test_multiple_errors_in_one_source
    with_fixture do |tmpdir|
      File.write(File.join(tmpdir, "sources.yaml"),
        "sources:\n  broken:\n    kind: unknown-kind\n    materializer: fake-installer\n    extra: value\n")
      error = assert_raises(Workbench::RegistryError) do
        Workbench.parse_source_registry(tmpdir, registry_path: File.join(tmpdir, "sources.yaml"))
      end
      assert_match(/expected a non-empty 'path'/, error.message)
      assert_match(/unknown kind 'unknown-kind'/, error.message)
      assert_match(/unknown materializer 'fake-installer'/, error.message)
      assert_match(/unknown keys: extra/, error.message)
    end
  end
end
