# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/skill_package"

class SkillPackageTest < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir("skill-package-test-")
    @source_root = File.join(@tmpdir, "source")
    FileUtils.mkdir_p(File.join(@source_root, "skills"))
  end

  def teardown
    FileUtils.rm_rf(@tmpdir)
  end

  def test_discovers_valid_direct_packages_deterministically
    write_skill("z-last", name: "z-last", description: "Last skill")
    write_skill("a-first", name: "a-first", description: "First skill")
    write_skill("group/nested", name: "nested", description: "Nested skill")

    result = scan

    assert_equal %w[a-first z-last], result.packages.map(&:name)
    assert_empty result.diagnostics
  end

  def test_returns_explicit_package_record
    package_dir = write_skill("source-directory", name: "install-name", description: "Useful skill")

    result = scan
    package = result.packages.fetch(0)

    assert_equal "example-source", package.source
    assert_equal "source-directory", package.source_directory
    assert_equal "install-name", package.name
    assert_equal "Useful skill", package.description
    assert_equal File.realpath(package_dir), package.path
    assert_equal ["name_mismatch"], package.diagnostics.map(&:code)
    assert_equal ["name_mismatch"], result.diagnostics.map(&:code)
  end

  def test_rejects_missing_frontmatter
    write_raw_skill("missing-frontmatter", "# Instructions\n")

    assert_rejected("missing_frontmatter")
  end

  def test_rejects_malformed_frontmatter
    write_raw_skill("malformed", "---\nname: [\ndescription: broken\n---\n")

    assert_rejected("invalid_frontmatter")
  end

  def test_rejects_frontmatter_aliases
    write_raw_skill("aliases", "---\nname: aliases\ndescription: &description useful\ncopy: *description\n---\n")

    assert_rejected("invalid_frontmatter")
  end

  def test_rejects_non_mapping_frontmatter
    write_raw_skill("sequence", "---\n- name\n- description\n---\n")

    assert_rejected("invalid_frontmatter")
  end

  def test_rejects_missing_or_blank_required_fields
    write_raw_skill("missing-name", "---\ndescription: useful\n---\n")
    write_raw_skill("blank-description", "---\nname: blank-description\ndescription: '  '\n---\n")

    result = scan

    assert_empty result.packages
    assert_equal %w[missing_description missing_name], result.diagnostics.map(&:code).sort
  end

  def test_rejects_names_outside_agent_skills_constraints
    invalid_names = [
      "Uppercase",
      "-leading",
      "trailing-",
      "two--hyphens",
      "contains_underscore",
      "a" * 65,
    ]
    invalid_names.each_with_index do |name, index|
      write_skill("invalid-#{index}", name: name, description: "Invalid name")
    end

    result = scan

    assert_empty result.packages
    assert_equal invalid_names.length, result.diagnostics.count { |diagnostic| diagnostic.code == "invalid_name" }
  end

  def test_accepts_name_boundary_values
    write_skill("a", name: "a", description: "Shortest name")
    longest = "a" * 64
    write_skill(longest, name: longest, description: "Longest name")

    result = scan

    assert_equal ["a", longest], result.packages.map(&:name)
    assert_empty result.diagnostics
  end

  def test_allows_relative_symlink_whose_target_stays_in_package
    package_dir = write_skill("local-link", name: "local-link", description: "Uses a local reference")
    FileUtils.mkdir_p(File.join(package_dir, "references"))
    File.write(File.join(package_dir, "references", "guide.md"), "guide")
    File.symlink("references/guide.md", File.join(package_dir, "guide.md"))

    result = scan

    assert_equal ["local-link"], result.packages.map(&:name)
    assert_empty result.diagnostics
  end

  def test_rejects_symlink_that_escapes_package
    package_dir = write_skill("escape", name: "escape", description: "Unsafe link")
    File.write(File.join(@tmpdir, "outside.txt"), "outside")
    File.symlink("../../../outside.txt", File.join(package_dir, "outside.txt"))

    assert_rejected("unsafe_package_entry")
  end

  def test_rejects_escaping_skill_file_before_parsing_it
    package_dir = File.join(@source_root, "skills", "escaping-skill")
    FileUtils.mkdir_p(package_dir)
    outside_skill = File.join(@tmpdir, "SKILL.md")
    File.write(outside_skill, "---\nname: escaping-skill\ndescription: Must not be read\n---\n")
    File.symlink("../../../SKILL.md", File.join(package_dir, "SKILL.md"))

    result = scan

    assert_empty result.packages
    assert_equal ["unsafe_package_entry"], result.diagnostics.map(&:code)
  end

  def test_rejects_absolute_symlink
    package_dir = write_skill("absolute", name: "absolute", description: "Unsafe link")
    File.symlink(File.join(package_dir, "SKILL.md"), File.join(package_dir, "absolute-link"))

    assert_rejected("unsafe_package_entry")
  end

  def test_rejects_broken_symlink
    package_dir = write_skill("broken", name: "broken", description: "Broken link")
    File.symlink("missing.txt", File.join(package_dir, "broken-link"))

    assert_rejected("unsafe_package_entry")
  end

  def test_rejects_symlinked_package_directory
    target = write_skill("target", name: "target", description: "Real package")
    File.symlink(target, File.join(@source_root, "skills", "alias"))

    result = scan

    assert_equal ["target"], result.packages.map(&:name)
    assert_includes result.diagnostics.map(&:code), "unsafe_package_directory"
  end

  def test_rejects_unsupported_package_entry
    skip "mkfifo is unavailable" unless system("command", "-v", "mkfifo", out: File::NULL)

    package_dir = write_skill("special", name: "special", description: "Special entry")
    system("mkfifo", File.join(package_dir, "pipe")) or raise "mkfifo failed"

    assert_rejected("unsupported_package_entry")
  end

  private

  def scan
    Workbench.discover_skill_packages(source_name: "example-source", source_root: @source_root)
  end

  def write_skill(directory, name:, description:)
    write_raw_skill(directory, "---\nname: #{name}\ndescription: #{description}\n---\n# Instructions\n")
  end

  def write_raw_skill(directory, content)
    package_dir = File.join(@source_root, "skills", directory)
    FileUtils.mkdir_p(package_dir)
    File.write(File.join(package_dir, "SKILL.md"), content)
    package_dir
  end

  def assert_rejected(code)
    result = scan
    assert_empty result.packages
    assert_includes result.diagnostics.map(&:code), code
  end
end
