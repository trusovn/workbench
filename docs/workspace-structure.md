# Workspace structure and placement

Status verified: 2026-09-19

## Physical layout

```text
~/work/                       # workbench Git repository
├── AGENTS.md
├── README.md
├── Makefile
├── bin/work                  # thin human-invoked command
├── lib/workbench/            # manager backend and domain code
├── web/                      # manager browser assets
├── scripts/verify            # local network-free verification gate
├── docs/
├── profiles/                 # reusable skill selections
├── sources.yaml              # logical source registry
├── repos/                    # ignored independent project repositories
│   └── openrouter-reviewer/
│       └── skills/openrouter-review/SKILL.md
└── skill-sources/            # ignored independent skill repositories
    ├── personal-skills/
    │   └── skills/<skill-name>/SKILL.md
    └── sdd/
        └── skills/<skill-name>/SKILL.md
```

The root repository versions only workbench control files. Every child under
`repos/` and `skill-sources/` retains its own Git history and is excluded by the
root `.gitignore`.

## Ownership and placement

| Artifact | Canonical location | Notes |
|---|---|---|
| Operator quickstart | `README.md` | Commands and common skill workflow. |
| Workspace placement policy | `docs/workspace-structure.md` | This document. |
| Manager backend and domain code | `lib/workbench/` | Root-owned Ruby implementation for `make manager`. |
| Manager browser assets | `web/` | Root-owned static HTML, CSS, and JavaScript served by the manager. |
| Product or project code | `repos/<project>/` | One independent Git repository per project. |
| General-purpose personal skill | `skill-sources/personal-skills/skills/<skill>/` | The directory containing `SKILL.md` is the source package. |
| SDD skill | `skill-sources/sdd/skills/<skill>/` | SDD owns its release and test conventions. |
| Tool-owned skill | `repos/<tool>/skills/<skill>/` | Keep it beside the tool whose contract it wraps. |
| Reusable skill selection | `profiles/<profile>.yaml` | Uses source names and skill frontmatter names. |
| Logical skill source | `sources.yaml` | Maps a stable name to a root-relative child repository. |
| Legacy project profile selection | `repos/<project>/.agent/profile.yaml` | Used only by `work skills plan/apply`; commit it with the consuming project when portability is wanted. |
| Manager desired state | `repos/<project>/.agent/skills.yaml` | Flat manager selection; independent of the legacy profile selection. |
| Manager applied-state lock | `repos/<project>/.agent/skills-lock.yaml` | Manager ownership, source state, and recovery checkpoints. |
| Manager-installed ordinary skill | `repos/<project>/.agents/skills/<skill>/` | Copy managed from its registered canonical source. |
| Manager-installed SDD bundle | `repos/<project>/.agents/skills/sdd/` | SDD installer output containing its `skills/` and `agents/` trees. |
| Manager-installed SDD agent | `repos/<project>/.codex/agents/sdd-*.toml` | SDD installer output owned with the bundle. |
| Human-invoked wrapper | `bin/work` | Validates and translates profiles; `npx skills` installs. |
| Installed skill copy | Agent- or project-specific skill directory | Distributed consumer; do not edit as source. |

Do not create empty category directories. Add a directory when its first real
file needs that placement.

## Legacy skill source and distribution

Source repositories own skill content, references, scripts, fixtures, and
evals. This root owns only source registration, selection, and distribution
policy.

```text
skill source repository
        -> profile selects exact skill names
        -> project selects profile names
        -> work skills apply invokes the installer
        -> Codex or Claude reads project-local copies
```

Edit at the source, validate there, and redistribute. External symlinks are
acceptable for local experiments but are not the portable default because they
may not resolve inside a sandbox or remote checkout.

The manager is a separate Codex-only distribution path. Its operator flow and
loopback authentication are documented in [`README.md`](../README.md); the
manager-owned project outputs are listed above.

## Profile contract

A reusable profile declares:

- a unique `name` matching its filename;
- supported `agents` using `skills` CLI identifiers;
- one or more registered `source` names;
- exact skill frontmatter names under `include`.

A selection may set `complete: true` when it intentionally contains the
source's entire catalog. `make doctor` then detects newly added but unreviewed
skills. Profiles do not inherit; projects compose them explicitly.

A consuming project selects profiles without repeating their contents:

```yaml
profiles:
  - base
  - sdd
```

## Boundaries and constraints

- Use the root as an agent target only for workbench maintenance or audits. Run
  project tasks and sandboxes against one child project repository.
- `work skills apply` copies selected skills and does not prune unselected
  installed skills.
- `make verify` is local and network-free.
- `make skills-apply` may download the `skills` CLI and writes into the selected
  project.
- Sandbox templates and network policy belong here only after a concrete
  project requires them.
