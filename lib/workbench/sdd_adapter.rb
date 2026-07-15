# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require_relative "applied_lock"
require_relative "desired_state"
require_relative "errors"
require_relative "ordinary_install"
require_relative "path_containment"
require_relative "project_snapshot"
require_relative "tree_manifest"

module Workbench
  class SddMaterializationError < Error; end

  SddAction = Struct.new(
    :action,
    :source,
    :name,
    :materializer,
    :source_root,
    :source_path,
    :source_digest,
    :destination,
    :destination_digest,
    :reason,
    :argv,
    :lock_entry,
    keyword_init: true,
  )

  class SddAdapter
    MATERIALIZER = "sdd-installer"
    SOURCE = "sdd"
    NAME = "sdd"

    attr_reader :source_root, :project_root

    def initialize(catalog_item:, project_root:)
      unless catalog_item.source == SOURCE && catalog_item.name == NAME &&
          catalog_item.materializer == MATERIALIZER
        raise ArgumentError, "only sdd/sdd may use sdd-installer"
      end

      @source_root = catalog_item.path
      @project_root = project_root
    end

    def argv(action)
      unless %w[add update remove].include?(action)
        raise ArgumentError, "unsupported SDD action #{action.inspect}"
      end

      command = [
        File.join(source_root, "install.sh"),
        "codex",
        "--src", source_root,
        "--prefix", project_root,
      ]
      command << "--uninstall" if action == "remove"
      command.freeze
    end
  end

  SddMaterializationResult = Struct.new(:action, :lock_entry, keyword_init: true)

  class SddProcessRunner
    Result = Struct.new(:stdout, :stderr, :exitstatus, keyword_init: true) do
      def success?
        exitstatus.zero?
      end
    end

    def call(argv)
      stdout, stderr, status = Open3.capture3(*argv)
      Result.new(stdout: stdout, stderr: stderr, exitstatus: status.exitstatus).freeze
    end
  end

  class SddMaterialization
    SOURCE_COMPONENTS = %w[install.sh skills agents].freeze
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
    BUNDLE_DESTINATION = ".agents/skills/sdd"

    def self.expected_owned_paths
      ([BUNDLE_DESTINATION] + EXPECTED_CODEX_AGENTS.map { |name| ".codex/agents/#{name}" }).sort.freeze
    end

    def self.outputs_match?(source_root:, project_root:)
      paths = PathContainment.new(project_root: project_root)
      bundle = paths.removal_target(BUNDLE_DESTINATION)
      stat = File.lstat(bundle)
      return false unless stat.directory? && !stat.symlink? && Dir.children(bundle).sort == %w[agents skills]

      %w[agents skills].each do |component|
        source_digest = TreeManifest.build(File.join(source_root, component)).digest
        installed_digest = TreeManifest.build(File.join(bundle, component)).digest
        return false unless installed_digest == source_digest
      end

      agents_directory = paths.removal_target(".codex/agents")
      names = Dir.children(agents_directory).select { |name| name.start_with?("sdd-") }.sort
      return false unless names == EXPECTED_CODEX_AGENTS

      names.all? do |name|
        agent = paths.removal_target(".codex/agents/#{name}")
        agent_stat = File.lstat(agent)
        agent_stat.file? && !agent_stat.symlink?
      end
    rescue PathContainmentError, TreeManifestError, SystemCallError, ArgumentError
      false
    end

    def self.source_digest(root)
      stat = File.lstat(root)
      raise ArgumentError, "bundle root is not a real directory" unless stat.directory? && !stat.symlink?
      root = File.realpath(root)

      payload = SOURCE_COMPONENTS.map do |component|
        path = File.join(root, component)
        if component == "install.sh"
          file_stat = File.lstat(path)
          raise ArgumentError, "bundle installer is not a regular file" unless file_stat.file? && !file_stat.symlink?

          {
            "path" => component,
            "type" => "file",
            "executable_bits" => file_stat.mode & 0o111,
            "content_digest" => digest_file(path, file_stat),
          }
        else
          manifest = TreeManifest.build(path)
          { "path" => component, "type" => "directory", "digest" => manifest.digest }
        end
      end
      digest_json(
        "manifest_version" => TreeManifest::MANIFEST_VERSION,
        "hash_algorithm" => TreeManifest::HASH_ALGORITHM,
        "entries" => payload,
      )
    end

    def self.digest_file(path, expected_stat)
      digest = Digest::SHA256.new
      flags = File::RDONLY | File::BINARY | File::NOFOLLOW
      File.open(path, flags) do |file|
        opened_stat = file.stat
        unless opened_stat.file? && opened_stat.dev == expected_stat.dev && opened_stat.ino == expected_stat.ino
          raise ArgumentError, "file changed while being read: #{path}"
        end
        while (chunk = file.read(64 * 1024))
          digest << chunk
        end
      end
      "sha256:#{digest.hexdigest}"
    end
    private_class_method :digest_file

    def self.digest_json(payload)
      "sha256:#{Digest::SHA256.hexdigest(JSON.generate(payload))}"
    end
    private_class_method :digest_json

    def initialize(project_root:, runner: nil)
      @project_path = project_root
      @project_root = File.realpath(project_root)
      @paths = PathContainment.new(project_root: project_root)
      @runner = runner || SddProcessRunner.new
    rescue PathContainmentError, SystemCallError => error
      raise SddMaterializationError, "SDD project validation failed: #{error.message}"
    end

    def materialize(action)
      validate_action!(action)
      verify_source!(action, "before materialization")
      action.action == "remove" ? validate_removal_entry!(action.lock_entry) : verify_destination!(action)

      process_result = @runner.call(action.argv)
      unless process_result.success?
        detail = process_result.stderr.to_s.strip
        suffix = detail.empty? ? "" : ": #{detail}"
        raise SddMaterializationError, "SDD installer exited #{process_result.exitstatus}#{suffix}"
      end

      verify_source!(action, "during materialization")
      lock_entry = if action.action == "remove"
        verify_removed!(action.lock_entry)
        action.lock_entry
      else
        verify_installed!(action)
      end
      SddMaterializationResult.new(action: action.action, lock_entry: lock_entry).freeze
    rescue SddMaterializationError
      raise
    rescue AppliedLockError, PathContainmentError, TreeManifestError, SystemCallError,
        IOError, ArgumentError, NoMethodError => error
      raise SddMaterializationError, "SDD #{action&.action || 'materialization'} failed: #{error.message}"
    end

    def verify_unchanged(action)
      validate_action!(action, allowed: ["unchanged"])
      verify_source!(action, "before unchanged verification")
      entry = verify_installed!(action)
      SddMaterializationResult.new(action: "unchanged", lock_entry: entry).freeze
    rescue SddMaterializationError
      raise
    rescue AppliedLockError, PathContainmentError, TreeManifestError, SystemCallError,
        IOError, ArgumentError, NoMethodError => error
      raise SddMaterializationError, "SDD unchanged verification failed: #{error.message}"
    end

    private

    def validate_action!(action, allowed: %w[add update remove])
      unless allowed.include?(action.action) && action.source == SddAdapter::SOURCE &&
          action.name == SddAdapter::NAME && action.materializer == SddAdapter::MATERIALIZER
        raise SddMaterializationError, "invalid SDD action identity"
      end
      source_stat = File.lstat(action.source_root)
      unless action.source_root.is_a?(String) && source_stat.directory? && !source_stat.symlink?
        raise SddMaterializationError, "canonical SDD source path changed"
      end
      project_stat = File.lstat(@project_path)
      unless project_stat.directory? && !project_stat.symlink? && File.realpath(@project_path) == @project_root
        raise SddMaterializationError, "SDD project path changed"
      end
      expected = SddAdapter.new(
        catalog_item: Struct.new(:source, :name, :materializer, :path).new(
          action.source, action.name, action.materializer, action.source_root,
        ),
        project_root: @project_path,
      ).argv(action.action == "unchanged" ? "update" : action.action)
      expected = nil if action.action == "unchanged"
      unless action.argv == expected
        raise SddMaterializationError, "SDD action argv does not match the server-owned command"
      end
      unless action.destination == BUNDLE_DESTINATION
        raise SddMaterializationError, "SDD action destination is invalid"
      end
    end

    def verify_source!(action, phase)
      actual = self.class.source_digest(action.source_root)
      return if actual == action.source_digest

      label = phase == "during materialization" ? "during materialization" : phase
      raise SddMaterializationError, "canonical SDD source changed #{label}"
    end

    def verify_destination!(action)
      destination = @paths.removal_target(BUNDLE_DESTINATION)
      File.lstat(destination)
      if action.action == "add"
        raise SddMaterializationError, "SDD add destination is no longer absent"
      end
      actual = OrdinaryInstall.destination_digest(destination)
      unless action.action == "update" && actual == action.destination_digest
        raise SddMaterializationError, "SDD update destination changed before materialization"
      end
    rescue Errno::ENOENT
      return if action.action == "add"

      raise SddMaterializationError, "SDD update destination is no longer present"
    end

    def verify_installed!(action)
      unless self.class.outputs_match?(source_root: action.source_root, project_root: @project_path)
        raise SddMaterializationError, "installed SDD outputs are unexpected, missing, unsafe, or changed"
      end

      AppliedLock::Entry.new(
        kind: "bundle",
        source: SddAdapter::SOURCE,
        name: SddAdapter::NAME,
        source_path: "install.sh",
        owned_paths: self.class.expected_owned_paths,
        source_digest: action.source_digest,
        installed_digest: nil,
      ).freeze
    end

    def validate_removal_entry!(entry)
      normalized = normalize_entry(entry)
      unless normalized.kind == "bundle" && normalized.source == SddAdapter::SOURCE &&
          normalized.name == SddAdapter::NAME && normalized.owned_paths.include?(BUNDLE_DESTINATION)
        raise SddMaterializationError, "SDD removal requires its exact bundle lock entry"
      end
      normalized.owned_paths.each { |path| @paths.removal_target(path) }
    end

    def verify_removed!(entry)
      normalize_entry(entry).owned_paths.each do |path|
        File.lstat(@paths.removal_target(path))
        raise SddMaterializationError, "owned SDD output is still present after removal: #{path}"
      rescue Errno::ENOENT
        nil
      end
    end

    def normalize_entry(entry)
      state = AppliedLock::State.new(
        version: AppliedLock::VERSION,
        hash_algorithm: TreeManifest::HASH_ALGORITHM,
        manifest_version: TreeManifest::MANIFEST_VERSION,
        entries: [entry],
      )
      AppliedLock.parse(AppliedLock.serialize(state)).entries.fetch(0)
    end
  end

  class SddPlanner
    DESTINATION = ".agents/skills/sdd"

    def initialize(desired_state:, catalog_bundles:, sources:, destinations:, lock_state:, project_root:)
      @desired_items = desired_state.bundles
      @catalog_bundles = catalog_bundles
      @sources = sources.to_h { |source| [[source.kind, source.source, source.name], source] }
      @destinations = destinations.to_h { |destination| [destination.path, destination] }
      @locked_entries = lock_state.entries.select { |entry| entry.kind == "bundle" }
      @project_root = project_root
    end

    def plan
      validate_cardinality!
      item = @desired_items.first
      entry = @locked_entries.first

      action = item ? plan_selected(item, entry) : plan_deselected(entry)
      action ? [action].freeze : [].freeze
    end

    private

    def validate_cardinality!
      if @desired_items.length > 1 || @locked_entries.length > 1
        raise ArgumentError, "only one SDD bundle is supported"
      end
      @desired_items.each { |item| validate_identity!(item.source, item.name) }
      @locked_entries.each { |entry| validate_identity!(entry.source, entry.name) }
    end

    def validate_identity!(source, name)
      return if source == SddAdapter::SOURCE && name == SddAdapter::NAME

      raise ArgumentError, "only sdd/sdd may use sdd-installer"
    end

    def plan_selected(item, current_lock)
      raise ArgumentError, "canonical SDD bundle is not available" unless item.catalog_item

      adapter = SddAdapter.new(catalog_item: item.catalog_item, project_root: @project_root)
      source = @sources.fetch(["bundle", item.source, item.name])
      unless source.status == "available" && source.digest
        raise ArgumentError, "canonical source is not available for sdd/sdd"
      end

      destination = fetch_destination(DESTINATION)
      action, reason = selected_result(destination, current_lock, source.digest, adapter.source_root)
      build_action(
        action: action,
        reason: reason,
        adapter: adapter,
        source_digest: source.digest,
        destination: destination,
        lock_entry: current_lock,
      )
    end

    def plan_deselected(entry)
      return unless entry

      catalog_item = @catalog_bundles.find do |bundle|
        bundle.source == SddAdapter::SOURCE && bundle.name == SddAdapter::NAME
      end
      raise ArgumentError, "canonical SDD bundle is not available" unless catalog_item

      adapter = SddAdapter.new(catalog_item: catalog_item, project_root: @project_root)
      source = @sources[["bundle", SddAdapter::SOURCE, SddAdapter::NAME]]
      source_digest = if source&.status == "available" && source.digest
        source.digest
      else
        entry.source_digest
      end
      destination = fetch_destination(DESTINATION)
      build_action(
        action: "remove",
        reason: "deselected_locked_bundle",
        adapter: adapter,
        source_digest: source_digest,
        destination: destination,
        lock_entry: entry,
      )
    end

    def selected_result(destination, current_lock, source_digest, source_root)
      return ["add", "destination_absent"] if destination.status == "absent"
      complete_ownership = current_lock&.owned_paths == SddMaterialization.expected_owned_paths
      outputs_match = !complete_ownership || SddMaterialization.outputs_match?(
        source_root: source_root,
        project_root: @project_root,
      )
      if current_lock && current_lock.source_digest == source_digest &&
          owned_outputs_present?(current_lock) && outputs_match
        ["unchanged", "bundle_matches_source"]
      else
        ["update", "bundle_not_current"]
      end
    end

    def owned_outputs_present?(entry)
      entry.owned_paths.all? { |path| fetch_destination(path).status == "present" }
    end

    def fetch_destination(path)
      destination = @destinations.fetch(path)
      unless %w[present absent].include?(destination.status)
        raise ArgumentError, "destination is not plannable: #{path}"
      end
      destination
    end

    def build_action(action:, reason:, adapter:, source_digest:, destination:, lock_entry:)
      SddAction.new(
        action: action,
        source: SddAdapter::SOURCE,
        name: SddAdapter::NAME,
        materializer: SddAdapter::MATERIALIZER,
        source_root: adapter.source_root,
        source_path: "install.sh",
        source_digest: source_digest,
        destination: DESTINATION,
        destination_digest: destination.digest,
        reason: reason,
        argv: action == "unchanged" ? nil : adapter.argv(action),
        lock_entry: lock_entry,
      ).freeze
    end
  end

  def self.plan_sdd_bundle(desired_state:, catalog_bundles:, sources:, destinations:, lock_state:, project_root:)
    SddPlanner.new(
      desired_state: desired_state,
      catalog_bundles: catalog_bundles,
      sources: sources,
      destinations: destinations,
      lock_state: lock_state,
      project_root: project_root,
    ).plan
  end
end
