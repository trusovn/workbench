# Task 26 — Expose Preview and Retain Opaque Plans

## Depends on

Task 25 establishes JSON mapping; Task 14 provides the Preview domain result.

## What to do

1. Implement `POST /api/v1/projects/:id/preview` behind the mutation request
   guard.
2. Accept only a complete draft selection plus expected catalog/project
   revisions and map validation/staleness to `422`/`409`.
3. Return canonical YAML diff, actions, warnings, updated revisions, and a
   cryptographically opaque plan ID.
4. Store plans in memory as short-lived, authenticated-session-bound and
   project-bound records. Server restart must invalidate all plans.
5. Return `410` for expired plans through a small tested plan-store API.

Do not implement Apply or write configuration.

## How to verify

```bash
ruby -Itest test/server_preview_api_test.rb
make verify
```

## What success looks like

- Only valid current drafts create plan IDs.
- IDs cannot be used across session/project boundaries and expire predictably.
- Preview remains read-only and returns exact domain output.
