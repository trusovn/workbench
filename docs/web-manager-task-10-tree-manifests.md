# Task 10 — Compute Deterministic Tree Manifests

## Depends on

Task 09 provides safe contained path inspection.

## What to do

1. Define an explicit manifest version and hash algorithm.
2. Hash deterministic relative paths, entry types, executable bits, link
   targets, and file contents without following links.
3. Reject sockets, devices, FIFOs, escaping links, and unsupported entry types.
4. Provide the stable tree digest primitive needed for sources, staged copies,
   destinations, and SDD bundle inputs.

Do not define lock entries or reconciliation actions.

## How to verify

```bash
ruby -Itest test/tree_manifest_test.rb
make verify
```

## What success looks like

- Equal trees produce equal manifests regardless of traversal order.
- Each relevant path/content/mode/type/link change changes the digest.
- Unsupported or escaping entries fail without being followed.
