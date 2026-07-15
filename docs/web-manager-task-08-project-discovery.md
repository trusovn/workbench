# Task 08 — Discover Direct Child Projects

## Depends on

Task 07 establishes which per-project files the manager will later use.

## What to do

1. Discover projects as real, non-symlink direct child directories of `repos/`.
2. Use each direct child basename as its sole project ID.
3. Require resolved containment under the real `repos/` root.
4. Resolve requested IDs through a freshly discovered list; never accept an
   arbitrary path from a caller.
5. Do not inspect Git repositories, status, or ignore rules.

Do not validate nested management paths in this task.

## How to verify

```bash
ruby -Itest test/project_discovery_test.rb
make verify
```

## What success looks like

- Only contained direct real directories are returned.
- Symlinks, traversal IDs, nested paths, files, and stale IDs are rejected.
- Tests prove no Git command is needed or invoked.
