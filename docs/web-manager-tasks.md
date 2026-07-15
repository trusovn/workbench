# Web Manager Small-Session Task Sequence

This sequence decomposes [`web-manager-plan.md`](web-manager-plan.md) into
sessions intended to finish well before context compaction. Launch exactly one
task per agent session, in order. Do not combine adjacent tasks just because a
session appears to have room left.

## Session contract

Every task session must:

1. read root `AGENTS.md`, the implementation plan, this index, and the selected
   task brief;
2. inspect the worktree and preserve pre-existing or unrelated changes;
3. run `make verify` before editing to establish the baseline;
4. implement only the selected capability and its targeted tests;
5. run the listed targeted checks, followed by `make verify`;
6. report changed files, checks run, risks/blockers, and the next task number;
7. avoid commits, pushes, dependency installation, Git operations against child
   projects, and mutation of real consuming projects.

Tests may mutate only disposable fixtures. A task may make a small prerequisite
refactor, but it must not pull behavior from the next task forward.

## Context-size guard

Each brief is one production capability plus focused evidence. If completing it
would require a second subsystem, a new architectural decision, broad fixture
rewrites, or work explicitly assigned later, stop before that expansion and
report the mismatch. Do not compact context to force a task through; propose a
smaller follow-up brief instead.

## Launch order

| Task | Outcome |
|---|---|
| [01](web-manager-task-01-test-harness.md) | Minitest harness and `doctor`/`profiles` characterization |
| [02](web-manager-task-02-legacy-skills-cli.md) | `skills plan/apply` characterization and safe extraction seam |
| [03](web-manager-task-03-source-registry.md) | Safe source-registry parsing and materializer validation |
| [04](web-manager-task-04-skill-packages.md) | Ordinary skill package discovery and validation |
| [05](web-manager-task-05-catalog.md) | Complete diagnostic catalog, collision handling, and revisions |
| [06](web-manager-task-06-profile-groups.md) | UI-only profile grouping and the SDD group contract |
| [07](web-manager-task-07-desired-state.md) | Strict flat project selection parsing and serialization |
| [08](web-manager-task-08-project-discovery.md) | Direct, non-Git project discovery |
| [09](web-manager-task-09-path-containment.md) | Symlink-safe contained management paths |
| [10](web-manager-task-10-tree-manifests.md) | Deterministic source/destination tree digests |
| [11](web-manager-task-11-applied-lock.md) | Strict minimal applied-state lock |
| [12](web-manager-task-12-revision-snapshot.md) | Stable project input snapshots and revisions |
| [13](web-manager-task-13-ordinary-planner.md) | Ordinary-skill reconciliation action table |
| [14](web-manager-task-14-preview-model.md) | Canonical YAML diff and transport-independent Preview result |
| [15](web-manager-task-15-ordinary-install.md) | Staged ordinary add/update materialization |
| [16](web-manager-task-16-ordinary-remove.md) | Exact locked-path removal and stale-lock cleanup |
| [17](web-manager-task-17-apply-orchestration.md) | Desired-state save, action order, and checkpoints |
| [18](web-manager-task-18-apply-recovery.md) | Partial-failure truthfulness and retry convergence |
| [19](web-manager-task-19-sdd-contract.md) | Disposable proof of the checked-out SDD installer contract |
| [20](web-manager-task-20-sdd-planning.md) | One-bundle planning and server-owned installer argv |
| [21](web-manager-task-21-sdd-materialization.md) | SDD install/reinstall/uninstall with honest lock state |
| [22](web-manager-task-22-server-command.md) | WEBrick prerequisite, manager command, and server skeleton |
| [23](web-manager-task-23-server-auth.md) | Startup-token exchange and authenticated session |
| [24](web-manager-task-24-http-hardening.md) | Host/origin/body/header enforcement and safe static serving |
| [25](web-manager-task-25-read-api.md) | Catalog/projects/project versioned GET routes |
| [26](web-manager-task-26-preview-api.md) | Preview route and short-lived opaque plan store |
| [27](web-manager-task-27-apply-api.md) | Apply route, stale checks, and per-project serialization |
| [28](web-manager-task-28-ui-shell.md) | Project/catalog/search UI shell |
| [29](web-manager-task-29-ui-selection.md) | Accessible profile, skill, and SDD selection behavior |
| [30](web-manager-task-30-ui-preview.md) | Canonical diff and exact action Preview UI |
| [31](web-manager-task-31-ui-apply.md) | Synchronous Apply results, failure, refresh, and retry UI |
| [32](web-manager-task-32-operator-docs.md) | Operator/placement docs and complete network-free test wiring |
| [33](web-manager-task-33-acceptance.md) | Disposable browser acceptance and final criteria audit |

## Coverage rule

Tasks 01–02 protect the legacy CLI; 03–07 build catalog and selection; 08–12
establish filesystem identity and state; 13–18 implement ordinary Preview and
Apply; 19–21 add the SDD exception; 22–27 expose the secure JSON server; 28–31
build the client; and 32–33 close documentation and acceptance. The sequence is
complete only when Task 33 maps every acceptance criterion and risk-table row in
the implementation plan to passing evidence.

