# Task 04 — Discover and Validate Ordinary Skill Packages

## Depends on

Task 03 provides validated ordinary source roots.

## What to do

1. Discover only direct `skills/*/SKILL.md` packages within an ordinary source.
2. Safely parse frontmatter and require non-empty `name` and `description` plus
   Agent Skills name constraints.
3. Derive the install name from validated frontmatter; emit a diagnostic when
   it differs from the source directory name.
4. Reject escaping or unsupported package entries without following links.
5. Return a validated package record or structured diagnostic per candidate.

Do not combine sources, parse profiles, or compute catalog revisions.

## How to verify

```bash
ruby -Itest test/skill_package_test.rb
make verify
```

## What success looks like

- Valid direct packages are discovered completely and deterministically.
- Malformed frontmatter, missing fields, bad names, nested/escaping paths, and
  unsupported entries cannot become installable.
- Directory/name mismatch remains visible and destination naming is explicit.
