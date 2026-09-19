# Local AI Workbench

This repository is the control plane for local project repositories and agent
skill sources. It versions the registry, reusable profiles, documentation, and
small operator commands; it does not absorb the Git history of its children.

## Layout

```text
~/work/
├── README.md
├── AGENTS.md
├── Makefile
├── bin/work
├── lib/workbench/
├── web/
├── docs/workspace-structure.md
├── profiles/
├── sources.yaml
├── repos/                  # ignored independent project repositories
└── skill-sources/          # ignored independent skill repositories
```

The detailed placement rules live in
[`docs/workspace-structure.md`](docs/workspace-structure.md).

## Two skill workflows

The workbench has separate manager and legacy workflows. Use the manager for
Codex projects that should be reconciled through a local browser UI; use the
legacy CLI only for its existing profile-based `npx skills` flow. They do not
share selection or ownership state, although both can write project-local skill
destinations.

### Local web manager

The manager discovers the registered canonical sources, lets you choose skills
for a direct child project under `repos/`, and applies a reviewed Preview.

```bash
make manager
```

The command prints a URL on `127.0.0.1:7331` with a one-time startup token.
Open that exact URL in a local browser. The token is exchanged for an
HttpOnly, `SameSite=Strict` session cookie and the browser is redirected to the
manager; do not share the token URL. The server accepts only loopback requests
and does not use `npx` or Git. Stop it with Ctrl+C.

The manager requires Ruby's WEBrick library. If it is unavailable, install it
for the Ruby used to run `make manager`:

```bash
gem install webrick
```

The manager saves its desired state and ownership lock separately from the
legacy profile file. Exact project output locations are authoritative in
[`docs/workspace-structure.md`](docs/workspace-structure.md).

### Legacy profile CLI

```text
canonical skill source
    -> sources.yaml gives it a stable name
    -> a profile selects skill names from that source
    -> a project selects profiles in .agent/profile.yaml
    -> work skills apply materializes copies for Codex and Claude
```

This legacy path remains deliberately thin. `npx skills` is its installation
engine; `bin/work skills plan/apply` validates local policy and translates
profiles into installer commands. It is not a browser-manager command.

## Commands

Run `make` to see the command summary.

```bash
make doctor
make profiles
make manager
make skills-plan PROJECT=repos/my-project
make skills-apply PROJECT=repos/my-project
make verify
```

- `doctor` checks YAML, registered source paths, independent Git roots,
  ignored-repository boundaries, and selected skill names.
- `profiles` shows profile selections and every skill exposed by each registered
  source.
- `manager` starts the local Codex web manager described above. It has its own
  desired-state and lock files; it does not read `.agent/profile.yaml`.
- `skills-plan` prints the exact installer commands for a project without
  changing it or using the network.
- `skills-apply` runs those commands from the project. It adds or refreshes the
  selected skills; it does not remove previously installed skills.
- `verify` runs the network-free workbench checks.

`skills-apply` may cause `npx` to download the `skills` CLI on first use and
therefore may require network access. Review `skills-plan` first.

## Select profiles for a legacy CLI project

Create `.agent/profile.yaml` in the consuming project:

```yaml
profiles:
  - base
  - dev
```

Available profiles are:

| Profile | Source | Skills |
|---|---|---|
| `base` | `personal-skills` | Interaction, challenge, and handoff skills intended for most projects |
| `dev` | `personal-skills` | Repository structure, testing, and senior review |
| `planning` | `personal-skills` | Idea stabilization and investigation |
| `sdd` | `sdd` | Every skill exposed by the SDD source |
| `review` | `openrouter-reviewer` | `openrouter-review` |

The authoritative definitions are under [`profiles/`](profiles/), and source
paths are registered in [`sources.yaml`](sources.yaml).

Profiles do not inherit from one another. Select `base` explicitly with the
workflow bundles a project needs:

```yaml
profiles:
  - base
  - dev
  - planning
  - sdd
```

Keeping composition explicit prevents a small change to `base` from silently
altering every other profile. The SDD profile is marked complete, so
`make doctor` fails if the SDD source adds a skill that has not yet been
reviewed and added to the profile.

## Safety defaults

- Run project work and sandboxes against one child repository, not `~/work` or
  `repos/`. Use the root only for workbench maintenance and audits.
- Keep each child under `repos/` and `skill-sources/` as an independent Git
  repository.
- Edit skills only in their canonical source repository.
- Treat global and project agent-skill directories as installed copies.
- Use project-local copied skills when sandbox or remote portability matters.
- Review third-party skills before installing them; skills are executable agent
  guidance and may reference scripts or tools.

## Add or update a skill

General-purpose personal skills belong in:

```text
skill-sources/personal-skills/skills/<skill-name>/SKILL.md
```

A skill owned by a tool stays with that tool:

```text
repos/<tool>/skills/<skill-name>/SKILL.md
```

After editing a canonical source:

1. Run that source repository's targeted validation or eval.
2. Add the skill to the appropriate profile if its selection changed.
3. Run `make doctor` from this repository.
4. Run `make skills-plan PROJECT=repos/<consumer>`.
5. Run `make skills-apply PROJECT=repos/<consumer>` and inspect the resulting
   project changes.
6. Start a fresh agent session before assessing updated trigger behavior.

To remove a skill, use the installer explicitly from the consuming project so
the destructive operation remains visible:

```bash
npx skills remove <skill-name> --agent codex claude-code --yes
```

## Original design note

[`local-work-bench.md`](local-work-bench.md) is the initial exploration that led
to this setup. It is retained as context, not as current operating policy.
