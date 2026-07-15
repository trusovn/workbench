# Task 13 — Plan Ordinary-Skill Reconciliation

## Depends on

Task 12 provides a complete read-only snapshot.

## What to do

1. Implement the ordinary-skill reconciliation table from the plan as a pure
   planner over desired items, canonical packages, destinations, and lock.
2. Produce exact `add`, `update`, `remove`, and `unchanged` actions.
3. Treat selected untracked/edited content as replaceable; record ownership for
   equal untracked content.
4. Plan exact removal only for deselected locked paths and lock cleanup for an
   already absent owned path.
5. Ignore every unselected unlocked path.

Do not produce YAML diffs or write/copy/remove anything.

## How to verify

```bash
ruby -Itest test/ordinary_planner_test.rb
make verify
```

## What success looks like

- Every row of the plan's reconciliation table has a direct test.
- Each action names its exact item/source/destination and reason.
- Unselected unlocked content never receives an action.
