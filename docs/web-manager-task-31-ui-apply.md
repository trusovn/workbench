# Task 31 — Implement Apply Results, Failure, and Retry

## Depends on

Task 30 retains a current opaque plan ID.

## What to do

1. Send only the current plan ID to Apply and disable conflicting controls while
   the synchronous request is running.
2. Render completed actions, final status, and the first actionable failure.
3. Refresh catalog/project state after success or partial failure so the next
   Preview starts from honest state.
4. Explain and recover from `409`, `410`, `422`, and `423` without hidden retry.
5. Preserve focus, keyboard operation, and status announcements through Apply,
   failure, refresh, new Preview, and retry.

Do not add force, Save, Git, polling, streaming, logs, drag/drop, or reordering.

## How to verify

```bash
make verify
```

With local-server authorization, exercise successful Apply, removal,
stale/expired rejection, and failure/re-preview/retry in disposable fixtures.

## What success looks like

- Apply is impossible without a current Preview and browser-supplied paths or
  commands never exist.
- UI results match desired YAML, installed content, and lock state.
- Partial failure visibly leads to a truthful refresh and convergent retry.