## Notes
- Task 01: Added `--root <path>` flag so the CLI can be pointed at temporary fixture directories for testing.
- Task 03: Created `lib/workbench/source_registry.rb` (safe YAML loader + registry parser), `lib/workbench/errors.rb` (error classes), and `test/source_registry_test.rb` (24 tests). Updated `sources.yaml` to add `materializer: sdd-installer` to the SDD source. Updated `scripts/verify` to run source registry tests.
- Task 04: Added deterministic ordinary-skill discovery and validation in `lib/workbench/skill_package.rb`, with explicit package records and structured diagnostics. Frontmatter now uses safe YAML parsing; install names follow Agent Skills naming constraints and come from validated metadata; directory/name mismatches remain warnings. Package traversal accepts only regular files, directories, and relative symlinks resolved within the package, rejecting unsafe or unsupported entries. Added `test/skill_package_test.rb` and wired it into `scripts/verify`.
- Task 05: Added `lib/workbench/catalog.rb` to freshly assemble deterministic ordinary-skill and declared-bundle records with structured diagnostics and SHA-256 catalog revisions. Flat destination collisions disable every affected skill or bundle while unrelated valid items remain enabled; a new partial registry scan isolates invalid source entries while preserving the existing strict parser, and broken registry schema or scan state is reported without exposing invalid items as selectable. Added `test/catalog_test.rb` with collision, partial-operation, revision, and fresh-rescan coverage, and wired it into `scripts/verify`.
- Task 06: Added `lib/workbench/profile_groups.rb` and catalog integration for deterministic UI-only profile groups backed by shared catalog item objects and pure flat-set select, clear, and tri-state operations. Ordinary groups ignore legacy `agents` metadata; invalid profiles disable only their group. SDD is exposed as one selectable complete bundle with informational nested skill names, completeness validation, and no individual SDD selection. Added `test/profile_groups_test.rb` with overlap, partial selection, unrelated-selection preservation, broken-group isolation, and SDD bundle coverage, and wired it into `scripts/verify`.
- Task 07: Added `lib/workbench/desired_state.rb` with strict safe parsing for version 1 project selections, catalog-aware ordinary-skill and declared-bundle validation, removable missing ordinary references from known sources, duplicate and flat-destination collision rejection, and deterministic profile-free YAML serialization. Added `Workbench::DesiredStateError`, `test/desired_state_test.rb` with schema, safety, classification, missing-item, collision, and canonical round-trip coverage, and wired it into `scripts/verify`. Verification passed with `ruby -Itest test/desired_state_test.rb` (10 runs, 64 assertions) and `make verify`.
- Task 08: Added `lib/workbench/project_discovery.rb` with deterministic discovery of real, non-symlink direct child directories under the resolved `repos/` root. Project IDs are direct child basenames, resolved paths must remain contained, and ID lookup always uses a fresh scan rather than caller-derived paths. Added `test/project_discovery_test.rb` with non-Git discovery, file/symlink/nested exclusion, traversal and stale-ID rejection, refresh, containment, and no-Git-invocation coverage; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/project_discovery_test.rb` (7 runs, 16 assertions) and `make verify`.
- Task 09: Added `lib/workbench/path_containment.rb` with explicit contained-path helpers for `.agent`, desired/lock files, ordinary destinations, sibling staging paths, and exact removal targets. Clean relative paths are checked component-by-component with `lstat`; symlinks, escaping or invalid ancestry, unexpected final types, and special files are rejected, while safe nonexistent paths are validated through the real path of their nearest existing ancestor. Added `Workbench::PathContainmentError` and `test/path_containment_test.rb` with traversal, existing/missing path, type, ancestor/final/dangling symlink, staging, removal, special-file, and unchanged-adjacent-content coverage; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/path_containment_test.rb` (12 runs, 48 assertions) and `make verify`.
- Task 10: Added `lib/workbench/tree_manifest.rb` with an explicit version-1 SHA-256 manifest contract, deterministic portable relative paths, ordered entry records, executable-bit masks, link targets, and streamed file-content digests. Manifests use `lstat`, never traverse symlinks, reject absolute or escaping link targets, and fail on sockets, devices, FIFOs, or other unsupported entry types; file reads use no-follow opens and identity checks. Added `Workbench::TreeManifestError` and `test/tree_manifest_test.rb` with a fixed digest vector plus creation-order, path/content/mode/type/link sensitivity, irrelevant-permission, unsafe-link, unsupported-entry, and invalid-root coverage; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/tree_manifest_test.rb` (7 runs, 20 assertions) and `make verify`.
- Task 11: Added `lib/workbench/applied_lock.rb` with strict safe parsing and deterministic serialization for the version-1 applied lock, exact skill/bundle entry shapes, SHA-256 manifest compatibility, canonical entry/path ordering, manager-output ownership constraints, and duplicate entry/path rejection. Added a project-rooted lock store that treats absence as empty state, rejects malformed or symlinked locks, and writes through a same-directory temporary file plus atomic rename. Added `Workbench::AppliedLockError`, `test/applied_lock_test.rb` with schema, unsafe YAML/path, digest, ownership, round-trip, invalid-lock, and atomic-write coverage, and wired it into `scripts/verify`. Verification passed with `ruby -Itest test/applied_lock_test.rb` (9 runs, 95 assertions) and `make verify`.
- Task 12: Added `lib/workbench/project_snapshot.rb` with a transport-independent, read-only project snapshot covering the catalog revision, parsed saved selection, applied lock, relevant canonical source digests, and selected or manager-owned destination state. Project revisions are deterministic and change with semantic selection, catalog, source, destination, or lock inputs; SDD source identity covers exactly `install.sh`, `skills/`, and `agents/`. Invalid desired state, lock state, sources, or destinations produce structured diagnostics, with invalid locks explicitly blocking Apply, and no snapshot read creates or changes project files. Added `test/project_snapshot_test.rb` with revision stability/sensitivity, unrelated-file isolation, invalid-state blocking, locked-destination, exact bundle-input, and read-only coverage; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/project_snapshot_test.rb` (7 runs, 31 assertions) and `make verify`.
- Task 13: Added `lib/workbench/ordinary_planner.rb` with a deterministic, filesystem-pure reconciliation planner for ordinary skills. Exact add, update, remove, and unchanged actions carry canonical package and source identity, destination state, explicit reasons, and the required lock upsert/removal; equal untracked content records ownership, stale absent ownership is cleaned up, and unselected unlocked destinations are ignored. Added `test/ordinary_planner_test.rb` with direct coverage for every reconciliation-table row, tracked and untracked replacement, ownership-only updates, determinism, and input immutability; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/ordinary_planner_test.rb` (9 runs, 74 assertions) and `make verify`.
- Task 14: Added `lib/workbench/preview_model.rb` with a read-only, transport-independent Preview result that rejects stale catalog/project revisions and unsafe snapshot inputs before planning. Canonical YAML changes are stored as separate before/after strings, while ordered ordinary actions, missing-item warnings, the validated draft, and refreshed catalog/project revisions remain domain values. Extended project snapshots to observe draft-relevant sources and destinations without replacing the saved desired state in the revision, added focused determinism, ordering, stale/invalid, missing-item, and no-write coverage in `test/preview_model_test.rb`, and wired it into `scripts/verify`. Verification passed with `ruby -Itest test/preview_model_test.rb` (5 runs, 37 assertions) and `make verify`.
- Task 15: Added `lib/workbench/ordinary_install.rb` for ordinary add/update materialization through validated sibling staging, complete-tree copying, source/staged/installed manifest checks, immediate destination precondition checks, exact destination replacement, handled-failure staging cleanup, and a verified result for later lock checkpointing without writing lock state. Added `Workbench::OrdinaryInstallError`, `test/ordinary_install_test.rb` with exact-copy, directory/file replacement, unrelated-path preservation, unsafe and changing source, stale/symlinked destination, copy-failure cleanup, and action-scope coverage, and wired it into `scripts/verify`. Verification passed with `ruby -Itest test/ordinary_install_test.rb` (7 runs, 43 assertions) and `make verify`.
- Task 16: Added `lib/workbench/ordinary_remove.rb` for exact ordinary-skill removal authorized only by a normalized, validated skill lock entry. Removal uses contained `lstat` path validation, deletes only the locked directory or regular file even when locally edited, verifies absence, treats an already absent destination as successful stale-lock cleanup, and returns a verified result for later lock checkpointing without writing lock state. Added `Workbench::OrdinaryRemoveError`, `test/ordinary_remove_test.rb` with edited directory, regular-file, stale-lock, final/ancestor symlink, invalid ownership, exact-path, and adjacent-content coverage, and wired it into `scripts/verify`. Verification passed with `ruby -Itest test/ordinary_remove_test.rb` (6 runs, 28 assertions) and `make verify`.
- Task 17: Added `lib/workbench/apply_orchestration.rb` with synchronous, transport-independent ordinary Apply orchestration that revalidates the immutable Preview inputs, rejects stale or bundle-bearing plans before writes, atomically saves the exact canonical desired state, runs selected actions before removals, and atomically checkpoints normalized lock state after each verified action. Apply stops at the first materialization or checkpoint failure and returns only honestly completed actions plus a structured failure. Added `Workbench::DesiredStateStore` for contained same-directory atomic writes, `Workbench::ApplyInputError`, and `test/apply_orchestration_test.rb` with desired-save timing, real add/update/remove ordering, per-action checkpoint order, first-failure honesty, stale no-write, and atomic replacement coverage; wired it into `scripts/verify`. Verification passed with `ruby -Itest test/apply_orchestration_test.rb` (4 runs, 21 assertions) and `make verify`.
