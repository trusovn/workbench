# Task 14 — Build the Transport-Independent Preview Result

## Depends on

Task 13 supplies ordinary actions and Task 07 supplies canonical desired YAML.

## What to do

1. Accept a complete validated browser-style draft plus expected catalog and
   project revisions.
2. Reject stale or invalid inputs before planning.
3. Return the canonical `.agent/skills.yaml` diff, ordered exact actions,
   warnings/missing items, and updated revisions as a domain result.
4. Make output deterministic and suitable for later JSON mapping without
   coupling it to HTTP types.

Do not retain plan IDs or mutate files.

## How to verify

```bash
ruby -Itest test/preview_model_test.rb
make verify
```

## What success looks like

- Identical snapshot/draft inputs yield identical Preview output.
- Stale expected revisions and invalid drafts produce no actions or writes.
- YAML diff and action ordering are exact and human-reviewable.
