# Task 15 — Stage and Install Ordinary Skills

## Depends on

Tasks 09–10 provide containment and digest verification; Task 13 defines
add/update intent.

## What to do

1. Implement only ordinary `add` and `update` materialization.
2. Revalidate source/destination, copy the complete source package to a sibling
   temporary directory, and verify its manifest.
3. Remove only the exact existing destination when updating, rename the staged
   directory into place, and verify the installed digest.
4. Clean task-created staging content on handled failures without touching
   unrelated paths.
5. Return a verified result suitable for later lock checkpointing; do not write
   the lock here.

Do not implement removal, action sequencing, or SDD.

## How to verify

```bash
ruby -Itest test/ordinary_install_test.rb
make verify
```

## What success looks like

- Absent and different destinations become exact canonical copies.
- Unsupported/escaping/source-changing input fails safely.
- Only the named destination and task-owned staging path can change.
