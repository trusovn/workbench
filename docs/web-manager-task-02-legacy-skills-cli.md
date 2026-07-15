# Task 02 — Characterize the Legacy Skills CLI

## Depends on

Task 01 provides the test harness.

## What to do

1. Characterize `skills plan` and `skills apply`, including exact installer argv,
   source/profile reduction, working directory, output, and failure behavior.
2. Inject or isolate only the process-execution boundary so tests never invoke
   `npx` or the network.
3. Extract shared Ruby loading/validation from `bin/work` only as needed for
   testability. Preserve the thin command interface and all characterized
   behavior.

Do not add manager commands, new schemas, or new source semantics.

## How to verify

```bash
ruby -Itest test/legacy_skills_cli_test.rb
make verify
```

## What success looks like

- Happy paths, argv construction, missing project/profile, unknown profile, and
  installer failure are protected.
- Apply tests use a fake boundary and make no external mutation.
- Existing CLI output and exit behavior remain compatible.
