# Task 20 — Plan SDD and Construct Installer Argv

## Depends on

Task 19 proves the exact local installer contract.

## What to do

1. Add the one enumerated `sdd-installer` adapter type; do not create a general
   plugin framework.
2. Extend the planner/Preview model so SDD is one add/update/remove/unchanged
   bundle using its complete source digest.
3. Construct server-owned install/reinstall/uninstall argv exactly from the
   proven contract and never from YAML or browser input.
4. Validate that only `source: sdd, name: sdd` can reach this adapter.

Do not execute the installer or update bundle lock ownership yet.

## How to verify

```bash
ruby -Itest test/sdd_planner_test.rb
make verify
```

## What success looks like

- SDD appears as exactly one deterministic Preview action.
- Install/update share the expected argv; remove adds only the proven uninstall
  option.
- No individual SDD skill or arbitrary command path exists.
