# frozen_string_literal: true

require "yaml"
require_relative "../workbench/errors"

module Workbench
  # Known source kinds accepted by the registry.
  SOURCE_KINDS = %w[skill-collection tool-repository].freeze

  # Closed set of materializer IDs.  nil (or absent) means the default
  # ordinary-copy materializer; every other value must be listed here.
  MATERIALIZER_IDS = %w[sdd-installer].freeze
  SourceRegistryDiagnostic = Struct.new(:code, :message, :path, :severity, :source, keyword_init: true)
  SourceRegistryScan = Struct.new(:sources, :diagnostics, keyword_init: true)

  # ---------------------------------------------------------------------------
  # Safe YAML loader
  # ---------------------------------------------------------------------------

  # Load a YAML file using a transport-independent safe loader that
  # rejects aliases and any node type other than mappings, sequences,
  # and scalars.  Returns a Ruby Hash, Array, or scalar.
  #
  # Raises Workbench::YamlError on syntax errors or unsafe content.
  def self.safe_load_file(path)
    content = File.read(path, encoding: "UTF-8")
    result = safe_load(content, filepath: path)
    result
  end

  # Parse +string+ with a safe YAML loader.  Aliases are disabled;
  # only mappings, sequences, and scalars are permitted.
  #
  # Raises Workbench::YamlError on syntax errors or unsafe content.
  def self.safe_load(string, filepath: nil)
    # Use Psych with aliases disabled and permitted_classes empty.
    # restrict_to_references: true blocks aliases by default.
    # We also set permitted_classes and permitted_symbols to empty arrays
    # to prevent Ruby object instantiation.
    begin
      result = YAML.safe_load(
        string,
        aliases: false,
        permitted_classes: [],
        permitted_symbols: [],
      )
    rescue Psych::SyntaxError, Psych::DisallowedClass, Psych::BadAlias => e
      location = filepath ? " (#{filepath})" : ""
      raise Workbench::YamlError, "#{path_or_location(filepath)}: #{e.message.lines.first.strip}#{location}"
    end

    # Reject nil (empty file) and anything other than Hash/Array/Scalar.
    unless result.is_a?(Hash) || result.is_a?(Array) || result.is_a?(String) || result.is_a?(Numeric) || result.is_a?(TrueClass) || result.is_a?(FalseClass)
      raise Workbench::YamlError, "#{path_or_location(filepath)}: unsafe YAML node type: #{result.class}"
    end

    result
  end

  # ---------------------------------------------------------------------------
  # Source registry parsing and validation
  # ---------------------------------------------------------------------------

  # Parse +sources.yaml+ and return a validated source registry Hash.
  #
  # Each source entry is validated for:
  #   - presence of a non-empty 'path' (String)
  #   - presence of an optional 'kind' that must be a known source kind
  #   - presence of an optional 'materializer' that must be in the closed set
  #   - path must be contained under the workbench root (not escape)
  #   - no unknown keys are present
  #
  # Returns a Hash keyed by source name with values that are validated
  # source entry hashes containing :path, :kind, and optionally :materializer.
  #
  # Raises Workbench::RegistryError for any validation failure.
  def self.parse_source_registry(root, registry_path:)
    scan = scan_source_registry(root, registry_path: registry_path)
    raise Workbench::RegistryError, scan.diagnostics.first.message unless scan.diagnostics.empty?

    scan.sources
  end

  # Parse the registry while isolating invalid source entries. Schema-level
  # failures still raise because no source list can be trusted in that case.
  def self.scan_source_registry(root, registry_path:)
    begin
      content = safe_load_file(registry_path)
    rescue Workbench::YamlError => e
      raise Workbench::RegistryError, e.message
    end
    raise Workbench::RegistryError, "#{registry_path}: expected a YAML mapping" unless content.is_a?(Hash)

    sources = content["sources"]
    raise Workbench::RegistryError, "#{registry_path}: expected a 'sources' mapping" unless sources.is_a?(Hash)

    parsed = {}
    diagnostics = []
    root_real = File.realpath(root)

    sources.sort.each do |source_name, source_entry|
      begin
        unless source_entry.is_a?(Hash)
          raise Workbench::RegistryError, "source '#{source_name}': expected a mapping"
        end

        parsed[source_name] = validate_source_entry(source_name, source_entry, root, root_real, registry_path)
      rescue Workbench::RegistryError => e
        diagnostics << SourceRegistryDiagnostic.new(
          code: "invalid_source",
          message: e.message,
          path: registry_path,
          severity: "error",
          source: source_name,
        )
      end
    end

    SourceRegistryScan.new(sources: parsed, diagnostics: diagnostics)
  end

  private

  def self.path_or_location(filepath)
    filepath ? "file: #{filepath}" : "input"
  end

  def self.validate_source_entry(source_name, source_entry, root, root_real, registry_path)
    errors = []

    # --- Validate 'path' (required) ---
    raw_path = source_entry["path"]
    unless raw_path.is_a?(String) && !raw_path.empty?
      errors << "expected a non-empty 'path'"
    end

    # --- Validate 'kind' (optional, must be known) ---
    raw_kind = source_entry["kind"]
    if raw_kind
      unless SOURCE_KINDS.include?(raw_kind)
        errors << "unknown kind '#{raw_kind}'; known kinds: #{SOURCE_KINDS.join(', ')}"
      end
    end

    # --- Validate 'materializer' (optional, must be in closed set) ---
    raw_materializer = source_entry["materializer"]
    if raw_materializer
      unless MATERIALIZER_IDS.include?(raw_materializer)
        errors << "unknown materializer '#{raw_materializer}'; known materializers: #{MATERIALIZER_IDS.join(', ')}"
      end
    end

    # --- Check for unknown keys ---
    allowed_keys = %w[path kind materializer]
    unknown_keys = source_entry.keys - allowed_keys
    unless unknown_keys.empty?
      errors << "unknown keys: #{unknown_keys.sort.join(', ')}"
    end

    # --- Validate path containment ---
    if raw_path.is_a?(String) && !raw_path.empty?
      expanded_path = File.expand_path(raw_path, root)
      begin
        real_path = File.realpath(expanded_path)
        unless real_path.start_with?(root_real + File::SEPARATOR) || real_path == root_real
          errors << "path '#{raw_path}' escapes the workbench root"
        end
      rescue Errno::ENOENT
        errors << "path '#{raw_path}' does not exist"
      end
    end

    raise Workbench::RegistryError, "source '#{source_name}': #{errors.join('; ')}" unless errors.empty?

    # Build the validated entry.
    entry = { "path" => raw_path, "kind" => raw_kind }
    entry["materializer"] = raw_materializer unless raw_materializer.nil?
    entry
  end
end
