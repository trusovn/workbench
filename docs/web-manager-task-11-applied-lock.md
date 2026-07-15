# Task 11 — Define the Minimal Applied-State Lock

## Depends on

Task 10 supplies versioned digests and Task 09 supplies safe lock paths.

## What to do

1. Strictly parse and deterministically serialize `.agent/skills-lock.yaml`.
2. Include only schema/manifest versions, entry kind, source/name,
   source-relative package or installer path, exact owned project-relative
   paths, last applied source digest, and stable installed digest where valid.
3. Validate ordinary versus bundle entry shapes and reject unknown/absolute/
   escaping paths or fields.
4. Implement same-directory temporary-file plus rename atomic writing.
5. Treat an invalid lock as Apply-blocking; never infer ownership from content.

Do not plan or execute actions.

## How to verify

```bash
ruby -Itest test/applied_lock_test.rb
make verify
```

## What success looks like

- Valid lock state round-trips canonically and atomically.
- Absolute paths, Git state, local history, profile provenance, agents, and
  secrets cannot enter the schema.
- A malformed lock cannot authorize removal.
