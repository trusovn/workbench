# Web Manager Implementation Plan

Generated: 2026-07-15, Europe/Lisbon
Workspace: `/Users/mtrusov/work`
Status: Product decisions resolved; implementation has not started.

## Goal

Add an on-demand local web manager that copies skills from canonical parent
sources into direct child projects.

Version 1 is intentionally one-way:

```text
registered canonical sources
        -> discovered skills and UI profile groups
        -> explicit project selection
        -> Preview
        -> Apply
        -> project-local Codex copies
```

The manager supports three outcomes:

1. install a newly selected skill or bundle;
2. remove a previously manager-owned skill or bundle that is no longer selected;
3. replace an installed skill or bundle with the current canonical source
   content.

Canonical source content always wins at a selected destination. Project-local
skill content is never a source, is never synced back, and does not create a
conflict. Unrelated project-local skills remain untouched.

## Product decisions

- Run the manager on demand with `make manager`; stop it with Ctrl+C.
- Use a Ruby backend and plain HTML/CSS/JavaScript client.
- Bind only to Codex project locations in v1.
- Copy ordinary skills directly to `.agents/skills/<skill-name>`.
- Use SDD's local installer for the complete SDD bundle.
- Do not use `npx skills` from the web manager.
- Discover skills dynamically inside registered canonical source roots.
- Keep `sources.yaml` as the explicit trust registry for source repositories.
  It registers roots, not individual skills.
- Treat root profiles as UI-only groups. Selecting a profile is a bulk UI
  action over its child skills; profile names are not saved in projects.
- Persist a flat set of selected ordinary skills, plus the SDD bundle exception.
- Combine configuration persistence and filesystem synchronization into one
  Preview/Apply flow. There is no separate Save action.
- Replace an existing selected destination even when it is untracked by the
  manager or was edited locally.
- Use a small lockfile only for manager ownership, source state, and
  partial-failure recovery.
- Refresh on page load, explicit Refresh, Preview, and Apply. Do not poll.
- Execute Apply synchronously. Do not add background jobs, server-sent events,
  or retained operation logs.
- Perform no Git operations. Do not inspect status or ignore rules, run
  `git add`, edit `.gitignore`, or decide which generated files are committed.
- Treat WEBrick as a documented local prerequisite and fail clearly when it is
  unavailable.

## Scope boundaries

### In scope

- direct, contained project discovery under `repos/`;
- canonical source and skill discovery;
- UI profile grouping and bulk selection;
- individual ordinary-skill selection;
- complete SDD bundle selection;
- project selection persistence;
- Preview with exact add, update, remove, and unchanged actions;
- synchronous Apply with per-action lock checkpointing;
- loopback authentication and filesystem containment;
- network-free tests and a short browser acceptance smoke.

### Out of scope

- discovering or importing skills from consuming projects;
- editing, creating, copying, or registering canonical sources from the UI;
- editing or creating root profiles from the UI;
- persisting profile membership in a project;
- installing individual SDD skills;
- agents other than Codex;
- adapter links or shared multi-agent directories;
- Git status, ignore checks, migration, staging, commits, or other Git behavior;
- local-edit conflict detection, adoption, merge, rollback, or force approvals;
- marketplace browsing or remote source installation;
- frontend frameworks, databases, daemons, remote binding, or arbitrary commands;
- background Apply, progress streaming, and polling.

## Current workspace contract

- The root repository owns `sources.yaml`, `profiles/*.yaml`, policy,
  documentation, and the thin `work` command.
- Canonical skill sources are independent repositories. Consuming projects are
  also independent repositories, but the manager does not use Git to discover
  or operate on either.
- `sources.yaml` currently registers:
  - `personal-skills`, a general-purpose collection;
  - `sdd`, a bundle with its own installer;
  - `openrouter-reviewer`, a tool repository that owns the
    `openrouter-review` skill.
- Ordinary source repositories expose direct packages at
  `skills/<source-directory>/SKILL.md`.
- SDD owns `install.sh`, `skills/`, and `agents/` as one installable bundle.
- Existing root profile files remain useful as catalog groups. Their current
  `agents` fields remain for legacy CLI compatibility but have no web-manager
  meaning.
