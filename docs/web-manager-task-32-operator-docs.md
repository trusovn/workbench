# Task 32 — Update Operator Docs and the Complete Local Gate

## Depends on

Tasks 01–31 implement the full manager flow.

## What to do

1. Update `README.md` with `make manager`, the tokenized loopback flow, WEBrick
   prerequisite, Ctrl+C stop behavior, and distinction from legacy skills CLI.
2. Update `docs/workspace-structure.md` with manager root code/assets and owned
   project desired/lock/ordinary/SDD output locations.
3. Keep each fact in its authoritative file and link elsewhere instead of
   duplicating policy.
4. Ensure `make verify` runs every stable network-free unit/integration test and
   performs no real child mutation, remote call, dependency install, or Git
   operation.
5. Audit documentation and test wiring only; leave browser acceptance to Task
   33.

## How to verify

```bash
make verify
```

## What success looks like

- Quickstart and placement policy accurately describe the implemented v1.
- The full local gate covers all stable automated tests and passes network-free.
- Legacy and manager workflows are clearly separate.
