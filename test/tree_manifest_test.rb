# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/tree_manifest"

class TreeManifestTest < Minitest::Test
  def setup
    @temporary_root = Dir.mktmpdir("tree-manifest-test-")
  end

  def teardown
    FileUtils.rm_rf(@temporary_root)
  end

  def test_exposes_versioned_sha256_manifest_with_deterministic_entries
    tree = tree_path("tree")
    FileUtils.mkdir_p(File.join(tree, "nested"))
    File.chmod(0o755, tree)
    File.chmod(0o755, File.join(tree, "nested"))
    File.binwrite(File.join(tree, "nested", "data.bin"), "\x00\xFF".b)
    File.write(File.join(tree, "run.sh"), "#!/bin/sh\n")
    File.chmod(0o755, File.join(tree, "run.sh"))
    File.symlink("nested/data.bin", File.join(tree, "data-link"))

    manifest = Workbench::TreeManifest.build(tree)

    assert_equal 1, manifest.manifest_version
    assert_equal "sha256", manifest.hash_algorithm
    assert_equal "sha256:3794cb414a56b5127e0d516f65b34413aff53a4bc14781bf8f38863439ccf7bf",
      manifest.digest
    assert_equal [
      [".", "directory", 0o111, nil, nil],
      ["data-link", "symlink", 0o111, "nested/data.bin", nil],
      ["nested", "directory", 0o111, nil, nil],
      ["nested/data.bin", "file", 0, nil, "sha256:06eb7d6a69ee19e5fbdf749018d3d2abfa04bcbd1365db312eb86dc7169389b8"],
      ["run.sh", "file", 0o111, nil, "sha256:a8076d3d28d21e02012b20eaf7dbf75409a6277134439025f282e368e3305abf"],
    ], manifest.entries.map { |entry|
      [entry.path, entry.type, entry.executable_bits, entry.link_target, entry.content_digest]
    }
  end

  def test_equal_trees_have_equal_manifests_regardless_of_creation_order
    first = tree_path("first")
    second = tree_path("second")
    create_equal_tree(first, %w[z.txt nested/a.txt])
    create_equal_tree(second, %w[nested/a.txt z.txt])

    assert_equal Workbench::TreeManifest.build(first), Workbench::TreeManifest.build(second)
  end

  def test_path_content_executable_bits_type_and_link_target_change_the_digest
    baseline = tree_path("baseline")
    FileUtils.mkdir_p(File.join(baseline, "directory"))
    File.write(File.join(baseline, "file"), "content")
    File.write(File.join(baseline, "target-a"), "target")
    File.write(File.join(baseline, "target-b"), "target")
    File.symlink("target-a", File.join(baseline, "link"))
    original_digest = digest(baseline)

    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      File.rename(File.join(tree, "file"), File.join(tree, "renamed"))
    end
    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      File.write(File.join(tree, "file"), "changed")
    end
    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      File.chmod(0o755, File.join(tree, "file"))
    end
    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      File.chmod(0o744, File.join(tree, "directory"))
    end
    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      FileUtils.rm_rf(File.join(tree, "file"))
      FileUtils.mkdir_p(File.join(tree, "file"))
    end
    assert_tree_change_changes_digest(baseline, original_digest) do |tree|
      FileUtils.rm_f(File.join(tree, "link"))
      File.symlink("target-b", File.join(tree, "link"))
    end
  end

  def test_non_executable_permission_bits_do_not_change_the_digest
    tree = tree_path("permissions")
    File.write(File.join(tree, "file"), "content")
    File.chmod(0o644, File.join(tree, "file"))
    original_digest = digest(tree)

    File.chmod(0o600, File.join(tree, "file"))

    assert_equal original_digest, digest(tree)
  end

  def test_rejects_absolute_and_escaping_symlinks_without_traversing_targets
    outside = tree_path("outside")
    marker = File.join(outside, "marker")
    File.write(marker, "unchanged")

    [outside, "../outside"].each_with_index do |target, index|
      tree = tree_path("unsafe-#{index}")
      File.symlink(target, File.join(tree, "link"))

      assert_raises(Workbench::TreeManifestError) do
        Workbench::TreeManifest.build(tree)
      end
      assert_equal "unchanged", File.read(marker)
    end
  end

  def test_rejects_unsupported_entries
    fifo_tree = tree_path("fifo")
    system("mkfifo", File.join(fifo_tree, "entry"), exception: true)
    assert_raises(Workbench::TreeManifestError) do
      Workbench::TreeManifest.build(fifo_tree)
    end
  end

  def test_rejects_missing_file_and_symlink_roots
    missing = File.join(@temporary_root, "missing")
    target = tree_path("target")
    file = File.join(target, "file")
    File.write(file, "content")
    link = File.join(@temporary_root, "link")
    File.symlink(target, link)

    assert_raises(Workbench::TreeManifestError) { Workbench::TreeManifest.build(missing) }
    assert_raises(Workbench::TreeManifestError) { Workbench::TreeManifest.build(link) }
    assert_raises(Workbench::TreeManifestError) do
      Workbench::TreeManifest.build(file)
    end
  end

  private

  def tree_path(name)
    path = File.join(@temporary_root, name)
    FileUtils.mkdir_p(path)
    path
  end

  def create_equal_tree(root, paths)
    paths.each do |relative_path|
      path = File.join(root, relative_path)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, relative_path)
    end
  end

  def digest(tree)
    Workbench::TreeManifest.build(tree).digest
  end

  def assert_tree_change_changes_digest(source, original_digest)
    copy = File.join(@temporary_root, "changed-#{Dir.children(@temporary_root).length}")
    FileUtils.cp_r(source, copy, preserve: true)
    yield copy

    refute_equal original_digest, digest(copy)
  end
end
