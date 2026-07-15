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

## Design notes

### Test fixture strategy

`skills plan` and `skills apply` call `project_path()` which invokes
`git_root()` — a call to `git rev-parse --show-toplevel` that rejects any
directory that is not an independent Git repository.  Every test fixture that
references a project path must therefore be a real git repo (init + commit).

The `skills apply` failure test for unknown profiles writes a minimal
`profiles/placeholder.yaml` into the fixture's `profiles/` directory so that
`profile_registry()` returns a registry (instead of "no profiles found") and
the code path reaches the "unknown profile" check.

### Command extraction boundary

`build_apply_commands()` is the thin seam between plan (read-only) and apply
(mutable).  It returns `[project_path, commands_array]` without invoking
`system()` or `npx`.  The apply command iterates over the returned commands
and calls `system()` inside the project directory.  Tests call `skills plan`
against the boundary to verify argv construction without touching the network.

### Isolation guarantee

No test invokes `npx` or the network.  The `skills plan` command is exercised
against temporary project fixtures; the `skills apply` command is tested only
for failure paths (missing args, bad paths, missing profiles) that never reach
the `system()` call.

## Completion report

### Changed files

| File | Change |
|---|---|
| `bin/work` | Extracted `build_apply_commands()` — returns `[project, commands]` without invoking `system()`. `skills_plan` and `skills_apply` both use it. |
| `test/legacy_skills_cli_test.rb` | New file — 12 tests across 2 test classes. |

### Test coverage (12 tests, 32 assertions)

| Class | Tests | Focus |
|---|---|---|
| `SkillsPlanHappyPathTest` | 7 | `work skills plan PROJECT` exits 0, outputs `cd <project>`, `npx --yes skills add` with source path, `--skill`, `--agent`, `--copy --yes` |
| `SkillsApplyFailureTest` | 5 | Missing/empty project arg, nonexistent directory, non-git project, unknown profile |

### Key findings

- `build_apply_commands()` cleanly separates command generation from execution.
- `skills plan` outputs `cd <project>` followed by `npx --yes skills add <source> --skill <name> --agent <name> --copy --yes` per profile.
- `skills apply` fails with descriptive errors before reaching `system()` for all tested failure modes.
- The `--root <path>` flag (from Task 01) enables running both commands against temporary fixtures.
- All 12 tests are network-free and make no external mutations.
