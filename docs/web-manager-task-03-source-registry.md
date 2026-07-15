# Task 03 — Parse and Validate the Source Registry

## Depends on

Task 02 leaves a tested shared Ruby seam.

## What to do

1. Add a transport-independent safe YAML loader for manager-owned schemas:
   aliases disabled and mappings/sequences/scalars only.
2. Parse `sources.yaml` with strict required/allowed fields, contained root
   paths, known source kinds, and a closed materializer ID set.
3. Add `materializer: sdd-installer` to the registered SDD source.
4. Return precise validation errors for malformed schemas, unknown keys,
   unknown materializers, missing roots, and escaping roots.

Do not scan skill packages or change legacy registry semantics unnecessarily.

## How to verify

```bash
ruby -Itest test/source_registry_test.rb
make verify
```

## What success looks like

- The current registry parses into deterministic typed/structured entries.
- Unsafe or unknown registry data is rejected before discovery or execution.
- YAML never supplies commands or arbitrary installer arguments.
- Legacy characterization remains green.