- Existing `work doctor`, `work profiles`, and legacy
  `work skills plan/apply` behavior remains unchanged in v1.

## Canonical source discovery

### Source registry

`sources.yaml` remains the trust boundary for source repositories. Adding a
skill to an already registered source does not require editing `sources.yaml`.
Adding an entirely new source repository does.

The manager rescans registered roots on page load, Refresh, Preview, and Apply.
For ordinary sources it discovers every direct
`skills/*/SKILL.md` package. Adding:

```text
skill-sources/personal-skills/skills/<skill-name>/SKILL.md
```

makes the skill available on the next scan.

Materialization policy is server-owned. Ordinary sources use the default
`copy` materializer. The SDD entry gains one enumerated materializer ID, for
example:

```yaml
sources:
  personal-skills:
    path: skill-sources/personal-skills
    kind: skill-collection
  sdd:
    path: skill-sources/sdd
    kind: skill-collection
    materializer: sdd-installer
  openrouter-reviewer:
    path: repos/openrouter-reviewer
    kind: tool-repository
```

Only known materializer IDs are accepted. YAML never contains commands or
arbitrary arguments.

`openrouter-review` stays canonically owned by the
`openrouter-reviewer` repository because it is packaged, documented, and
tested with that CLI. The manager may copy it into any consuming project because
the repository is an explicitly registered canonical source.

### Skill validation

A discovered ordinary skill must have:

- a parseable `SKILL.md` YAML frontmatter block;
- a non-empty `name`;
- a non-empty `description`;
- a contained source package directory;
- no unsupported or escaping filesystem entries.

Validate Agent Skills name constraints. Surface a diagnostic when the source
directory and frontmatter name differ. The installed directory is derived from
the validated frontmatter name, not silently from the source directory.

Reject a project selection when two sources would install the same skill name to
the flat `.agents/skills` namespace. Catalog validation failures are displayed
without crashing the server. A broken source disables selections that depend on
that source. A broken profile disables only that UI group; it does not prevent
valid individual skill selections from being previewed or applied.

### Canonical skill creation workflow

The manager distributes skills; it does not author them. To add a
general-purpose canonical skill:

1. create or copy its complete package under
   `skill-sources/personal-skills/skills/<skill-name>/`;
2. validate it in that source repository;
3. optionally add it to one or more `profiles/*.yaml` UI groups;
4. Refresh the manager and select it for projects.

New source-repository registration stays a deliberate manual edit to
`sources.yaml` because registration grants executable agent guidance access to
consuming projects.

## Profiles as UI groups

Profiles have no reconciliation or persistence semantics in the web manager.
They organize the catalog and provide bulk selection only.

- Render each profile as an expandable group.
- Render its checkbox as checked when all selectable members are selected,
  unchecked when none are selected, and indeterminate when only some are
  selected.
- Checking a profile selects all of its members.
- Clearing a profile clears all of its members from the global selection.
- A skill appearing in multiple profiles represents the same global selection;
  toggling it is reflected everywhere.
- Show skills not present in a profile in an all-skills/source view.
- Do not save profile names or profile provenance.
- A later profile edit changes the UI grouping only. It does not change an
  existing project's saved skill selection.

The SDD profile is the sole bundle exception. Show its nested skill names for
information, but disable individual SDD selection. Its group checkbox selects or
clears the complete SDD bundle.

Continue validating `complete: true` on the SDD profile so a newly added SDD
skill cannot be omitted from the displayed bundle membership.

## Project discovery

Projects are direct child directories of `repos/`.

- Use the direct child basename as the project ID.
- Include only real, non-symlink directories.
- Resolve the root and nearest existing ancestors and require containment under
  `repos/`.
- Do not require a Git repository and do not execute Git commands.
- Never accept an arbitrary project path from HTTP.

## Project desired state

The web manager owns `.agent/skills.yaml` in each consuming project. It does
not use the legacy `.agent/profile.yaml`.

Example:

```yaml
version: 1
skills:
  - source: openrouter-reviewer
    name: openrouter-review
  - source: personal-skills
    name: idea-brief
bundles:
  - source: sdd
    name: sdd
```

Rules:

- Parse with safe YAML loading, aliases disabled, and
  mappings/sequences/scalars only.
