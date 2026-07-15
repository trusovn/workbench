# Task 30 — Implement the Preview Experience

## Depends on

Task 29 provides a complete editable draft.

## What to do

1. Send the complete draft and current revisions to Preview.
2. Render the canonical project YAML diff and exact ordered filesystem actions,
   including add/update/remove/unchanged, installed state, warnings, and
   actionable validation errors.
3. Retain the returned opaque plan ID only in browser memory.
4. Invalidate the displayed plan whenever project, draft, or refreshed catalog
   state changes.
5. Enable Apply only while the displayed Preview remains current.

Do not call Apply or add background refresh/polling.

## How to verify

```bash
make verify
```

With local-server authorization, Preview add/update/remove/unchanged and invalid
draft cases in a disposable project; confirm Preview causes no write.

## What success looks like

- The displayed YAML/actions exactly match the API result.
- Any relevant browser-state change visibly invalidates Apply eligibility.
- Validation/stale errors are announced and leave the project untouched.
