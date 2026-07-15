# Task 19 — Prove the Checked-Out SDD Installer Contract

## Depends on

Ordinary Apply is complete. The registered SDD source is available locally.

## What to do

1. Inspect, but do not edit, the SDD repository's `install.sh` interface.
2. Add one network-free compatibility test invoking the installer directly,
   without a shell, against a disposable prefix.
3. Prove install, reinstall, uninstall, failure cleanup, exact output paths, and
   generated Codex agent names.
4. Prove the SDD source digest covers `install.sh`, `skills/`, and `agents/`.
5. If observed behavior contradicts the plan, stop and report the mismatch
   rather than editing SDD or guessing an adapter contract.

Do not implement the manager adapter.

## How to verify

```bash
ruby -Itest test/sdd_installer_compatibility_test.rb
make verify
```

## What success looks like

- The local installer contract and cleanup behavior are executable evidence.
- Tests use only a disposable prefix, no network, shell string, or real project.
- The canonical SDD repository remains unchanged.
