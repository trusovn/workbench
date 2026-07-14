> **Status:** Original design exploration. The current structure and commands
> are documented in [`README.md`](README.md); where they differ, the README is
> authoritative.

Yes. Your idea is sound, but I would organize it as a small “workbench” assembled from existing tools—not build a new agent platform.

**Challenge**

- Upside: one canonical source for each skill, explicit per-repo skill selection, interchangeable agent providers, and isolated execution.
- Main risk: coupling skills to Docker images. Every skill edit would then require rebuilding environments.
- Security trap: sandboxing the entire `/Users/mtrusov/repo` folder exposes all nine repositories to one agent. Sandbox one Git repository at a time.
- Portability trap: host-global skills and symlinks outside the repository generally won’t appear inside a sandbox.
- Recommendation: separate skill distribution, project policy, provider selection, and execution isolation.

## Proposed system

```text
~/work/
├── repos/
│   ├── agent-interface/
│   ├── job-search/
│   └── ...
│
├── skill-sources/
│   ├── personal-skills/       # your general-purpose skills
│   └── sdd/                   # your maintained SDD fork
│
└── workbench/                 # lightweight control repository
    ├── profiles/
    │   ├── base.yaml
    │   ├── sdd.yaml
    │   └── review.yaml
    ├── sandbox/
    │   └── policy/
    └── bin/
        └── work
```

Each project gets only a tiny declarative file:

```yaml
# .agent/profile.yaml
profiles:
  - base
  - sdd

agents:
  - codex
  - claude

skills:
  - source: personal-skills
    include:
      - idea-challenger
      - testing-discipline
  - source: sdd
    include:
      - sdd-specify
      - sdd-design
      - sdd-implement
```

The central `work` command eventually needs only a few operations:

```text
work skills sync       # materialize selected skills for this repo
work run codex         # start Codex in its repo sandbox
work run claude        # same environment, different agent
work doctor            # report missing/broken/outdated skills
```

That wrapper should remain small. It is policy glue, not a new orchestration product.

## Existing pieces already cover most of this

### Skill management

The Agent Skills format has become a cross-agent standard. Vercel’s open-source `skills` CLI currently supports Codex, Claude Code, Cursor, OpenCode, and many others. It can:

- install only named skills;
- target selected agents;
- use global or project scope;
- consume local directories, GitHub/GitLab repositories, or Git URLs;
- use a canonical copy with provider-specific symlinks;
- list, remove, and update installed skills.

For example:

```bash
npx skills add ../sdd \
  --skill sdd-specify \
  --skill sdd-design \
  --skill sdd-implement \
  --agent codex \
  --agent claude-code
```

See the [official `skills` CLI repository and command reference](https://github.com/vercel-labs/skills).

I would use that as the installation engine. Your workbench would add only the missing concept: named profiles and a per-repository manifest.

### Sandbox execution

Docker now has a dedicated standalone `sbx` CLI for AI coding agents. It supports Codex, Claude Code, Gemini, Copilot, Cursor, OpenCode, and others. Each sandbox receives a microVM, separate filesystem, network policy, and private Docker daemon. That is materially stronger than merely putting an agent in a regular container. [Docker Sandboxes overview](https://docs.docker.com/ai/sandboxes/) and [security model](https://docs.docker.com/ai/sandboxes/security/).

You already have a suitable local setup:

```text
sbx v0.35.0
macOS arm64
Codex installed
Claude installed
Docker installed
```

The basic workflow can therefore already be:

```bash
cd ~/work/repos/agent-interface
sbx run codex
```

For more autonomous or higher-risk work:

```bash
sbx run --clone codex
```

Clone mode mounts the host checkout read-only and gives the agent a private Git clone. Direct mode edits your actual working tree. Docker documents both workflows in its [sandbox usage guide](https://docs.docker.com/ai/sandboxes/usage/).

## Skill update policy

Use three distinct scopes:

| Skill kind | Ownership | Distribution |
|---|---|---|
| Needed everywhere | `personal-skills` | Global installation on host |
| Needed only in selected projects | Original skill source repo | Project profile |
| Project-specific behavior | Project repository | Committed under `.agents/skills/` or equivalent |

For your SDD fork:

1. Keep `sdd` as the canonical source. Do not maintain a second copied version in the workbench.
2. Give stable skill sets releases or tags.
3. Project profiles reference the selected SDD skills.
4. `work skills sync` updates every consumer or just the current repository.
5. For experimental SDD work, allow a local-development override pointing directly to the sibling `sdd` checkout.

This avoids editing generated copies and wondering which version is authoritative.

For reproducible repositories, materialize or copy selected skills inside the project rather than relying on links to `~/work/skill-sources`. External symlinks can break inside isolated or remote environments.

## Sandbox guardrails

I would make these defaults:

- One repository per sandbox—not the parent containing every repository.
- `--clone` for autonomous tasks; direct mode only when immediate working-tree edits are useful.
- Never mount the host Docker socket.
- Keep network access deny-by-default and allow only registries, source hosts, and model providers actually required.
- Supply credentials through sandbox secret/proxy facilities; do not mount `~/.ssh`, the entire home directory, or general `.env` collections.
- Put language runtimes and heavy packages in a reusable sandbox template.
- Install selected skills at startup or copy them into the sandbox; don’t bake frequently changing skills into the image.
- Treat downloaded skills as executable supply-chain inputs and review version changes.

Docker’s templates are appropriate for stable toolchains. Its declarative kits could eventually distribute configuration and skills, but they are currently marked Early Access/experimental, so I would not build your source-of-truth workflow around them yet. [Docker sandbox customization](https://docs.docker.com/ai/sandboxes/customize/).

## What I would avoid

- Git submodules in every consuming repository: reproducible, but high update and housekeeping friction.
- Copying the complete SDD skill collection everywhere: creates drift and unnecessary context.
- One huge global skill directory: convenient initially, but makes triggering noisier and hides project dependencies.
- A single permanent Docker container containing every repo: weakens isolation and accumulates state.
- Dev Containers as the security boundary: useful for reproducible developer tooling, but not equivalent to a microVM sandbox for an autonomous agent.
- Building a full custom skill manager immediately: `npx skills` already provides most mechanics.

## Suggested rollout

1. Move repos and canonical skill sources into a clear folder convention.
2. Pilot `sbx run --clone codex` and `sbx run --clone claude` on one low-risk repository.
3. Use `npx skills` manually to prove selective project installation.
4. Define two profiles only: `base` and `sdd`.
5. Once the workflow is stable, implement the small `work` wrapper and `.agent/profile.yaml`.
6. Add `doctor` and bulk-update behavior only after real friction demonstrates the need.

That pilot is the reversible version of the idea. It tests provider compatibility, skill visibility inside the sandbox, filesystem performance, network policy, and update ergonomics before you invest in custom tooling.

Verification performed: I mapped the local workspace, confirmed nine independent Git repositories plus the SDD skill source, checked the current official tool capabilities, and verified that Docker `sbx` v0.35.0 and both Codex and Claude are installed. No files were changed.
