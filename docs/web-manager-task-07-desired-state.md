# Task 07 — Parse and Serialize Project Desired State

## Depends on

Tasks 05–06 define valid ordinary items and the one bundle.

## What to do

1. Strictly and safely parse `.agent/skills.yaml` version 1.
2. Require only the planned keys and unique source/name pairs; keep ordinary
   items in `skills` and declared bundles in `bundles`.
3. Reject unknown versions, keys, sources, skills, bundles, duplicates, and
   cross-source destination collisions.
4. Preserve safely parsed references that disappeared from the current catalog
   as removable missing draft items.
5. Serialize deterministically by source/name and never include profile data.

Do not discover projects or write files atomically yet.

## How to verify

```bash
ruby -Itest test/desired_state_test.rb
make verify
```

## What success looks like

- Valid desired state round-trips to one canonical representation.
- Every invalid schema case fails precisely and without a write.
- Missing items can be shown and removed but cannot be reinstalled from project
  copies.
