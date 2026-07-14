# Workbench agent instructions

## Purpose

This root repository owns local workbench policy, reusable profiles, source
registration, and the thin `work` command. It does not own child project or
skill-source content.

## Local authority

- `README.md` is the human quickstart.
- `docs/workspace-structure.md` defines boundaries and placement.
- `sources.yaml` maps logical source names to local repositories.
- `profiles/*.yaml` defines reusable skill selections.

Keep each fact in one authoritative place and link to it elsewhere.

## Repository boundaries

- Change workbench policy, profiles, docs, and commands only in this root.
- Change skill implementations only in their repository under
  `skill-sources/`.
- Change project code only in its repository under `repos/`.
- Run project tasks and sandboxes against one child repository, never this root
  or `repos/`. Root-scoped agents may maintain or audit the workbench itself.
- Do not move, delete, or bulk-copy child repositories without explicit user
  approval.

## Change rules

- Prefer the smallest change that advances the current workflow.
- Before adding a profile entry, verify that its source exists in
  `sources.yaml` and the selected name matches `SKILL.md` frontmatter.
- Treat installed skills under global or project agent directories as
  distributed copies, not editable sources.
- `work skills apply` is additive. Do not add automatic pruning without an
  explicit design and user approval.
- Do not commit, push, install network dependencies, or start a sandbox unless
  the user authorizes it.

## Verification

Run the narrow local gate first:

```bash
make verify
```

`make skills-apply` is networked and mutating; it is not part of verification.
