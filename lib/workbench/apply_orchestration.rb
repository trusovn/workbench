# frozen_string_literal: true

require_relative "applied_lock"
require_relative "desired_state"
require_relative "errors"
require_relative "ordinary_install"
require_relative "ordinary_planner"
require_relative "ordinary_remove"
require_relative "preview_model"
require_relative "project_snapshot"
require_relative "sdd_adapter"
require_relative "tree_manifest"

module Workbench
  ApplyFailure = Struct.new(:action, :stage, :error_class, :message, keyword_init: true)
  ApplyResult = Struct.new(:completed_actions, :failure, :desired_state, keyword_init: true)

  class ApplyOrchestration
    def initialize(project_root:, catalog:, preview:, desired_store: nil, lock_store: nil,
      installer: nil, remover: nil, process_runner: nil)
      @project_root = project_root
      @catalog = catalog
      @preview = preview
      @desired_store = desired_store || DesiredStateStore.new(project_root: project_root)
      @lock_store = lock_store || AppliedLock::Store.new(project_root: project_root)
      @installer = installer || OrdinaryInstall.new(project_root: project_root)
      @remover = remover || OrdinaryRemove.new(project_root: project_root)
      @sdd_materialization = SddMaterialization.new(
        project_root: project_root,
        runner: process_runner,
      )
    end

    def apply
      desired_state, actions, lock_state = revalidate
      @desired_store.write(desired_state)

      completed = []
      ordered_actions(actions).each do |action|
        materialization = perform_action(action)
        failure = materialization if materialization.is_a?(ApplyFailure)
        return result(completed, failure, desired_state) if failure

        begin
          lock_state = checkpoint(lock_state, action, materialization)
        rescue StandardError => error
          return result(completed, failure_for(action, "checkpoint", error), desired_state)
        end
        completed << action
      end

      result(completed, nil, desired_state)
    end

    private

    def revalidate
      reject_stale("catalog", @preview.catalog_revision, @catalog.revision)
      desired_state = Workbench.parse_desired_state(
        Workbench.serialize_desired_state(@preview.desired_state),
        catalog: @catalog,
        path: "preview desired state",
      )
      snapshot = Workbench.build_project_snapshot(
        project_root: @project_root,
        catalog: @catalog,
        additional_desired_state: desired_state,
      )
      reject_stale("project", @preview.project_revision, snapshot.revision)
      raise PreviewInputError, snapshot.diagnostics if snapshot.apply_blocked

      ordinary_actions = Workbench.plan_ordinary_skills(
        desired_state: desired_state,
        sources: snapshot.sources,
        destinations: snapshot.destinations,
        lock_state: snapshot.lock_state,
      )
      sdd_actions = Workbench.plan_sdd_bundle(
        desired_state: desired_state,
        catalog_bundles: @catalog.bundles,
        sources: snapshot.sources,
        destinations: snapshot.destinations,
        lock_state: snapshot.lock_state,
        project_root: @project_root,
      )
      actions = ordinary_actions + sdd_actions
      [desired_state, actions, snapshot.lock_state]
    rescue NoMethodError => error
      raise ApplyInputError, "invalid Preview result: #{error.message}"
    end

    def reject_stale(input, expected, actual)
      return if expected == actual

      raise PreviewStaleError.new(
        input: input,
        expected_revision: expected,
        actual_revision: actual,
      )
    end

    def ordered_actions(actions)
      selected, removals = actions.partition { |action| action.action != "remove" }
      selected + removals
    end

    def perform_action(action)
      return perform_sdd_action(action) if action.is_a?(SddAction)

      case action.action
      when "add", "update"
        @installer.install(action)
      when "unchanged"
        verify_unchanged(action)
      when "remove"
        @remover.remove(action.lock_entry)
      else
        raise ApplyInputError, "unknown ordinary action #{action.action.inspect}"
      end
    rescue StandardError => error
      failure_for(action, "materialize", error)
    end

    def perform_sdd_action(action)
      if action.action == "unchanged"
        @sdd_materialization.verify_unchanged(action)
      else
        @sdd_materialization.materialize(action)
      end
    end

    def verify_unchanged(action)
      source_digest = TreeManifest.build(action.package_path).digest
      unless source_digest == action.source_digest
        raise OrdinaryInstallError, "canonical source changed before unchanged verification"
      end

      destination = File.join(@project_root, action.destination)
      installed_digest = OrdinaryInstall.destination_digest(destination)
      unless installed_digest == action.source_digest
        raise OrdinaryInstallError, "unchanged destination no longer matches the canonical source"
      end
    rescue TreeManifestError, SystemCallError => error
      raise OrdinaryInstallError, "unchanged verification failed for #{action.name}: #{error.message}"
    end

    def checkpoint(lock_state, action, materialization)
      entries = lock_state.entries.dup
      lock_change, lock_entry = checkpoint_change(action, materialization)
      identity = lock_identity(lock_entry)
      if lock_change == "remove"
        entries.reject! { |entry| lock_identity(entry) == identity }
      elsif lock_change == "upsert"
        owned_paths = lock_entry.owned_paths
        entries.reject! do |entry|
          lock_identity(entry) == identity || !(entry.owned_paths & owned_paths).empty?
        end
        entries << lock_entry
      elsif lock_change != "none"
        raise AppliedLockError, "unknown lock change #{lock_change.inspect}"
      end

      state = AppliedLock::State.new(
        version: AppliedLock::VERSION,
        hash_algorithm: TreeManifest::HASH_ALGORITHM,
        manifest_version: TreeManifest::MANIFEST_VERSION,
        entries: entries,
      )
      normalized = AppliedLock.parse(AppliedLock.serialize(state))
      @lock_store.write(normalized)
      normalized
    end

    def checkpoint_change(action, materialization)
      return [action.lock_change, action.lock_entry] unless action.is_a?(SddAction)
      return ["remove", action.lock_entry] if action.action == "remove"

      ["upsert", materialization.lock_entry]
    end

    def lock_identity(entry)
      [entry.kind, entry.source, entry.name]
    end

    def failure_for(action, stage, error)
      ApplyFailure.new(
        action: action,
        stage: stage,
        error_class: error.class.name,
        message: error.message,
      ).freeze
    end

    def result(completed, failure, desired_state)
      ApplyResult.new(
        completed_actions: completed.freeze,
        failure: failure,
        desired_state: desired_state,
      ).freeze
    end
  end

  def self.apply_preview(project_root:, catalog:, preview:, **dependencies)
    ApplyOrchestration.new(
      project_root: project_root,
      catalog: catalog,
      preview: preview,
      **dependencies,
    ).apply
  end
end
