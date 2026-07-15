# Task 25 — Expose the Versioned Read API

## Depends on

Tasks 23–24 provide authenticated hardened routing; domain reads are complete.

## What to do

1. Implement `GET /api/v1/catalog` with a fresh scan, groups, diagnostics, and
   catalog revision.
2. Implement `GET /api/v1/projects` using direct contained discovery.
3. Implement `GET /api/v1/projects/:id` with saved/missing selections,
   lock-backed installed state, diagnostics, and project revision.
4. Map domain results to deterministic JSON and stable error codes; use `404`
   for unknown/freshly absent project IDs.
5. Keep route handlers thin and read-only.

Do not add Preview/Apply or plan retention.

## How to verify

```bash
ruby -Itest test/server_read_api_test.rb
make verify
```

## What success looks like

- All three routes return the planned versioned data and rescan where required.
- Unknown/traversal IDs fail without arbitrary path resolution.
- Auth/security headers remain enforced and requests make no writes.
