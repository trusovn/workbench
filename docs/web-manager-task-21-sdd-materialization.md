# Task 21 — Materialize and Checkpoint the SDD Bundle

## Depends on

Task 20 provides validated SDD intent/argv and Task 19 provides output oracles.

## What to do

1. Execute SDD argv directly through the narrow injected process runner.
2. Revalidate source/project paths and digests before execution and source state
   afterward.
3. After success, verify and record exact owned outputs in one bundle lock entry;
   never use an unchecked wildcard for removal.
4. Integrate install/reinstall/uninstall with per-action checkpointing and the
   existing failure/retry lifecycle.
5. Cover runner failure and unexpected/missing output without dishonest lock
   advancement.

Do not change the SDD source or generalize materializers.

## How to verify

```bash
ruby -Itest test/sdd_materialization_test.rb
make verify
```

## What success looks like

- SDD install, update, and removal converge as one entry.
- Lock ownership contains only verified exact paths.
- Failure/retry behavior is as truthful as ordinary Apply.
