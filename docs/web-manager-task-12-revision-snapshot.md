# Task 12 — Snapshot Project Inputs and Revisions

## Depends on

Tasks 05, 07, 10, and 11 provide every state component to observe.

## What to do

1. Build a read-only project snapshot containing catalog revision, parsed saved
   selection, lock state, relevant source digests, and destination state.
2. Compute a deterministic project revision covering every input whose change
   must stale a Preview.
3. Represent invalid desired state or lock state as structured diagnostics; an
   invalid lock must explicitly block future Apply.
4. Keep the snapshot transport-independent and free of filesystem writes.

Do not compute reconciliation actions yet.

## How to verify

```bash
ruby -Itest test/project_snapshot_test.rb
make verify
```

## What success looks like

- Unchanged inputs produce the same revision.
- Selection, source, destination, configuration, or lock changes alter the
  appropriate revision.
- Reading a snapshot never mutates project state.
