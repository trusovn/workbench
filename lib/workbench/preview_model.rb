# frozen_string_literal: true

require "yaml"
require_relative "desired_state"
require_relative "errors"
require_relative "ordinary_planner"
require_relative "project_snapshot"
require_relative "sdd_adapter"

module Workbench
  PreviewYamlDiff = Struct.new(:before_yaml, :after_yaml, keyword_init: true)
  PreviewWarning = Struct.new(:code, :message, :source, :name, keyword_init: true)
  PreviewMissingItem = Struct.new(:kind, :source, :name, keyword_init: true)
  PreviewResult = Struct.new(
    :yaml_diff,
    :actions,
    :warnings,
    :missing_items,
    :catalog_revision,
    :project_revision,
    :desired_state,
    keyword_init: true,
  )

  class PreviewModel
    def initialize(project_root:, catalog:, draft:, expected_catalog_revision:, expected_project_revision:)
      @project_root = project_root
      @catalog = catalog
      @draft = draft
      @expected_catalog_revision = expected_catalog_revision
      @expected_project_revision = expected_project_revision
    end

    def build
      reject_stale("catalog", @expected_catalog_revision, @catalog.revision)

      current = Workbench.build_project_snapshot(project_root: @project_root, catalog: @catalog)
      reject_stale("project", @expected_project_revision, current.revision)
      reject_invalid(current)

      desired_state = parse_draft
      planning = Workbench.build_project_snapshot(
        project_root: @project_root,
        catalog: @catalog,
        additional_desired_state: desired_state,
      )
      reject_invalid(planning)

      ordinary_actions = Workbench.plan_ordinary_skills(
        desired_state: desired_state,
        sources: planning.sources,
        destinations: planning.destinations,
        lock_state: planning.lock_state,
      )
      sdd_actions = Workbench.plan_sdd_bundle(
        desired_state: desired_state,
        catalog_bundles: @catalog.bundles,
        sources: planning.sources,
        destinations: planning.destinations,
        lock_state: planning.lock_state,
        project_root: @project_root,
      )
      actions = (ordinary_actions + sdd_actions).freeze
      missing_items = desired_state.skills.select(&:missing).map do |item|
        PreviewMissingItem.new(kind: "skill", source: item.source, name: item.name).freeze
      end.freeze
      warnings = missing_items.map do |item|
        PreviewWarning.new(
          code: "missing_skill",
          message: "#{item.source}/#{item.name} is missing from the canonical catalog and cannot be installed",
          source: item.source,
          name: item.name,
        ).freeze
      end.freeze

      freeze_desired_state(desired_state)
      PreviewResult.new(
        yaml_diff: PreviewYamlDiff.new(
          before_yaml: Workbench.serialize_desired_state(current.desired_state).freeze,
          after_yaml: Workbench.serialize_desired_state(desired_state).freeze,
        ).freeze,
        actions: actions,
        warnings: warnings,
        missing_items: missing_items,
        catalog_revision: @catalog.revision,
        project_revision: planning.revision,
        desired_state: desired_state,
      ).freeze
    end

    private

    def parse_draft
      Workbench.parse_desired_state(YAML.dump(@draft), catalog: @catalog, path: "preview draft")
    end

    def reject_stale(input, expected, actual)
      return if expected == actual

      raise PreviewStaleError.new(
        input: input,
        expected_revision: expected,
        actual_revision: actual,
      )
    end

    def reject_invalid(snapshot)
      raise PreviewInputError, snapshot.diagnostics if snapshot.apply_blocked
    end

    def freeze_desired_state(desired_state)
      desired_state.skills.each(&:freeze)
      desired_state.bundles.each(&:freeze)
      desired_state.skills.freeze
      desired_state.bundles.freeze
      desired_state.freeze
    end
  end

  def self.preview_project(project_root:, catalog:, draft:, expected_catalog_revision:, expected_project_revision:)
    PreviewModel.new(
      project_root: project_root,
      catalog: catalog,
      draft: draft,
      expected_catalog_revision: expected_catalog_revision,
      expected_project_revision: expected_project_revision,
    ).build
  end
end
