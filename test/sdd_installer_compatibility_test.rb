# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)
$LOAD_PATH.unshift(File.join(ROOT, "lib"))
require "workbench/catalog"
require "workbench/project_snapshot"

class SddInstallerCompatibilityTest < Minitest::Test
  SDD_SOURCE = File.join(ROOT, "skill-sources", "sdd")
  INSTALLER = File.join(SDD_SOURCE, "install.sh")
  EXPECTED_CODEX_AGENTS = %w[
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
    @tmp = Dir.mktmpdir("sdd-installer-compatibility-")
    @prefix = File.join(@tmp, "project")
    @home = File.join(@tmp, "home")
    FileUtils.mkdir_p([@prefix, @home])
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def test_install_reinstall_and_uninstall_have_exact_owned_outputs
    stdout, stderr, status = run_installer

    assert status.success?, failure_message(stdout, stderr, status)
    assert_empty stderr
    assert_installed_contract

    installed_skill = File.join(@prefix, ".agents", "skills", "sdd", "skills", "specify", "SKILL.md")
    File.write(installed_skill, "locally changed\n")
    stale_agent = File.join(@prefix, ".codex", "agents", "sdd-stale.toml")
    unrelated_agent = File.join(@prefix, ".codex", "agents", "unrelated.toml")
    File.write(stale_agent, "stale\n")
    File.write(unrelated_agent, "unrelated\n")

    stdout, stderr, status = run_installer

    assert status.success?, failure_message(stdout, stderr, status)
    assert_empty stderr
    assert_installed_contract(extra_files: [unrelated_agent])
    refute File.exist?(stale_agent)
    assert_equal "unrelated\n", File.read(unrelated_agent)

    stdout, stderr, status = run_installer("--uninstall")

    assert status.success?, failure_message(stdout, stderr, status)
    assert_empty stderr
    assert_includes stdout, "uninstalled sdd from #{@prefix} (codex)"
    refute File.exist?(File.join(@prefix, ".agents", "skills", "sdd"))
    assert_empty Dir.glob(File.join(@prefix, ".codex", "agents", "sdd-*.{toml,md}"))
    assert_equal "unrelated\n", File.read(unrelated_agent)
  end

  def test_failed_reinstall_cleans_all_partial_sdd_outputs
    _stdout, _stderr, status = run_installer
    assert status.success?

    broken_source = File.join(@tmp, "broken-sdd")
    FileUtils.cp_r(SDD_SOURCE, broken_source)
    broken_skill = File.join(broken_source, "skills", "specify", "SKILL.md")
    File.write(broken_skill, File.read(broken_skill).sub("name: sdd-specify", "name: broken-specify"))
    unrelated_agent = File.join(@prefix, ".codex", "agents", "unrelated.toml")
    File.write(unrelated_agent, "unrelated\n")

    stdout, stderr, status = run_installer(source: broken_source)

    refute status.success?, failure_message(stdout, stderr, status)
    assert_includes stderr, "non-canonical frontmatter"
    refute File.exist?(File.join(@prefix, ".agents", "skills", "sdd"))
    assert_empty Dir.glob(File.join(@prefix, ".codex", "agents", "sdd-*.{toml,md}"))
    assert_equal "unrelated\n", File.read(unrelated_agent)
  end

  def test_bundle_source_digest_covers_installer_skills_and_agents
    baseline = bundle_digest(SDD_SOURCE)

    {
      "install.sh" => "\n# digest probe\n",
      File.join("skills", "specify", "SKILL.md") => "\nDigest probe.\n",
      File.join("agents", "analyst.md") => "\nDigest probe.\n",
    }.each do |relative_path, addition|
      source_copy = File.join(@tmp, relative_path.tr(File::SEPARATOR, "-"))
      FileUtils.cp_r(SDD_SOURCE, source_copy)
      File.open(File.join(source_copy, relative_path), "a") { |file| file.write(addition) }

      refute_equal baseline, bundle_digest(source_copy), "digest ignored #{relative_path}"
    end
  end

  private

  def run_installer(*extra_args, source: SDD_SOURCE)
    Open3.capture3(
      { "HOME" => @home },
      INSTALLER,
      "codex",
      "--src", source,
      "--prefix", @prefix,
      *extra_args,
    )
  end

  def assert_installed_contract(extra_files: [])
    bundle_root = File.join(@prefix, ".agents", "skills", "sdd")
    expected_bundle_files = (source_files("skills") + source_files("agents")).sort
    actual_bundle_files = relative_files(bundle_root)
    assert_equal expected_bundle_files, actual_bundle_files

    expected_bundle_files.each do |relative_path|
      assert FileUtils.compare_file(
        File.join(SDD_SOURCE, relative_path),
        File.join(bundle_root, relative_path),
      ), "installed content differs for #{relative_path}"
    end

    agents_dir = File.join(@prefix, ".codex", "agents")
    assert_equal EXPECTED_CODEX_AGENTS, Dir.children(agents_dir).grep(/\Asdd-.*\.toml\z/).sort

    expected_files = expected_bundle_files.map { |path| File.join(bundle_root, path) }
    expected_files.concat(EXPECTED_CODEX_AGENTS.map { |name| File.join(agents_dir, name) })
    expected_files.concat(extra_files)
    assert_equal expected_files.sort, relative_files(@prefix).map { |path| File.join(@prefix, path) }.sort
  end

  def source_files(component)
    relative_files(File.join(SDD_SOURCE, component)).map { |path| File.join(component, path) }
  end

  def relative_files(root)
    Dir.glob(File.join(root, "**", "*"), File::FNM_DOTMATCH).each_with_object([]) do |path, files|
      files << path.delete_prefix(root + File::SEPARATOR) if File.file?(path)
    end.sort
  end

  def bundle_digest(source_root)
    bundle = Workbench::CatalogBundle.new(
      source: "sdd",
      path: source_root,
      name: "sdd",
      materializer: "sdd-installer",
      enabled: true,
      diagnostics: [],
    )
    catalog = Workbench::CatalogResult.new(
      skills: [], bundles: [bundle], groups: [], diagnostics: [], revision: "catalog"
    )
    desired = Workbench::DesiredState.new(
      skills: [],
      bundles: [Workbench::DesiredStateItem.new(source: "sdd", name: "sdd", catalog_item: bundle)],
    )
    snapshot = Workbench.build_project_snapshot(
      project_root: @prefix,
      catalog: catalog,
      additional_desired_state: desired,
    )

    snapshot.sources.fetch(0).digest
  end

  def failure_message(stdout, stderr, status)
    "installer exited #{status.exitstatus}\nstdout:\n#{stdout}\nstderr:\n#{stderr}"
  end
end