- Require `version: 1`; reject unknown versions and keys.
- `skills` and `bundles` are unique source/name pairs and may be empty.
- Ordinary skills appear only in `skills`.
- Only declared bundle materializers may appear in `bundles`.
- SDD is selected only as `source: sdd, name: sdd`.
- Reject unknown sources, skills, bundles, and cross-source destination-name
  collisions.
- Show safely parsed saved references that no longer exist as missing items so
  the operator can remove them in a valid new draft; never reinstall a missing
  canonical item from a project copy.
- Sort entries deterministically by source and name.
- The manager owns the complete document and does not preserve comments or
  formatting.
- Write atomically through a same-directory temporary file and rename.
- Create `.agent` only after validating its nearest existing ancestor and
  reject symlinked or escaping management ancestors.

The browser holds an unsaved draft until Preview. Apply writes the exact
previewed desired state before starting materialization. If a later action
fails, the desired state remains saved and a retry continues toward it.

## Applied-state lock

Write `.agent/skills-lock.yaml`. The user may commit or ignore it; the manager
has no Git policy.

The lock contains only what is needed to identify manager-owned destinations and
recover from partial Apply:

- schema version;
- hash algorithm and manifest version;
- entry kind: ordinary skill or bundle;
- source and item name;
- source-relative package or installer path;
- exact project-relative paths owned by the entry;
- last successfully applied source digest;
- last verified installed digest when the materializer has a stable copied tree.

Do not store absolute paths, Git state, local-edit history, profile provenance,
agent selections, or secrets.

Use deterministic tree manifests over relative paths, entry types, executable
bits, link targets, and file contents. Do not follow links while hashing.
Reject sockets, devices, FIFOs, escaping links, and other unsupported entries.

Checkpoint the lock atomically after every verified action. A failed action is
not checkpointed. An invalid lock blocks Apply because safe removal ownership
cannot be established; the UI reports the path and validation error.

## Reconciliation rules

The manager reasons only about:

- the current desired selections;
- their exact canonical source packages;
- their exact destination paths;
- entries previously recorded in its lock.

It does not scan other project skill directories for catalog entries or name
collisions.

### Ordinary skills

The canonical destination is
`.agents/skills/<validated-frontmatter-name>`.

| Selected | Lock entry | Destination | Result |
|---|---|---|---|
| yes | any | absent | `add` |
| yes | any | present and equal to source | `unchanged` and record ownership if needed |
| yes | any | present and different | `update`; replace it without conflict |
| no | yes | present | `remove`; delete the exact locked path |
| no | yes | absent | remove the stale lock entry |
| no | no | any | unmanaged; ignore |

An explicitly selected untracked destination is replaced and becomes
manager-owned. An edited manager-owned destination is also replaced or removed
without a special force control. Unselected, unlocked paths are never changed.

For add/update:

1. validate the source and destination again;
2. copy the complete source package to a temporary sibling directory;
3. verify the staged digest and path types;
4. remove only the exact destination, if present;
5. rename the staged directory into place;
6. verify the installed digest;
7. checkpoint the lock entry.

For remove, validate the exact path without following a destination symlink,
remove only that locked path, verify absence, and remove the lock entry.

### SDD bundle

SDD is one installable unit. The manager invokes the checked-out installer
directly without a shell:

```text
<sdd-source>/install.sh codex
  --src <sdd-source>
  --prefix <project>
```

Update uses the same command; the installer cleans and replaces its prior
bundle. Removal adds `--uninstall`.

Treat these outputs as one managed entry:

- `.agents/skills/sdd`;
- generated `.codex/agents/sdd-*` files reported by the successful install.

The bundle source digest covers `install.sh`, `skills/`, and `agents/`.
Before enabling SDD Apply, run a network-free disposable-project compatibility
test that proves install, reinstall, uninstall, failure cleanup, output paths,
and generated-agent names. Record exact output paths in the lock after a
successful install rather than relying on an unchecked wildcard during removal.

No individual SDD skill is an installable selection.

### Apply lifecycle

1. Acquire one mutation lock for the project.
2. Recompute catalog, desired-state, source, lock, and destination revisions.
3. Reject an expired or stale preview without writing.
4. Revalidate every contained source and destination path.
5. Atomically write the previewed `.agent/skills.yaml`.
6. Apply additions and updates one item at a time, checkpointing verified
   success.
