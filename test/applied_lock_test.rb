# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/applied_lock"

class AppliedLockTest < Minitest::Test
  DIGEST_A = "sha256:#{'a' * 64}"
  DIGEST_B = "sha256:#{'b' * 64}"

  def test_valid_lock_round_trips_canonically
    state = parse(<<~YAML)
      entries:
        - owned_paths:
            - .codex/agents/sdd-reviewer.md
            - .agents/skills/sdd
          source_digest: #{DIGEST_B}
          source_path: install.sh
          name: sdd
          source: sdd
          kind: bundle
        - installed_digest: #{DIGEST_A}
          source_digest: #{DIGEST_A}
          owned_paths: [.agents/skills/idea-brief]
          source_path: skills/idea-brief
          name: idea-brief
          kind: skill
          source: personal-skills
      manifest_version: 1
      hash_algorithm: sha256
      version: 1
    YAML

    expected = <<~YAML
      ---
      version: 1
      hash_algorithm: sha256
      manifest_version: 1
      entries:
      - kind: bundle
        source: sdd
        name: sdd
        source_path: install.sh
        owned_paths:
        - ".agents/skills/sdd"
        - ".codex/agents/sdd-reviewer.md"
        source_digest: #{DIGEST_B}
      - kind: skill
        source: personal-skills
        name: idea-brief
        source_path: skills/idea-brief
        owned_paths:
        - ".agents/skills/idea-brief"
        source_digest: #{DIGEST_A}
        installed_digest: #{DIGEST_A}
    YAML

    assert_equal expected, Workbench::AppliedLock.serialize(state)
    reparsed = parse(expected)
    assert_equal state.entries.map(&:to_h), reparsed.entries.map(&:to_h)
  end

  def test_empty_lock_is_valid
    state = parse("version: 1\nhash_algorithm: sha256\nmanifest_version: 1\nentries: []\n")

    assert_empty state.entries
  end

  def test_rejects_schema_and_entry_shape_errors
    cases = {
      "mapping" => ["[]\n", "expected a mapping"],
      "version" => [base_yaml.sub("version: 1", "version: 2"), "unsupported version 2"],
      "algorithm" => [base_yaml.sub("hash_algorithm: sha256", "hash_algorithm: md5"), "unsupported hash algorithm"],
      "manifest" => [base_yaml.sub("manifest_version: 1", "manifest_version: 2"), "unsupported manifest version"],
      "unknown top-level key" => [base_yaml.sub("entries: []", "entries: []\ngit_commit: abc"), "unknown keys: git_commit"],
      "entries sequence" => [base_yaml.sub("entries: []", "entries: {}"), "entries: expected a sequence"],
      "unknown kind" => [lock_with_entry(skill_entry.sub("kind: skill", "kind: profile")), "unknown kind \"profile\""],
      "skill installed digest required" => [lock_with_entry(skill_entry.sub(/  installed_digest:.*\n/, "")), "missing key: installed_digest"],
      "bundle installed digest forbidden" => [lock_with_entry(bundle_entry + "    installed_digest: #{DIGEST_A}\n"), "unknown keys: installed_digest"],
      "unknown entry field" => [lock_with_entry(skill_entry + "    secret: value\n"), "unknown keys: secret"],
      "invalid digest" => [lock_with_entry(skill_entry.sub(DIGEST_A, "abc")), "source_digest must be a sha256 digest"],
      "empty identifier" => [lock_with_entry(skill_entry.sub("source: personal-skills", "source: ''")), "source must be a non-empty string"],
    }

    cases.each do |label, (yaml, message)|
      error = assert_raises(Workbench::AppliedLockError, label) { parse(yaml) }
      assert_includes error.message, message, label
    end
  end

  def test_rejects_unsafe_source_and_owned_paths
    paths = ["/absolute", "../escape", "skills/../escape", "skills//item", "C:\\escape", "skills\\item"]
    paths.each do |path|
      error = assert_raises(Workbench::AppliedLockError) do
        parse(lock_with_entry(skill_entry.sub("skills/idea-brief", path)))
      end
      assert_includes error.message, "source_path must be a clean relative path", path
    end

    invalid_owned = ["README.md", "/tmp/item", "../item", ".agents/skills/other", ".agents/skills/idea-brief/child"]
    invalid_owned.each do |path|
      yaml = lock_with_entry(skill_entry.sub(".agents/skills/idea-brief", path))
      error = assert_raises(Workbench::AppliedLockError) { parse(yaml) }
      assert_match(/clean relative path|invalid owned path/, error.message, path)
    end
  end

  def test_rejects_duplicate_entries_and_ownership
    error = assert_raises(Workbench::AppliedLockError) do
      parse(lock_with_entry(skill_entry + skill_entry))
    end
    assert_includes error.message, "duplicate entry"

    second = skill_entry.sub("source: personal-skills", "source: other")
    error = assert_raises(Workbench::AppliedLockError) do
      parse(lock_with_entry(skill_entry + second))
    end
    assert_includes error.message, "owned by multiple entries"
  end

  def test_rejects_aliases_as_unsafe_yaml
    error = assert_raises(Workbench::AppliedLockError) do
      parse(lock_with_entry(skill_entry
        .sub("source_digest: #{DIGEST_A}", "source_digest: &digest #{DIGEST_A}")
        .sub("installed_digest: #{DIGEST_A}", "installed_digest: *digest")))
    end

    assert_match(/alias|Alias/i, error.message)
  end

  def test_store_reads_absence_as_empty_and_writes_by_atomic_replacement
    Dir.mktmpdir do |project|
      Dir.mkdir(File.join(project, ".agent"))
      store = Workbench::AppliedLock::Store.new(project_root: project)

      assert_empty store.read.entries

      old_path = File.join(project, ".agent", "skills-lock.yaml")
      File.write(old_path, "old content\n")
      old_inode = File.stat(old_path).ino
      state = parse(lock_with_entry(skill_entry))

      store.write(state)

      assert_equal Workbench::AppliedLock.serialize(state), File.read(old_path)
      refute_equal old_inode, File.stat(old_path).ino
      assert_equal state.entries.map(&:to_h), store.read.entries.map(&:to_h)
      assert_empty Dir.children(File.dirname(old_path)).grep(/skills-lock.*tmp/)
    end
  end

  def test_store_rejects_symlinked_lock_without_changing_target
    Dir.mktmpdir do |project|
      Dir.mkdir(File.join(project, ".agent"))
      target = File.join(project, "target")
      File.write(target, "unchanged")
      File.symlink(target, File.join(project, ".agent", "skills-lock.yaml"))
      store = Workbench::AppliedLock::Store.new(project_root: project)

      assert_raises(Workbench::AppliedLockError) { store.read }
      assert_raises(Workbench::AppliedLockError) { store.write(parse(base_yaml)) }
      assert_equal "unchanged", File.read(target)
    end
  end

  def test_store_does_not_treat_a_malformed_lock_as_ownership
    Dir.mktmpdir do |project|
      Dir.mkdir(File.join(project, ".agent"))
      File.write(File.join(project, ".agent", "skills-lock.yaml"), "version: 1\nentries: []\n")

      error = assert_raises(Workbench::AppliedLockError) do
        Workbench::AppliedLock::Store.new(project_root: project).read
      end

      assert_includes error.message, "missing key: hash_algorithm"
    end
  end

  private

  def parse(yaml)
    Workbench::AppliedLock.parse(yaml, path: ".agent/skills-lock.yaml")
  end

  def base_yaml
    "version: 1\nhash_algorithm: sha256\nmanifest_version: 1\nentries: []\n"
  end

  def lock_with_entry(entry)
    <<~YAML + entry
      version: 1
      hash_algorithm: sha256
      manifest_version: 1
      entries:
    YAML
  end

  def skill_entry
    <<~YAML.lines.map { |line| "  #{line}" }.join
      - kind: skill
        source: personal-skills
        name: idea-brief
        source_path: skills/idea-brief
        owned_paths:
          - .agents/skills/idea-brief
        source_digest: #{DIGEST_A}
        installed_digest: #{DIGEST_A}
    YAML
  end

  def bundle_entry
    <<~YAML.lines.map { |line| "  #{line}" }.join
      - kind: bundle
        source: sdd
        name: sdd
        source_path: install.sh
        owned_paths:
          - .agents/skills/sdd
        source_digest: #{DIGEST_B}
    YAML
  end
end
