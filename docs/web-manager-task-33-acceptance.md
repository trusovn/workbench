# Task 33 — Run Browser Acceptance and Audit the Plan

## Depends on

Tasks 01–32 are complete and `make verify` passes. This task requires explicit
authorization to start the local manager and browser; ask if launching this task
did not grant it.

## What to do

1. Start the manager once and reuse its printed loopback URL.
2. Against disposable projects only, complete the keyboard-first flow: Refresh,
   choose project, bulk-select a profile, refine ordinary items, select SDD,
   Preview, Apply, inspect, deselect, Preview, remove, and inspect again.
3. Exercise stale Preview rejection and a controlled failure/retry path.
4. Verify selected untracked/edited content is replaced, deselected owned
   content is removed, and every unselected unlocked path is unchanged.
5. Stop the manager and audit every acceptance criterion, risk-table row, known
   implementation check, and guardrail in `web-manager-plan.md` against named
   automated or smoke evidence.
6. Fix only a narrow in-scope acceptance defect that fits this session; report a
   larger gap as a new task rather than compacting context or expanding v1.

## How to verify

```bash
make verify
```

Record the smoke scenarios/results and the plan-to-evidence audit in the final
handoff. Use no live request, download, package install, Git mutation, or real
consuming project.

## What success looks like

- The complete browser flow passes by keyboard against disposable state.
- Filesystem actions, desired YAML, lock state, and UI results agree.
- Every plan acceptance/risk item maps to passing evidence or an explicit new
  narrowly scoped blocker task.
- The manager is stopped and the final network-free gate passes.
