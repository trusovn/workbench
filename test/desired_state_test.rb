# frozen_string_literal: true

require "minitest/autorun"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/desired_state"

class DesiredStateTest < Minitest::Test
  def setup
    @catalog = Workbench::CatalogResult.new(
      skills: [
        skill("personal", "idea-brief"),
        skill("personal", "testing-discipline"),
        skill("reviewer", "openrouter-review"),
      ],
      bundles: [bundle("sdd", "sdd")],
      groups: [],
      diagnostics: [],
      revision: "sha256:test",
    )
  end

  def test_valid_state_round_trips_to_canonical_yaml
    state = parse(<<~YAML)
      bundles:
        - name: sdd
          source: sdd
      skills:
        - name: testing-discipline
          source: personal
        - source: reviewer
          name: openrouter-review
        - source: personal
          name: idea-brief
      version: 1
    YAML

    expected = <<~YAML
      ---
      version: 1
      skills:
      - source: personal
        name: idea-brief
      - source: personal
        name: testing-discipline
      - source: reviewer
        name: openrouter-review
      bundles:
      - source: sdd
        name: sdd
    YAML

    assert_equal expected, Workbench.serialize_desired_state(state)
    reparsed = parse(expected)
    assert_equal state.skills.map(&:to_h), reparsed.skills.map(&:to_h)
    assert_equal state.bundles.map(&:to_h), reparsed.bundles.map(&:to_h)
    refute_respond_to state, :profiles
  end

  def test_empty_selections_are_valid
    state = parse("version: 1\nskills: []\nbundles: []\n")

    assert_empty state.skills
    assert_empty state.bundles
  end

  def test_preserves_disappeared_skill_from_known_ordinary_source_as_missing
    state = parse(<<~YAML)
      version: 1
      skills:
        - source: personal
          name: removed-skill
      bundles: []
    YAML

    item = state.skills.fetch(0)
    assert item.missing
    assert_nil item.catalog_item
    assert_equal({ source: "personal", name: "removed-skill", missing: true }, item.to_h)
    assert_includes Workbench.serialize_desired_state(state), "name: removed-skill"
  end

  def test_rejects_unknown_source
    error = assert_invalid(<<~YAML)
      version: 1
      skills:
        - source: unknown
          name: item
      bundles: []
    YAML

    assert_match("skills[0]: unknown source 'unknown'", error.message)
  end

  def test_rejects_ordinary_item_in_bundles_and_bundle_item_in_skills
    error = assert_invalid(<<~YAML)
      version: 1
      skills: []
      bundles:
        - source: personal
          name: idea-brief
    YAML
    assert_match("bundles[0]: 'personal/idea-brief' is an ordinary skill", error.message)

    error = assert_invalid(<<~YAML)
      version: 1
      skills:
        - source: sdd
          name: sdd
      bundles: []
    YAML
    assert_match("skills[0]: 'sdd/sdd' is a bundle", error.message)
  end

  def test_rejects_undeclared_bundle
    error = assert_invalid(<<~YAML)
      version: 1
      skills: []
      bundles:
        - source: sdd
          name: other
    YAML

    assert_match("bundles[0]: unknown bundle 'sdd/other'", error.message)
  end

  def test_rejects_duplicate_pairs
    error = assert_invalid(<<~YAML)
      version: 1
      skills:
        - source: personal
          name: idea-brief
        - source: personal
          name: idea-brief
      bundles: []
    YAML

    assert_match("skills[1]: duplicate item 'personal/idea-brief'", error.message)
  end

  def test_rejects_cross_source_destination_collision
    @catalog.skills << skill("other", "idea-brief")

    error = assert_invalid(<<~YAML)
      version: 1
      skills:
        - source: personal
          name: idea-brief
        - source: other
          name: idea-brief
      bundles: []
    YAML

    assert_match("destination name 'idea-brief' is selected from other and personal", error.message)
  end

  def test_rejects_schema_errors_precisely
    cases = {
      "top level must be a mapping" => ["[]\n", "expected a mapping"],
      "version is required" => ["skills: []\nbundles: []\n", "missing key: version"],
      "version must be one" => ["version: 2\nskills: []\nbundles: []\n", "unsupported version 2"],
      "selection keys are required" => ["version: 1\nskills: []\n", "missing key: bundles"],
      "unknown top-level key" => ["version: 1\nskills: []\nbundles: []\nprofile: dev\n", "unknown keys: profile"],
      "list must be a sequence" => ["version: 1\nskills: {}\nbundles: []\n", "skills: expected a sequence"],
      "item must be a mapping" => ["version: 1\nskills: [idea-brief]\nbundles: []\n", "skills[0]: expected a mapping"],
      "item keys are exact" => ["version: 1\nskills: [{source: personal, name: idea-brief, profile: dev}]\nbundles: []\n", "skills[0]: unknown keys: profile"],
      "source is non-empty" => ["version: 1\nskills: [{source: '', name: idea-brief}]\nbundles: []\n", "skills[0]: source must be a non-empty string"],
      "name is non-empty" => ["version: 1\nskills: [{source: personal, name: 7}]\nbundles: []\n", "skills[0]: name must be a non-empty string"],
    }

    cases.each do |label, (yaml, message)|
      error = assert_invalid(yaml, label)
      assert_includes error.message, message, label
    end
  end

  def test_rejects_aliases_as_unsafe_yaml
    error = assert_invalid(<<~YAML)
      version: 1
      skills: &items []
      bundles: *items
    YAML

    assert_match(/alias|Alias/i, error.message)
  end

  private

  def parse(yaml)
    Workbench.parse_desired_state(yaml, catalog: @catalog, path: ".agent/skills.yaml")
  end

  def assert_invalid(yaml, message = nil)
    assert_raises(Workbench::DesiredStateError, message) { parse(yaml) }
  end

  def skill(source, name)
    Workbench::CatalogSkill.new(source: source, name: name, enabled: true, diagnostics: [])
  end

  def bundle(source, name)
    Workbench::CatalogBundle.new(
      source: source,
      name: name,
      materializer: "sdd-installer",
      enabled: true,
      diagnostics: [],
    )
  end
end