7. Apply removals one item at a time, checkpointing verified success.
8. Return the completed actions and the first failure, if any.

Immediately before every mutation, repeat path and digest preconditions. Recheck
the source after copying or running an installer and fail if it changed during
the action.

Apply is a convergent sequence, not a cross-filesystem transaction. A process
crash may leave a missing or partially replaced destination. The next Preview
must derive the repair from desired state, current paths, and the last honest
lock checkpoint.

## Operator flow

1. Run `make manager`.
2. Open the printed tokenized loopback URL.
3. Select a discovered project.
4. Refresh the catalog if canonical sources changed.
5. Expand profile groups and select all or individual ordinary skills.
6. Select the complete SDD bundle when wanted.
7. Preview the configuration diff and exact add/update/remove actions.
8. Apply the still-current plan.
9. Review the synchronous result, correct any reported source/path problem, and
   retry if needed.
10. Stop the manager with Ctrl+C.

## HTTP API

Expose explicit JSON under `/api/v1`:

- `GET /catalog`: rescan and return sources, ordinary skills, bundles, profile
  groups, validation diagnostics, and a catalog revision.
- `GET /projects`: return contained direct child projects.
- `GET /projects/:id`: return saved selections, lock-backed installed status,
  validation diagnostics, and a project revision.
- `POST /projects/:id/preview`: accept a complete draft selection plus expected
  catalog and project revisions; return an opaque plan ID, canonical YAML diff,
  actions, warnings, and updated revisions.
- `POST /projects/:id/apply`: accept only the opaque plan ID, synchronously
  revalidate and execute it, then return completed actions, final status, and any
  failure.

Plans are in-memory, session-bound, project-bound, and short-lived. Apply
recomputes all inputs and rejects a changed source, destination, configuration,
or lock. A server restart invalidates every plan.

Use stable JSON error codes. Use `404` for unknown IDs, `409` for stale
inputs, `410` for expired plans, `422` for invalid data, and `423` when an
Apply already holds the project's mutation lock.

There is no separate configuration-write endpoint, polling endpoint, operation
resource, or event stream.

## Server and security

- Bind only to `127.0.0.1:7331`; fail clearly if occupied.
- Generate a cryptographically random startup token and print a tokenized URL.
- Exchange the token using a constant-time comparison for an opaque
  `HttpOnly; SameSite=Strict` session cookie, then redirect to a token-free URL.
