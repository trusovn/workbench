# Task 28 — Build the Project and Catalog UI Shell

## Depends on

Task 27 completes the server API.

## What to do

1. Add minimal plain HTML/CSS/JavaScript under `web/` with no framework,
   package manager, or build step.
2. Load and render the project selector, Refresh control/last-refresh state,
   catalog diagnostics, and a searchable all-skills/source view.
3. Load saved project selections into a browser draft without writing.
4. Render all server/source/process strings as text and show failures in an
   announced status region.
5. Keep Preview/Apply controls visibly unavailable for later tasks.

Do not implement profile bulk selection or mutations.

## How to verify

```bash
ruby -Itest test/server_static_assets_test.rb
make verify
```

With local-server authorization, inspect project switching, Refresh, search,
diagnostics, and confirm no project file changes.

## What success looks like

- The replaceable static client uses only `/api/v1`.
- Project/catalog loading and search work by keyboard and pointer.
- Loading/editing this shell performs no filesystem mutation.
