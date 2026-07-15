# Task 17 — Orchestrate Desired-State Save and Checkpoints

## Depends on

Tasks 11 and 15–16 provide atomic lock writing and verified ordinary actions.

## What to do

1. Revalidate a current Preview input, then atomically write its exact validated
   `.agent/skills.yaml` before materialization.
2. Execute additions/updates one item at a time, followed by removals.
3. Atomically checkpoint the lock after every verified action or stale-lock
   cleanup; never checkpoint before verification.
4. Stop at the first action failure and return completed actions plus that
   failure.
5. Keep orchestration synchronous and transport-independent.

Do not add SDD, project mutexes, HTTP, or retained operation logs.

## How to verify

```bash
ruby -Itest test/apply_orchestration_test.rb
make verify
```

## What success looks like

- Desired YAML is saved before the first action.
- Action order and per-action checkpoint order are explicit and tested.
- A failed action is never represented as successfully locked.