- Do not log or persist tokens.
- Set `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, and a
  restrictive Content Security Policy.
- Validate the exact loopback Host header.
- Require the authenticated session, JSON content type, bounded request body,
  and exact Origin on mutating requests.
- Emit no permissive CORS headers.
- Map project IDs through the freshly discovered project list.
- Use `lstat` and the real path of the nearest existing ancestor for
  containment checks on nonexistent destinations and symlink-safe removals.
- Construct the SDD installer argv server-side and execute it without a shell.
- Serve static files from an explicit allowlist and render source/process text
  as text, never HTML.
- Serialize Apply per project. Filesystem preconditions still need immediate
  revalidation because external processes do not share the mutex.

The server does not provide remote binding, arbitrary paths, arbitrary commands,
source editing, or profile editing.

## UI

Use a small, accessible manager UI:

- project selector;
- Refresh control and last-refresh status;
- searchable all-skills/source catalog;
- expandable profile groups;
- tri-state group checkboxes and individual ordinary-skill checkboxes;
- one complete-bundle SDD checkbox with informational child skill names;
- selected-item summary;
- installed/add/update/remove/unchanged status;
- Preview and Apply controls;
- canonical project YAML diff;
- exact filesystem action list;
- synchronous Apply result and actionable failure text.

Every selection must work by keyboard and pointer. Use semantic controls,
labels, predictable focus, and an announced status region. Do not add drag/drop,
reordering, Git status, agent selection, force controls, or streamed logs.

## Architecture and placement

Keep the repository small:

- `bin/work`: thin command parsing and presentation, including `manager`;
- `lib/workbench.rb` and a small `lib/workbench/` subtree:
  transport-independent YAML loading, catalog discovery, hashing, project
  selection, planning, locking, and materialization;
- `lib/workbench/server.rb`: WEBrick authentication, routing, request/response
  mapping, and static serving;
- `web/`: plain replaceable client assets that use only `/api/v1`;
- `test/`: Minitest tests and small disposable filesystem fixtures.

Do not create empty layer directories or a general materializer plugin system.
Use an enumerated ordinary-copy path and one SDD adapter.

Keep the web client replaceable by placing all discovery, validation, planning,
and filesystem behavior behind the JSON API.

WEBrick is a documented environment prerequisite for v1. `make manager`
checks that it can be loaded and reports the required installation command when
missing. Do not add Bundler or a frontend toolchain solely for this manager.

The legacy profile-based CLI remains separate:

- `work skills plan/apply` continues reading `.agent/profile.yaml` and keeps
  its existing additive behavior;
- the web manager reads only `.agent/skills.yaml`;
- if the legacy CLI changes a destination selected by the manager, the next web
  Preview shows an update and canonical source content wins;
- legacy-created unselected skills remain unmanaged and untouched.

## Implementation sequence

1. Add characterization tests for current `doctor`, `profiles`,
   `skills plan`, and `skills apply` behavior before extracting shared Ruby
   parsing and validation.
2. Add manager catalog discovery, safe YAML loading, source materializer
   validation, profile grouping, flat project selection, and deterministic
   serialization.
3. Add contained project discovery, tree manifests, the minimal lock, ordinary
   add/update/remove planning, atomic staging, overwrite behavior, and
   partial-failure recovery.
4. Run the local disposable SDD installer compatibility test. Implement the one
   enumerated SDD bundle adapter only after the observed paths and cleanup
   behavior match this plan.
5. Add the WEBrick server, loopback authentication, versioned JSON routes,
   short-lived previews, stale-input checks, and per-project serialization.
6. Add the static client with accessible profile bulk selection, individual
   selection, Preview, and synchronous Apply.
7. Update `README.md` and `docs/workspace-structure.md` for the implemented
   commands, ownership, and generated project files.
8. Run the targeted tests, a disposable-project browser smoke, and
   `make verify`.

Run the narrowest relevant test after each slice. Keep the default verification
network-free.

## Risk-based test plan

| Risk or contract | Evidence | Required scenarios and oracle |
|---|---|---|
| A malformed or untrusted source becomes installable | Unit tests around safe YAML, source registry, frontmatter, and materializer validation | Invalid schemas, aliases, unknown materializers, duplicate names, escaping paths, and unsupported file types produce diagnostics and no writes. |
| Profile grouping accidentally becomes persisted behavior | Unit tests for catalog grouping and selection reduction | Group select/clear changes the global flat set; partial groups are indeterminate; overlapping groups share one selection; saved YAML contains no profile names. |
| A canonical addition is not discovered | Filesystem integration test | Adding a valid `skills/*/SKILL.md` under an existing registered source changes the next catalog revision without editing `sources.yaml` or restarting. |
| One-way replacement damages unrelated content | Temporary-project integration tests | Add absent skill, replace untracked target, replace edited managed target, remove deselected locked target, clean an already absent lock entry, and leave every unlocked unselected path byte-for-byte unchanged. |
| Copy or removal escapes the project | Unit and filesystem integration tests | Symlinked ancestors, escaping source links, destination symlinks, traversal IDs, sockets/FIFOs, and nonexistent destinations fail safely without adjacent changes. |
| Partial Apply lies about completed state | Integration tests with an injected copy/runner failure | Desired YAML is saved; every verified earlier action is locked; the failed action is not; a new Preview produces the repair needed to converge. |
| SDD bundle behavior differs from assumptions | Real local installer test in a disposable prefix | Install, reinstall, uninstall, generated Codex agents, source validation, and failure cleanup match the recorded paths without network access. |
| A user applies a stale preview | Domain and HTTP tests | Source, destination, selection, or lock change after Preview yields `409` and no write; expiry/restart yields `410`. |
| A browser or local attacker reaches mutation endpoints | HTTP integration tests | Token is single-use, unauthenticated requests fail, Host/Origin/content-type/body limits are enforced, traversal is rejected, and security headers are present. |
| The essential UI flow is unusable | Short browser acceptance smoke | Refresh, choose project, bulk-select a profile, refine individual selections, select SDD, Preview, Apply, inspect result, then remove—all usable by keyboard. |
| Extraction regresses the existing CLI | Characterization tests plus `make verify` | Existing output, argv construction, happy paths, and failure behavior remain stable. |

Use Minitest and real temporary directories for filesystem behavior. Inject only
the process runner and specific failure boundary needed to test SDD or
partial-action failure. Do not mock path, copy, YAML, or lock behavior that the
test is meant to prove.

The default `make verify` remains network-free. No live OpenRouter request,
remote source download, package install, Git mutation, or real child-project
mutation belongs in verification.

## Acceptance criteria

- `make manager` starts an authenticated loopback-only UI and exits cleanly.
- Direct child project directories appear without Git inspection.
- New valid skills under an existing registered canonical source appear after
  Refresh without a `sources.yaml` edit.
- Profiles act only as bulk-selection UI groups; project YAML stores no profile
  names.
- Ordinary skills can be selected individually, including skills nested under a
  profile group.
- SDD can be selected only as a complete bundle and is installed through its
  checked-out local installer.
- Preview shows the exact configuration and add/update/remove/unchanged actions.
- Apply saves the previewed flat selection and synchronizes selected
  destinations from canonical sources.
- A selected untracked or locally edited destination is replaced without a
  conflict workflow.
- A deselected manager-owned destination is removed even when locally edited.
- Unselected, unlocked project-local skills remain untouched.
- A failed later action leaves truthful desired and lock state, and retry can
  converge.
- The manager performs no Git operation and does not care whether generated
  paths are ignored or committed.
- Stale previews and unsafe paths cannot mutate a project.
- Existing CLI behavior remains characterized and compatible.
- `make verify` passes without network access.

## Known implementation checks

- Verify the SDD installer against a disposable project before writing its
  adapter. The observed output and cleanup behavior, not assumptions, define the
  adapter contract.
- Ordinary directory replacement has a small remove-before-rename crash window.
  The lock must not advance until the installed digest verifies, and retry must
  repair absence or partial state.
- External source or destination edits can race Apply. Immediate preconditions
  and postconditions reduce the window but do not create transaction isolation.
- Task 18 recovery tests inject copy, replacement, and checkpoint failures and
  confirm truthful per-action locks, saved desired YAML, repair Previews, retry
  convergence, immediate source/path/digest rechecks, and byte-for-byte
  preservation of unlocked unselected and adjacent content.
- Task 19 compatibility tests directly invoke the checked-out SDD installer
  without a shell or network and confirm install, clean reinstall, uninstall,
  partial-failure cleanup, the exact `.agents/skills/sdd` tree, ten generated
  `.codex/agents/sdd-*.toml` names, and digest coverage of `install.sh`,
  `skills/`, and `agents/`.
- Task 20 adds the sole `sdd-installer` adapter and plans SDD as one bundle
  action from the complete source digest. Install and update use fixed
  server-owned `install.sh codex --src <sdd-source> --prefix <project>` argv;
  removal adds only `--uninstall`, and the adapter rejects every identity other
  than `source: sdd, name: sdd`.
- Task 21 executes SDD argv through the injected process runner, revalidates
  source/project paths and digests before and after, verifies and records exact
  owned outputs in one bundle lock entry (no wildcards), integrates
  install/reinstall/uninstall with per-action checkpointing, and covers runner
  failure without dishonest lock advancement.
- Task 22 adds the `work manager` and `make manager` entry points with an
  explicit WEBrick prerequisite, binds production to `127.0.0.1:7331`, exits
  cleanly on Ctrl+C, reports occupied-port failures, and exposes only a health
  response plus a not-found routing seam for later HTTP tasks.
- Task 23 generates one process-local startup-token URL, exchanges the token
  once with a constant-time comparison for a distinct opaque
  `HttpOnly; SameSite=Strict` session cookie, redirects to a token-free URL,
  protects subsequent routes, and invalidates both credentials on restart.
- Task 24 validates the literal `127.0.0.1:<port>` Host, applies no-referrer,
  no-store, and restrictive CSP headers without permissive CORS, and adds a
  shared 1 MiB JSON mutation guard for exact Origin enforcement. Static assets
  are limited to fixed HTML, CSS, and JavaScript allowlist entries and request
  policy failures use stable structured JSON errors.
- Task 25 exposes authenticated `GET /api/v1/catalog`, `/api/v1/projects`, and
  `/api/v1/projects/:id` reads through fresh catalog scans, direct contained
  project discovery, and project snapshots. Responses use deterministic JSON,
  retain saved missing selections and lock-backed installed identities, surface
  blocking input diagnostics, and return `project_not_found` for unknown,
  traversal, or freshly absent project IDs without writing project state.
- Task 26 exposes guarded `POST /api/v1/projects/:id/preview` for complete,
  revision-checked drafts, maps invalid and stale inputs to stable `422` and
  `409` responses, and returns the canonical YAML diff, safe action summaries,
  warnings, refreshed revisions, and a 256-bit opaque plan ID without writing
  project state. Preview results live only in a five-minute, process-local store
  bound to the authenticated session and project; its tested lookup contract
  rejects cross-boundary access and reports expiration as `410 plan_expired`.
- Task 27 exposes guarded synchronous `POST /api/v1/projects/:id/apply` with a
  strict plan-ID-only body, one nonblocking mutation lock per project, and
  single-use plan consumption after lock acquisition. Apply rebuilds the
  catalog and all project inputs before writing, reports changed inputs as
  `409 stale_plan`, expiry as `410 plan_expired`, active mutation as
  `423 project_locked`, and returns honest completed actions plus the first
  failure while retaining the materializers' immediate pre-mutation path and
  digest checks.
- Task 28 adds the replaceable plain HTML/CSS/JavaScript shell under `web/`,
  using the fixed authenticated static-file allowlist established in Task 24.
  The client performs GET-only `/api/v1` reads, refreshes projects and the
  canonical catalog on demand, loads saved selections into browser-only draft
  state, supports text search across the all-skills/source view, surfaces
  catalog and project diagnostics, and renders dynamic strings through text
  DOM APIs. Preview and Apply remain visibly disabled for Tasks 30 and 31;
  profile and individual selection behavior remains deferred to Task 29.
- Task 29 adds accessible browser-draft selection over one flat ordinary-skill
  identity set: expandable profile bulk controls derive checked, unchecked, and
  indeterminate state; overlapping profile/source appearances stay synchronized;
  the source view retains ungrouped items; and SDD is exposed only as one bundle
  control with disabled informational child names. The project summary identifies
  all selected items and provides explicit clearing for missing or unavailable
  saved selections. Native labeled controls support keyboard and pointer use,
  rerenders preserve initiating focus, and the client remains GET-only with
  Preview and Apply disabled.
- Task 30 posts the complete browser draft with current catalog and project
  revisions, retains the opaque plan ID only in browser memory, and renders the
  API's canonical before/after YAML, exact ordered filesystem actions,
  lock-backed installed state, warnings, and actionable validation failures.
  Project loads, draft edits, and catalog refreshes immediately invalidate the
  displayed plan (including in-flight responses), so Apply is enabled only for
  the still-current Preview. Task 30 does not call Apply or add polling.
- Invalid or manually edited lockfiles block Apply rather than authorize
  uncertain removals.
- WEBrick is available in the planning environment but remains an explicit
  local prerequisite rather than a locked dependency.
- Skills are executable agent guidance. Manual source registration is the
  deliberate trust gate; folder presence alone never registers a new source
  repository.

## Guardrails for implementation

- Read and obey root `AGENTS.md`.
- Preserve repository boundaries and unrelated user changes.
- Mutate only disposable project fixtures unless the user explicitly authorizes
  a real child project.
- Never edit an installed skill copy as a canonical source.
- Never delete an unlocked, unselected skill path.
- Never add Git operations, multi-agent support, source/profile authoring, or
  remote installation as an implementation convenience.
- Never execute browser-supplied paths, commands, or installer arguments.
- Run one verification command at a time, ending with `make verify`.

## First implementation action

Read the root authority files, confirm the worktree state, and add
characterization tests around the existing CLI. Then implement catalog and
selection parsing before any HTTP or UI work. Run the SDD disposable installer
test before enabling its Apply path.
