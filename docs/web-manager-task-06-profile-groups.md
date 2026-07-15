# Task 06 — Model Profiles as UI-Only Groups

## Depends on

Task 05 supplies catalog identities and enabled state.

## What to do

1. Parse root profiles into catalog groups without changing legacy CLI usage of
   their `agents` fields.
2. Reduce group select/clear to one global set of ordinary source/name items;
   derive checked, unchecked, and indeterminate state.
3. Ensure overlapping profiles reference the same global item.
4. Model SDD as the one complete-bundle group: validate `complete: true`, expose
   nested names informationally, and prohibit individual SDD selection.
5. Make a broken profile disable only that group, not valid individual items.

Do not persist a selection or implement browser code.

## How to verify

```bash
ruby -Itest test/profile_groups_test.rb
make verify
```

## What success looks like

- Group state is a pure view over a flat selection.
- Overlap, partial selection, broken groups, and SDD completeness are covered.
- No profile name, provenance, or agent list enters a project selection model.
