# Task 16 — Remove Exact Manager-Owned Ordinary Paths

## Depends on

Tasks 09 and 11 provide safe path and ownership records.

## What to do

1. Implement exact ordinary removal using only a validated lock entry.
2. Validate the target with `lstat` semantics without following a destination
   symlink, remove only that path, and verify absence.
3. Return a verified removal result suitable for lock checkpointing.
4. Treat an already absent owned destination as verified stale-lock cleanup.
5. Reject invalid/escaping ownership without deleting anything.

Do not sequence multiple actions or update the lock here.

## How to verify

```bash
ruby -Itest test/ordinary_remove_test.rb
make verify
```

## What success looks like

- Present owned and already absent owned cases behave as planned.
- Edited owned content is still removed without a force flow.
- Symlink/escape/invalid-lock cases leave all project content unchanged.
