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
end
