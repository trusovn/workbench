# Task 09 — Validate Contained Management Paths

## Depends on

Task 08 returns a trusted real project root.

## What to do

1. Add focused helpers using `lstat` and the real path of the nearest existing
   ancestor for contained existing and nonexistent paths.
2. Validate `.agent`, desired/lock files, ordinary skill destinations, sibling
   staging paths, and exact removal targets.
3. Reject symlinked or escaping management ancestors and unsafe destination
   symlinks without following the final path during removal checks.
4. Prove failures leave adjacent filesystem content unchanged.

Do not hash trees or perform mutations beyond disposable test setup.

## How to verify

```bash
ruby -Itest test/path_containment_test.rb
make verify
```

## What success looks like

- All planned existing/nonexistent management paths have one explicit safety
  decision.
- Traversal and symlink attacks fail before production mutation.
- Containment helpers are narrow and reusable by later domain code.
