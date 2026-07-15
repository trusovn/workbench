# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/catalog"

class CatalogTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("catalog-test-")
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_assembles_ordinary_skills_and_declared_bundles_deterministically
    add_source("z-source")
    add_source("a-source")
    add_bundle_source("sdd")
    write_skill("z-source", "one", name: "one", description: "One")
    write_skill("a-source", "two", name: "two", description: "Two")

    result = catalog

    assert_equal [["a-source", "two"], ["z-source", "one"]],
      result.skills.map { |skill| [skill.source, skill.name] }
    assert result.skills.all?(&:enabled)
    assert_equal [["sdd", "sdd", "sdd-installer", true]],
      result.bundles.map { |bundle| [bundle.source, bundle.name, bundle.materializer, bundle.enabled] }
    assert_empty result.diagnostics
    assert_match(/\Asha256:[0-9a-f]{64}\z/, result.revision)
    assert_equal result.revision, catalog.revision
  end

  def test_disables_every_skill_with_a_colliding_flat_destination_name
    add_source("first")
    add_source("second")
    add_source("unrelated")
    write_skill("first", "shared-one", name: "shared", description: "First")
    write_skill("second", "shared-two", name: "shared", description: "Second")
    write_skill("unrelated", "safe", name: "safe", description: "Safe")

    result = catalog

    colliding, safe = result.skills.partition { |skill| skill.name == "shared" }
    refute colliding.any?(&:enabled)
    assert safe.fetch(0).enabled
    assert_equal 2, result.diagnostics.count { |diagnostic| diagnostic.code == "destination_name_collision" }
    assert_equal %w[first second], result.diagnostics
      .select { |diagnostic| diagnostic.code == "destination_name_collision" }
      .map(&:source)
  end

  def test_preserves_valid_items_when_another_item_is_broken
    add_source("mixed")
    write_skill("mixed", "valid", name: "valid", description: "Valid")
    write_raw_skill("mixed", "broken", "---\nname: broken\n---\n")

    result = catalog

    assert_equal ["valid"], result.skills.map(&:name)
    assert result.skills.fetch(0).enabled
    diagnostic = result.diagnostics.find { |item| item.code == "missing_description" }
    refute_nil diagnostic
    assert_equal "mixed", diagnostic.source
    assert_equal "broken", diagnostic.item
  end

  def test_collision_detection_includes_bundle_destinations
    add_bundle_source("sdd")
    add_source("ordinary")
    write_skill("ordinary", "sdd", name: "sdd", description: "Conflicts with bundle")

    result = catalog

    refute result.skills.fetch(0).enabled
    refute result.bundles.fetch(0).enabled
    assert_equal 2, result.diagnostics.count { |diagnostic| diagnostic.code == "destination_name_collision" }
  end

  def test_preserves_other_sources_when_one_source_cannot_be_scanned
    add_source("broken")
    FileUtils.rm_rf(File.join(@root, "broken", "skills"))
    File.write(File.join(@root, "broken", "skills"), "not a directory")
    add_source("healthy")
    write_skill("healthy", "valid", name: "valid", description: "Valid")

    result = catalog

    assert_equal [["healthy", "valid"]], result.skills.map { |skill| [skill.source, skill.name] }
    assert_includes result.diagnostics.map(&:code), "unsafe_skills_directory"
  end

  def test_preserves_other_sources_when_one_registered_root_is_missing
    add_source("missing")
    FileUtils.rm_rf(File.join(@root, "missing"))
    add_source("healthy")
    write_skill("healthy", "valid", name: "valid", description: "Valid")

    result = catalog

    assert_equal [["healthy", "valid"]], result.skills.map { |skill| [skill.source, skill.name] }
    diagnostic = result.diagnostics.find { |item| item.code == "invalid_source" }
    refute_nil diagnostic
    assert_equal "missing", diagnostic.source
  end

  def test_revision_covers_selection_relevant_metadata_and_diagnostics
    add_source("source")
    write_skill("source", "skill", name: "skill", description: "Before")
    first = catalog

    write_skill("source", "skill", name: "skill", description: "After")
    changed_metadata = catalog
    refute_equal first.revision, changed_metadata.revision

    write_raw_skill("source", "broken", "no frontmatter")
    changed_diagnostics = catalog
    refute_equal changed_metadata.revision, changed_diagnostics.revision
  end

  def test_each_scan_is_fresh
    add_source("source")
    write_skill("source", "first", name: "first", description: "First")
    first = catalog

    write_skill("source", "second", name: "second", description: "Second")
    second = catalog

    assert_equal ["first"], first.skills.map(&:name)
    assert_equal %w[first second], second.skills.map(&:name)
    refute_equal first.revision, second.revision
  end

  def test_reports_an_invalid_registry_without_raising
    File.write(File.join(@root, "sources.yaml"), "sources: []\n")

    result = catalog

    assert_empty result.skills
    assert_empty result.bundles
    assert_equal ["invalid_source_registry"], result.diagnostics.map(&:code)
    assert_match(/\Asha256:[0-9a-f]{64}\z/, result.revision)
  end

  private

  def catalog
    Workbench.build_catalog(root: @root, registry_path: File.join(@root, "sources.yaml"))
  end

  def add_source(name)
    FileUtils.mkdir_p(File.join(@root, name, "skills"))
    append_registry(name, "  #{name}:\n    path: #{name}\n    kind: skill-collection\n")
  end

  def add_bundle_source(name)
    FileUtils.mkdir_p(File.join(@root, name))
    append_registry(name, "  #{name}:\n    path: #{name}\n    kind: skill-collection\n    materializer: sdd-installer\n")
  end

  def append_registry(name, entry)
    path = File.join(@root, "sources.yaml")
    File.write(path, "sources:\n") unless File.exist?(path)
    File.open(path, "a") { |file| file.write(entry) }
  end

  def write_skill(source, directory, name:, description:)
    write_raw_skill(
      source,
      directory,
      "---\nname: #{name}\ndescription: #{description}\n---\n# Instructions\n",
    )
  end

  def write_raw_skill(source, directory, content)
    package = File.join(@root, source, "skills", directory)
    FileUtils.mkdir_p(package)
    File.write(File.join(package, "SKILL.md"), content)
  end
end
