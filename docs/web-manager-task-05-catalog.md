# Task 05 — Assemble the Diagnostic Catalog

## Depends on

Tasks 03–04 provide source and package records.

## What to do

1. Assemble all registered ordinary packages and declared bundles into one
   deterministic catalog result with structured diagnostics.
2. Reject flat destination-name collisions across sources.
3. Disable only selections affected by a broken source/item; preserve valid
   catalog items where the plan allows partial operation.
4. Compute a deterministic catalog revision from all selection-relevant state.
5. Prove each scan is fresh: adding a valid package under an already registered
   source changes the next result and revision without restart or registry edit.

Do not add profile groups, project state, or HTTP.

## How to verify

```bash
ruby -Itest test/catalog_test.rb
make verify
```

## What success looks like

- Catalog entries, bundle metadata, diagnostics, enabled state, and revision are
  stable for unchanged inputs.
- Duplicate names and broken items cannot be selected.
- Canonical additions appear on the next scan.
