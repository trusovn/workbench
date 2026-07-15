# Task 18 — Prove Partial-Failure Recovery and Convergence

## Depends on

Task 17 provides the complete ordinary Apply lifecycle.

## What to do

1. Add narrow injected failures at copy/replace/checkpoint boundaries.
2. Prove earlier verified actions remain honestly checkpointed and the failed
   action does not.
3. Prove desired YAML remains saved after a later failure and a fresh Preview
   derives the repair needed to converge.
4. Recheck source/path/digest preconditions immediately before mutation and
   detect source change during an action.
5. Prove unlocked unselected and adjacent content remains byte-for-byte intact
   across failure and retry.

Do not implement rollback or cross-filesystem transaction semantics.

## How to verify

```bash
ruby -Itest test/apply_recovery_test.rb
make verify
```

## What success looks like

- Each injected failure leaves truthful desired, lock, and filesystem state.
- The next Preview plans an add/update/remove needed to converge.
- Retrying reaches the canonical desired state without force/adoption controls.
