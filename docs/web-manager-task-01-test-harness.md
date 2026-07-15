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
