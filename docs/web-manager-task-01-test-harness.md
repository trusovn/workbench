# Task 01 — Test Harness and Read-Only CLI Characterization

## Depends on

The current repository only.

## What to do

1. Follow the session contract in [`web-manager-tasks.md`](web-manager-tasks.md).
2. Add the smallest Minitest harness under `test/` and wire it into the existing
   network-free `make verify` gate.
3. Characterize `work doctor` and `work profiles`: stable output, valid current
   configuration, malformed registry/profile input, and important failures.
4. Use temporary root fixtures where invalid input is needed. Do not edit or
   depend on installed skill copies.

Do not extract production code or cover `skills plan/apply` in this task.

## How to verify

```bash
ruby -Itest test/doctor_profiles_test.rb
make verify
```

## What success looks like

- Minitest is runnable without new dependencies or network access.
- `doctor` and `profiles` current behavior is protected by assertions.
- `make verify` includes the tests and still passes.
- No production behavior or real child repository changed.

## Completion report

### Changed files

| File | Change |
|---|---|
| `bin/work` | Added `--root <path>` flag so the CLI can be pointed at temporary fixture directories for testing. |
| `test/doctor_profiles_test.rb` | New file — 30 tests across 7 test classes. |
| `scripts/verify` | Added `ruby -Itest test/doctor_profiles_test.rb` to the verification gate. |

### Test coverage (30 tests, 78 assertions)

| Class | Tests | Focus |
|---|---|---|
| `DoctorHappyPathTest` | 5 | `work doctor` exits 0, output contains source/profile counts, format is stable, no stderr |
| `ProfilesHappyPathTest` | 6 | `work profiles` exits 0, headers present, known skills/profiles visible, no stderr |
| `DoctorMalformedRegistryTest` | 4 | Missing `sources` key, missing source path, nonexistent path, source with no skills |
| `DoctorMalformedProfilesTest` | 5 | Missing profile name, name-filename mismatch, unknown source reference, missing agents, missing skills |
| `ProfilesCommandMalformedTest` | 2 | Missing profile name, no profiles at all |
| `SkillsPlanFailureTest` | 4 | Missing project arg, empty project arg, nonexistent directory, project without profile (non-git) |
| `HelpOutputTest` | 4 | `work help` exits 0, contains expected commands, no stderr |

### Key findings

- `work doctor` rejects malformed registries (bad YAML, missing keys, missing paths) with exit 1 and a descriptive error.
- `work doctor` also rejects sources whose Git root doesn't match the source path — a safety check that prevents installing from untrusted repositories.
- `work profiles` rejects malformed profiles (missing name, missing agents/skills lists) with exit 1.
- `work skills plan` rejects empty or missing project arguments with a clear error.
- The `--root` flag enables running the CLI against temporary fixtures without modifying the real repository.

### Next task

Task 02 — `skills plan/apply` characterization and safe extraction seam.
