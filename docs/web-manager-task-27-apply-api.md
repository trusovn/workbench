# Task 27 — Expose Synchronous Apply with Stale Checks

## Depends on

Task 26 retains valid Preview plans; Tasks 17–21 provide Apply behavior.

## What to do

1. Implement `POST /api/v1/projects/:id/apply` accepting only the opaque plan ID.
2. Recompute catalog, desired state, source, lock, and destination inputs before
   any write; map any change to `409` and expiration to `410`.
3. Serialize Apply per project and return `423` when one is already active.
4. Execute synchronously, consume/invalidate the plan as designed, and return
   completed actions, final status, and the first failure.
5. Preserve immediate per-mutation precondition checks because external
   processes do not share the mutex.

Do not add polling, jobs, events, retained logs, or a Save endpoint.

## How to verify

```bash
ruby -Itest test/server_apply_api_test.rb
make verify
```

## What success looks like

- Source, destination, selection, configuration, or lock changes reject Apply
  with no write.
- Concurrent Apply, expiry, invalid plan/session/project, and partial failure
  have the planned responses.
- The HTTP API now contains exactly the routes in the plan.
