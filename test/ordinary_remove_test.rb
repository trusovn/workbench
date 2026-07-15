# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/ordinary_remove"

class OrdinaryRemoveTest < Minitest::Test
  DIGEST = "sha256:#{'a' * 64}"
  DESTINATION = ".agents/skills/example"

  def setup
    @root = Dir.mktmpdir("ordinary-remove-test-")
    @project = File.join(@root, "project")
    FileUtils.mkdir_p(@project)
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_removes_the_exact_owned_directory_even_when_edited
    FileUtils.mkdir_p(destination)
    File.write(File.join(destination, "edited.txt"), "local edits")
    adjacent = File.join(@project, ".agents", "skills", "unmanaged")
    FileUtils.mkdir_p(adjacent)
    File.write(File.join(adjacent, "keep.txt"), "unchanged")

    result = remove(valid_entry)

    refute File.exist?(destination)
    assert_equal "unchanged", File.read(File.join(adjacent, "keep.txt"))
    assert_equal "remove", result.action
    assert_equal DESTINATION, result.destination
    assert result.destination_was_present
    assert_equal valid_entry.to_h, result.lock_entry.to_h
    assert result.frozen?
  end

  def test_removes_an_owned_regular_file
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "not a directory")

    result = remove(valid_entry)

    refute File.exist?(destination)
    assert result.destination_was_present
  end

  def test_absent_owned_destination_is_verified_stale_lock_cleanup
    marker = File.join(@project, "keep.txt")
    File.write(marker, "unchanged")

    result = remove(valid_entry)

    refute result.destination_was_present
    assert_equal DESTINATION, result.destination
    assert_equal "unchanged", File.read(marker)
  end

  def test_rejects_final_symlinks_without_following_or_unlinking_them
    target = File.join(@root, "outside")
    FileUtils.mkdir_p(target)
    marker = File.join(target, "marker")
    File.write(marker, "unchanged")
    FileUtils.mkdir_p(File.dirname(destination))
    File.symlink(target, destination)

    assert_raises(Workbench::OrdinaryRemoveError) { remove(valid_entry) }

    assert File.symlink?(destination)
    assert_equal "unchanged", File.read(marker)

    File.unlink(destination)
    File.symlink(File.join(@root, "missing"), destination)
    assert_raises(Workbench::OrdinaryRemoveError) { remove(valid_entry) }
    assert File.symlink?(destination)
  end

  def test_rejects_symlinked_ancestors_without_changing_the_target
    outside = File.join(@root, "outside-skills")
    FileUtils.mkdir_p(outside)
    marker = File.join(outside, "marker")
    File.write(marker, "unchanged")
    FileUtils.mkdir_p(File.join(@project, ".agents"))
    File.symlink(outside, File.join(@project, ".agents", "skills"))

    assert_raises(Workbench::OrdinaryRemoveError) { remove(valid_entry) }

    assert_equal "unchanged", File.read(marker)
    assert_equal ["marker"], Dir.children(outside)
  end

  def test_rejects_invalid_or_nonordinary_ownership_before_deleting_anything
    FileUtils.mkdir_p(destination)
    marker = File.join(destination, "marker")
    File.write(marker, "unchanged")

    invalid_entries = [
      forged_entry(kind: "bundle", owned_paths: [DESTINATION], installed_digest: nil),
      forged_entry(owned_paths: ["../outside"]),
      forged_entry(name: "nested/example", owned_paths: [".agents/skills/nested/example"]),
      Object.new,
    ]

    invalid_entries.each do |entry|
      assert_raises(Workbench::OrdinaryRemoveError) { remove(entry) }
      assert_equal "unchanged", File.read(marker)
    end
  end

  private

  def remove(entry)
    Workbench::OrdinaryRemove.new(project_root: @project).remove(entry)
  end

  def valid_entry
    @valid_entry ||= Workbench::AppliedLock.parse(<<~YAML).entries.fetch(0)
      version: 1
      hash_algorithm: sha256
      manifest_version: 1
      entries:
        - kind: skill
          source: source
          name: example
          source_path: skills/example
          owned_paths:
            - #{DESTINATION}
          source_digest: #{DIGEST}
          installed_digest: #{DIGEST}
    YAML
  end

  def forged_entry(kind: "skill", name: "example", owned_paths: [DESTINATION], installed_digest: DIGEST)
    Workbench::AppliedLock::Entry.new(
      kind: kind,
      source: "source",
      name: name,
      source_path: "skills/example",
      owned_paths: owned_paths,
      source_digest: DIGEST,
      installed_digest: installed_digest,
    )
  end

  def destination
    File.join(@project, DESTINATION)
  end
end
