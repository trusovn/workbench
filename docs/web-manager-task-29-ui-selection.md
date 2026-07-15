# Task 29 — Implement Accessible Profile and Item Selection

## Depends on

Task 28 supplies the loaded browser draft and catalog shell.

## What to do

1. Render expandable profile groups with checked, unchecked, and indeterminate
   checkbox state over one global ordinary-skill selection.
2. Keep overlapping skill appearances synchronized and show ungrouped items in
   the all-skills/source view.
3. Render SDD as one complete-bundle checkbox with informational disabled child
   skill names.
4. Show selected-item summary and missing/disabled selections clearly.
5. Use semantic controls, labels, predictable focus, and complete keyboard and
   pointer operation.

Do not call Preview or Apply.

## How to verify

```bash
make verify
```

With local-server authorization, exercise group select/clear, partial groups,
overlap, individual refinement, SDD select/clear, and project switching in a
disposable fixture. Confirm no writes.

## What success looks like

- UI selection exactly mirrors the domain profile/flat-selection semantics.
- Every selection is keyboard accessible and safely rendered.
- Browser draft changes alone never mutate project files.
