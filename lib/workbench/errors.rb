# frozen_string_literal: true

module Workbench
  # Base error for workbench operations.
  class Error < StandardError; end

  # Raised when safe_load or safe_load_file encounters a syntax error,
  # an unsafe node type, or any other YAML safety violation.
  class YamlError < Error; end

  # Raised when source registry validation fails (missing fields,
  # unknown keys, unknown kinds/materializers, escaping paths, etc.).
  class RegistryError < Error; end

  # Raised when a project's desired skill selection is invalid.
  class DesiredStateError < Error; end

  # Raised when a project management path is unsafe or has an unexpected type.
  class PathContainmentError < Error; end

  # Raised when a filesystem tree cannot be represented safely and deterministically.
  class TreeManifestError < Error; end

  # Raised when applied ownership state is malformed or cannot be accessed safely.
  class AppliedLockError < Error; end

  # Raised when Preview expectations no longer match freshly observed inputs.
  class PreviewStaleError < Error
    attr_reader :input, :expected_revision, :actual_revision

    def initialize(input:, expected_revision:, actual_revision:)
      @input = input
      @expected_revision = expected_revision
      @actual_revision = actual_revision
      super("stale #{input} revision: expected #{expected_revision.inspect}, got #{actual_revision.inspect}")
    end
  end

  # Raised when current project inputs cannot safely produce a Preview.
  class PreviewInputError < Error
    attr_reader :diagnostics

    def initialize(diagnostics)
      @diagnostics = diagnostics.freeze
      details = diagnostics.map { |item| "#{item.code} (#{item.path})" }.join(", ")
      super("preview inputs are invalid: #{details}")
    end
  end

  # Raised when an ordinary skill cannot be staged and installed safely.
  class OrdinaryInstallError < Error; end

  # Raised when an ordinary skill's locked destination cannot be removed safely.
  class OrdinaryRemoveError < Error; end

  # Raised when a validated Preview cannot be applied by the current materializers.
  class ApplyInputError < Error; end
end
