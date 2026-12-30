# AGENTS.md — Production operating standard and live tracker

**Standard version:** 1.0 · **Owner:** repository maintainer · **Canonical location:** root `AGENTS.md`
**Applies to:** every human or AI engineering agent, orchestrator, reviewer, scheduled job and delegated subagent working in this repository.

## 1. Mandatory first action

Before planning, editing, generating code, reviewing, running maintenance or delegating work:

1. Read this entire file, the root README, relevant nested agent instructions, product specification, recent commits, open issues/PRs and current CI status. Fetch the current remote default branch; verify the repository, branch, working tree and remote. Do not overwrite another agent's changes.
2. Treat the remote default branch as the canonical integrated code and this tracker on the default branch as the canonical integrated production state. A task branch may contain a newer proposed status; reconcile it through a PR. Chat history, screenshots and agent claims are not proof of completion.
3. Select a ready task ID, confirm its dependencies and existing ownership, and record the claim before editing. Use an issue or draft PR as the immediate coordination record if the tracker change has not yet merged. Do not claim a task already owned by another active agent. If no task matches the request, add a fully specified task before implementing it.
4. Follow the user's authorized scope, project constraints and security rules. Higher-priority platform instructions, repository protections and explicit owner approvals take precedence; report conflicts. No task authorizes bypassing security, CI, required reviews, licensing, or permission boundaries.
5. Work on a dedicated branch from a known current base. Use a separate worktree for parallel tasks where possible. Never force-push shared branches, discard unrelated changes, expose secrets, or deploy/release without authorization.

**No agent may skip the tracker, invent a test result, mark a task complete because code was written, or hand off unpushed work as completed.**

## 2. Live vertical roadmap — maintain in order

Status meanings: `[ ]` = not integrated and verified; `[x]` = integrated and verified. Unchecked tasks carry one status: BACKLOG, READY, CLAIMED, IMPLEMENTING, TESTING, REVIEW, MERGE_READY, BLOCKED, or REOPENED. A checked task carries DONE only. A failed/reopened task must become unchecked again; preserve its previous evidence in the history.

The README's visible checklist is a short mirror of this section, not a second source of truth. Update both in the same PR whenever status, order, owner, or task list changes. The orchestrator reconciles conflicts by task ID, not by overwriting another agent's changes.

<!-- PRODUCTION-ROADMAP:START -->
- [ ] PROD-000 — Establish baseline and inventory existing requirements — REVIEW (OpenBot)
- [ ] PROD-010 — Reconcile approved scope, dependencies and acceptance criteria — REVIEW (OpenBot)
- [ ] PROD-010.1 — Track remaining diagnostic research opportunities — REVIEW (OpenBot)
- [ ] PROD-020 — Verify reproducible build, lint and automated test baseline — REVIEW (OpenBot)
- [ ] PROD-030 — Verify core architecture, interfaces and failure handling — REVIEW (OpenBot)
- [ ] PROD-030.1 — Recover ELM prompt after timeout — REVIEW (Codex)
- [ ] PROD-030.2 — Validate complete ISO-TP responses — REVIEW (Codex)
- [ ] PROD-040 — Implement/repair outstanding functional requirements in individual task records — IMPLEMENTING
- [ ] PROD-040.1 — Brand-agnostic UDS module scan (no per-make address table) — REVIEW
- [ ] PROD-040.2 — Pack-driven brand UDS profile (modules, DTC chain, ident/live DIDs) — REVIEW
- [ ] PROD-040.3 — Mode 06 (CAN + K-line) and Mode 05 read-only support — REVIEW
- [ ] PROD-040.4 — K-line scan tries ISO 14230-2 fast init before the 5-baud wake — REVIEW
- [ ] PROD-040.5 — Add Ford MS-CAN, GM SW-CAN and ELM329 protocol support — BLOCKED (Codex, hardware verification)
- [ ] PROD-040.10 — Read live KW1281 measuring blocks over KKL — BLOCKED (Codex)
- [ ] PROD-040.11 — Identify one Ford MS-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.12 — Identify one GM SW-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.13 — Verify legacy Ross-Tech HEX-USB wake-up — BLOCKED (unassigned)
- [ ] PROD-040.14 — Verify VasyaDiagnost wake-up — BLOCKED (unassigned)
- [ ] PROD-040.15 — Pilot read-only BMW and MINI diagnostics — BLOCKED (unassigned)
- [ ] PROD-040.16 — Pilot preOBD custom telemetry — BLOCKED (unassigned)
- [ ] PROD-040.17 — ISO-TP sequence checks and per-ECU PID reads (ported from obd2_kit) — IMPLEMENTING
- [ ] PROD-040.24 — Verify the TP2.0 read-only module scan on a real car (A5, then CC) — BLOCKED (owner hardware run)
- [ ] PROD-040.18 — TP2.0 scan & record in Settings → Debugging & logging — REVIEW (Claude)
- [ ] PROD-040.19 — Settings → Debugging & logging page (debug log, diagnostics, terminal, recording) — REVIEW (Claude)
- [ ] PROD-040.20 — TP2.0 live data: KWP2000 measuring blocks (`21 xx`) — BACKLOG (unassigned)
- [ ] PROD-040.21 — Clear fault memory over TP2.0 (KWP `14`), gated write — BACKLOG (unassigned)
- [ ] PROD-040.22 — TP2.0 service functions (CC parking brake 0x19, battery regulation 0x33) — BACKLOG (unassigned)
- [ ] PROD-040.23 — TP2.0 adaptations and coding — BACKLOG (unassigned)
- [ ] PROD-040.25 - Discover Mode 09 information types by ECU - TESTING (Codex)
- [ ] PROD-040.26 - Add configurable alarm activation delay - TESTING (Codex)
- [ ] PROD-040.27 - Add KW1281 pilot decoding regression tests - TESTING (Codex)
- [ ] PROD-040.28 - Review desktop offline CAN trace analysis - TESTING (Codex)
- [ ] PROD-040.29 - Add supported CAN collection and active diagnostic capabilities - BACKLOG
- [ ] PROD-040.30 - Transfer phone captures and connect a live desktop link - BACKLOG
- [ ] PROD-040.31 - Add optional automatic drive recording and home sync - BACKLOG
- [ ] PROD-040.32 - Track performance upgrades and maintenance advice - BACKLOG
- [ ] PROD-040.33 - Evaluate separate SmolAgent integration after desktop work - BACKLOG
- [ ] PROD-040.34 - Expand verified reference data and ECU fixtures - BACKLOG
- [ ] PROD-040.35 — VAG live values from an OBDb-derived pack (bit-level pack rows, per-module `22` reads, converter) — REVIEW (Claude)
- [ ] PROD-040.35.1 — App: Live → Pack tab shows values from an installed pack (per-group Read, NRC texts); converter writes installable `.pack` with `--wmi` — REVIEW (Claude)
- [ ] PROD-040.40 — mDNS discovery for desktop Link pairing (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.41 — PDF health report export (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.43 — CAN bus monitor: ATMA capture, frame analysis, DBC import (P1 gap) — BACKLOG (unassigned)
- [ ] PROD-040.44 — 29-bit CAN module scan (normal-fixed 18DA<ecu>F1, Honda first) — REVIEW (Claude; owner Honda car check pending)
- [ ] PROD-040.45 — Add nullable min/max to BrandLivePid (match DataObjectSpec) — BACKLOG (unassigned)
- [ ] PROD-040.46 — Live-data screen for pack values (BrandLivePid/UdsProfile) — BACKLOG (unassigned)
- [ ] PROD-040.47 — Recording quality, adapter benchmark and recording settings page — REVIEW (Claude)
- [ ] PROD-050 - Verify integrations, persistence, compatibility and recovery - REVIEW (OpenBot)
- [ ] PROD-060 - Verify UI/UX and supported platform behavior - REVIEW (OpenBot)
- [ ] PROD-060.4 - Accessibility audit and semantics pass - BACKLOG (unassigned)
- [ ] PROD-060.5 - Golden-screenshot comparison in CI - BACKLOG (unassigned)
- [ ] PROD-060.2 - Shared signal overview inspired by muki01 dashboard - TESTING (Codex)
- [ ] PROD-060.3 - Unified desktop CAN workspace - TESTING (Codex)
- [ ] PROD-060.1 — Phone bar: Care folded into Vehicle, ← back button and phone back history — REVIEW (Claude)
- [ ] PROD-060.8 — Live eight-stage diagnostic connection screen driven by actual ECU handshake — REVIEW (Lead Programmer)
- [ ] PROD-060.9 — Native Vehicle Simulator workspace inside Revline desktop — REVIEW (Lead Programmer)

- [ ] PROD-060.6 — Garage car card: car picture banner (photo or line drawing) with the name over it — IMPLEMENTING (Claude)
- [ ] PROD-060.7 — Garage car card: controls moved off the car picture — REVIEW (Claude)
- [ ] PROD-070 - Complete security, privacy, dependency and license review - REVIEW (OpenBot)
- [ ] PROD-080 — Measure performance, resource usage and regressions — BACKLOG
- [ ] PROD-090 — Independent end-to-end QA and acceptance — BACKLOG
- [ ] PROD-100 — Verify packaging, upgrade, rollback and release readiness — BACKLOG
  - [x] PROD-100.1 — Verify Windows installer and portable launch — DONE
  - [x] PROD-100.2 — Centralize Revline CI build versioning — DONE
  - [ ] PROD-100.3 — Windows code signing and Microsoft Defender Security Intelligence submission — BACKLOG (unassigned, external/owner action)
- [ ] PROD-110 — Owner-authorized release and operational handover — BACKLOG
<!-- PRODUCTION-ROADMAP:END -->

These initial records are verification and planning gates, not claims that existing software is missing or defective. Split every actual feature, bug, migration, platform and defect into individually numbered child tasks; add them vertically beneath the relevant gate and mirror them in README. Do not mark a parent DONE while any required child remains open. Future out-of-scope work belongs in separately labeled backlog records, not silently discarded.

## 3. Roles and ownership

- Lead Orchestrator: reconcile scope, split work, assign unique owners, resolve dependencies, coordinate worktrees, update the roadmap, review handovers and confirm integration evidence. Never silently reassign active tasks.
- Implementation Engineer: reproduce problems, write failing regression tests where applicable, implement the smallest coherent solution, run local checks, commit and push each meaningful verified checkpoint.
- QA & Security Engineer: independently reproduce acceptance tests, negative paths and failures, inspect security and dependencies, identify gaps, return defects to implementer and attach exact evidence.
- Independent Code Reviewer: inspect the actual diff against requirements and test evidence, review risks and compatibility, reject incomplete work and document approval. Do not present self-review as independent review.
- A solo agent may perform the implementation and self-check, but must state independent review is pending unless a distinct reviewer actually performed it or the owner explicitly waived it. Never fabricate multi-agent execution.

Only one agent owns each task at a time; multiple agents may own separate non-overlapping tasks. Use task ID in branch, commits, PRs, issues and evidence. Transfer ownership explicitly with a handover. A shared tracker conflict must be resolved before merge, retaining both agents' records.

## 4. Required stage protocol (every task)

### A. Discover and claim
- Read requirements and linked evidence, inspect current code and history, reproduce the issue if applicable, identify files and interfaces, dependencies, risks, user-visible behavior and rollback.
- Define measurable acceptance criteria and the exact test commands/environment before coding. For unknowns, create a bounded investigation task with its own result.
- Create/update the task record below and claim it via a pushed tracker change or a remote issue/draft PR referencing the task ID. Record owner, branch, base SHA and next step.

### B. Implement
- Make narrow, reviewable changes. For behavior changes, add a regression test that fails for the intended reason before the fix when feasible; then implement and rerun it. Record why red-first is not feasible if applicable.
- Cover happy path, boundaries, invalid input, errors, cancellation/timeouts, concurrency, persistence and compatibility as relevant. Preserve existing behavior unless the requirement explicitly changes it.
- Keep code, migrations, tests, docs and config coherent. Never weaken tests, checks or protections merely to obtain green status.
- At every coherent completed stage (plan, implementation slice, tests, review fixes), update the task record with actual progress and evidence, commit locally and push to the task branch. Do not push credentials, unredacted logs, proprietary data or unsafe artifacts. Work-in-progress checkpoints must be labeled as such; use draft PRs to avoid implying readiness.

### C. Test and verify
- Run targeted tests, relevant full suites, formatter/lint, type/static checks and build for affected platforms. Run integration and manual checks where required; use isolated test fixtures. Capture exact commands, versions, environment, results, exit codes, counts and links to CI/artifacts. Distinguish not run, failed, skipped and passed.
- Verify acceptance criteria individually; include negative and regression cases. Compare performance with a recorded baseline when relevant. For hardware-only requirements, use hardware or label BLOCKED; mocks cannot establish hardware success.
- Commit/push the tested revision and evidence. A passing test on a different revision does not establish a pass for the current head; rerun after behavior-changing fixes.

### D. Review and integrate
- Open/update PR targeting the correct integration branch. Include task ID, scope, acceptance checklist, commands/results, risks, rollback and tracker/README changes. Request independent review where required; resolve findings with commits and re-test.
- MERGE_READY requires required checks passing on the candidate head, approvals satisfied, no unresolved material defects, no conflicts, and authorization under repository policy. Never bypass protection, approvals or failed checks. A documentation-only PR may use proportionate checks (rendering, links, diff, checklist consistency), not invented application-test results.
- Mark `[x] DONE` in the proposed tracker only after verification is evidenced and all task gates are satisfied; it becomes authoritative only when the PR merges. If the PR cannot merge or a check fails, revert the proposed DONE status. After merge, fetch default branch, verify the expected change and tracker state, record the merge/PR reference and any follow-up. The orchestrator resolves missing integration evidence.
- No release, deployment, destructive change or protected-branch policy modification without the required owner approval.

### E. Handover
- Before ending a session, push all safe coherent work and verify the remote branch/PR head. Update status, checked subtasks, evidence, open defects, blockers, dependencies, owner, next action, and exact revision. If unable to push, mark BLOCKED in the available coordination channel and disclose local-only work; never claim remote completion.
- Next agent fetches the remote, reads the current tracker, PR, evidence and latest handover, verifies ownership and revision, and continues from the first incomplete action. Do not redo completed work unless evidence is invalid or regression is detected.

## 5. Detailed task records — required format

Every actionable task has a persistent record with a unique stable ID. Use one record per independently testable deliverable. Placeholder values must be replaced before CLAIMED/IMPLEMENTING; do not invent missing paths or test commands. Record relevant paths after inspection. The following bootstrap gates define the minimum roadmap; expand child work based on the actual repository.

### PROD-000 — Baseline and inventory
- Owner: Lead Programmer (OpenBot) · Dependencies: none · Status: REVIEW
- Objective: determine what exists, what is approved and what is genuinely unfinished.
- [ ] Fetch remote default branch; record exact SHA, branch, toolchain, worktree state.
- [ ] Inspect source tree, specifications, README, CI definitions, open issues/PRs, existing task lists and recent releases.
- [ ] Map each approved requirement to implementation paths, tests, known issues and current evidence; classify verified/partial/unverified/missing without assuming absence.
- [ ] Add individual child task records for gaps and outstanding obligations, retaining existing IDs/references.
- [ ] Verify every approved requirement is represented, dependencies have no cycles, no duplicate tasks exist, and README mirror matches tracker.
- Evidence: `docs/research/prod-000-baseline-inventory.md` on branch `prod-000-baseline-inventory` (base `main` `227359fec`, fetched 2026-12-15): baseline record, tree/test inventory, CI state, open PR/issue record, SPEC P0/P1/P2 → code/test map, hardware-block list, tracker reconciliation notes (merged PRs #32/#33/#36/#37 vs stale REVIEW statuses — orchestrator to reconcile), and gap records PROD-040.40–.43 added below. Checkboxes stay unchecked until integration per the status meanings. Acceptance: another agent can select a ready task without guessing. Rollback: documentation revert only.

### PROD-010 — Scope and acceptance
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-000 · Status: REVIEW
- [ ] Compare approved specification, current code, user requests and issue scope; record contradictions and non-goals.
- [ ] For each deliverable create a child task with inputs, outputs, intended behavior, files/interfaces, ordered implementation steps, exact acceptance tests, dependencies, risk and rollback.
- [ ] Prioritize security/data-loss blockers before feature work; sequence dependencies and independent tasks.
- [ ] Review requirements against source evidence; obtain owner decision where scope materially conflicts.
- Evidence: `docs/research/prod-010-scope.md` on branch `prod-010-scope` (stacked on `prod-000-baseline-inventory` @ `8a5bf4d`; merge PR #45 first): P0/P1/P2 reconciled against code (quick sets, adapter-speed control, dash skins, grouped picker verified present; diagnostics tabs recorded as superseded by the 0.1.19 owner-directed UI), fleshed-out child records PROD-040.40/.41/.43, issue↔PR mapping (#26→#40, #30→#41, #31→#42, #34→Codex), non-goals reaffirmed, security/data-loss sweep (no new blockers beyond the already-fixed ScanRecorder prune defect), and two owner decisions flagged via the Lead: SPEC "8 card styles" vs §6/code's 4; diagnostics-tabs supersession. Acceptance: no unspecified required behavior or unresolved release-blocking scope ambiguity — the flagged items are owner decisions, not agent-side ambiguity.

### PROD-020 — Reproducible baseline
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-000 · Status: REVIEW
- [ ] Identify pinned toolchains, package managers, lockfiles, CI runners and required environment variables; never record secret values.
- [ ] Reproduce dependency restore and clean build using documented commands; capture versions and exit status.
- [ ] Run lint/format/static analysis, unit/integration suites and CI-equivalent checks; record existing failures individually.
- [ ] Create remediation children for blockers; do not hide failures or relax thresholds.
- Evidence: `docs/research/prod-020-baseline.md` on branch `prod-020-baseline` (base `227359fec`, run 2026-12-15): exact commands, exit codes and counts — obd_core 518 tests + analyze clean, serial_ffi 5 pass/9 skip + analyze clean, app analyze clean + suite 248 pass/3 skip after fix (first run 247+3+1 fail), tools 5 tests OK. The one pre-existing app failure (ScanRecorder hardcoded `/` paths — the 20-capture prune silently disabled on Windows) is fixed in this branch with verification; the only non-zero exit is the documented Windows Developer Mode symlink limitation (`flutter pub get`), which does not affect analyze/test or CI. Acceptance: required baseline checks pass, or gate remains blocked with linked failure tasks.

### PROD-030 — Architecture and resilience
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-010, PROD-020 · Status: REVIEW
- [x] Map modules, interfaces, data flows, boundaries, concurrency and error ownership.
- [x] Inspect failure paths, lifecycle, cleanup, input validation and state transitions; create targeted defect tasks.
- [x] Test contracts, malformed input, timeout/cancellation, retries, restart and resource cleanup as applicable.
- Evidence: `docs/research/prod-030-architecture.md` on branch `prod-030-architecture` (stacked on `prod-010.1-research-tracking`; merge #45 → #47 → #48 → this): module map and boundaries (obd_core imports nothing from the app; public surface via `obd_core.dart`), core interfaces verified (`ObdTransport`, `ElmSession` command chain/timeouts/prompt recovery/`dispose` cleanup, dongle path, `ServiceStep.isRead` service-id gate, `VehicleRepository` `ConnState` machine + bounded reconnect), failure-path table with test evidence, defect sweep (no new blocking defect; ScanRecorder prune fixed in PROD-020 `76f5aee`; PROD-030.1/.2 resilience items are Codex-owned PR #33, REVIEW — referenced, not duplicated), contract-test coverage map over the 518 obd_core tests. Acceptance: interfaces and resilience requirements verified with no unresolved blocking defect — full closure pending Lead review of PR #33.

### PROD-040 — Functional implementation
- Owner: agent (feature/native-dongle session) · Dependencies: PROD-010, PROD-020, PROD-030 · Status: IMPLEMENTING
- [ ] Expand each outstanding approved requirement into its own child task with actual code locations and exact acceptance cases.
- [ ] Claim children independently; reproduce failures, add tests, implement small slices and push each verified checkpoint.
- [ ] Verify positive, negative, boundary and regression behavior; update user-facing docs and compatibility notes.
- [ ] Independently review each child, resolve findings and integrate through PR.
- Evidence: linked child PRs, test results and requirement coverage. Acceptance: every required child integrated and verified; no placeholder feature implementation.

### PROD-030.1 — Recover ELM prompt after timeout
- Owner: Codex · Status: REVIEW
- Acceptance and dependencies: ELM session and handshake tests. Reproduce late RPM reply reaching speed request; wait one second for prompt or close link. Preserve initial reset retry. Verify split reply, queued requests, missing prompt and disconnect.
- Branch: codex/prod-030-040-diagnostics · Base: 8bbdf513b94d36f2992a88df9d87c1e6b2769945.
- Checks: dart analyze and dart test in obd_core; flutter analyze and flutter test --exclude-tags shots in app; diff and independent review. Rollback: revert the task commits.
- Evidence (2026-12-08 UTC): Red-first: a late RPM reply reached the queued speed request. The corrected test proves the queued request receives its own reply and a missing prompt closes the link. Windows `dart test` passed 443 and `flutter test --no-pub --exclude-tags shots` passed 227 with 3 skipped. Both analyzers passed. Windows build was blocked by Flutter symlink support.
- Handover: [draft PR #33](https://github.com/walladanger/Revline/pull/33), tested code revision `b991063`. Independent review remains pending.


### PROD-030.2 — Validate complete ISO-TP responses
- Owner: Codex · Status: REVIEW
- Acceptance and dependencies: ELM response parser and handshake tests. Reject incomplete or out-of-order payloads by ECU and validate numbered CAN responses. Preserve valid peers, raw traffic and legacy framing.
- Branch: codex/prod-030-040-diagnostics · Base: 8bbdf513b94d36f2992a88df9d87c1e6b2769945.
- Checks: dart analyze and dart test in obd_core; flutter analyze and flutter test --exclude-tags shots in app; diff and independent review. Rollback: revert the task commits.
- Evidence (2026-12-08 UTC): Red-first: both headered and numbered headerless regressions emitted invalid data. Both pass after the fix. Windows `dart test` passed 443 and `flutter test --no-pub --exclude-tags shots` passed 227 with 3 skipped. Both analyzers passed. Windows build was blocked by Flutter symlink support.
- Handover: [draft PR #33](https://github.com/walladanger/Revline/pull/33), tested code revision `b991063`. Independent review remains pending.


### PROD-040.10 — Read live KW1281 measuring blocks over KKL
- Owner: Codex · Status: BLOCKED
- Acceptance and dependencies: K-line session and module screen. Reopen the selected ECU, verify 030-906-032E, decode group 002 at 1 Hz, release the port. Validate published values in fixtures and match a physical ECU before claiming hardware support.
- Branch: codex/prod-030-040-diagnostics · Base: 8bbdf513b94d36f2992a88df9d87c1e6b2769945.
- Checks: dart analyze and dart test in obd_core; flutter analyze and flutter test --exclude-tags shots in app; diff and independent review. Rollback: revert the task commits.
- Evidence (2026-12-08 UTC): The published values, reopen and wrong-module paths pass with the K-line simulator. An authorized matching ECU and reference-scanner comparison are pending. Windows `dart test` passed 443 and `flutter test --no-pub --exclude-tags shots` passed 227 with 3 skipped. Both analyzers passed. Windows build was blocked by Flutter symlink support.
- Handover: [draft PR #33](https://github.com/walladanger/Revline/pull/33), tested code revision `b991063`. Independent review remains pending.


### PROD-040.11 — Identify one Ford MS-CAN module
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Depends on PR #29 hardware evidence and core fixes. Need a verified module and redacted identity response from an authorized vehicle.

### PROD-040.12 — Identify one GM SW-CAN module
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Depends on PR #29 hardware evidence and core fixes. Need a verified module and redacted identity response from an authorized vehicle.

### PROD-040.13 — Verify legacy Ross-Tech HEX-USB wake-up
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Need an exact legacy adapter and Windows driver with authorized KW1281 bench access.

### PROD-040.14 — Verify VasyaDiagnost wake-up
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Depends on assisted wake-up interface and a verified Vasya device/driver pair.

### PROD-040.15 — Pilot read-only BMW and MINI diagnostics
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Need one authorized chassis with verified transport and ECU identity, stored fault and live measurement evidence.

### PROD-040.16 — Pilot preOBD custom telemetry
- Owner: unassigned · Status: BLOCKED
- Acceptance and dependencies: Need an exact board and firmware with verified encodings and reuse permission if importing upstream material.

### PROD-010.1 — Track remaining diagnostic research opportunities
- Owner: Lead Programmer (OpenBot) · Status: REVIEW
- Acceptance and dependencies: MIB2 read-only inventory, ODIS/VCP dataset rights and use case, offline replay, and driver-ID trip-level validation.
- Evidence: `docs/research/prod-010-1-research-opportunities.md` on branch `prod-010.1-research-tracking` (stacked; merge after #45 and #47): all four opportunities tracked with existing related infrastructure, gaps, and the decision/access each needs. No repo source exists for the item names (repo-wide grep 2026-12-15 — stated in the doc); ODIS/VCP rights and the driver-ID meaning need owner input via the Lead, MIB2 needs hardware/access, offline replay largely exists as test infrastructure pending a productize decision. Nothing implemented.

### PROD-040.1 — Brand-agnostic UDS module scan
- Parent / requirement / issue: PROD-040; "any dongle or cable, like Car Scanner" (README promise, `REVLINE_JustWorks_Plan.md`); `docs/SPEC.md` P2 multi-module scan.
- Priority / owner / status / dependencies: P1 / agent (feature/native-dongle session) / REVIEW / PROD-030.
- Branch / base SHA / latest remote checkpoint / PR: `feature/native-dongle` / `3a1a5c5` / `dce8f29` / draft PR #32.
- Scope: read-only UDS probe of the eight standard `7E0–7E7` pairs, optional functional `7DF` tester-present probe, standard identification DIDs, and a fault-memory fallback chain. Non-goals: non-`7Ex` ids (Toyota `7Ax`, BMW `6xx`), 29-bit CAN, session change, security access, any write.
- Current behavior and reproduction: `scanUdsModules` only probes the VAG table in `module_scan.dart`, so a non-VAG car returns nothing.
- Expected behavior and measurable acceptance: on the demo car the generic scan finds `7E0` and `7E1` with part number, software version and system name, reports `7E2–7E7` as absent, and restores `7DF` so Mode 01 polling still works afterwards.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/uds/generic_scan.dart` (new), `module_scan.dart` (`ModuleResult` VIN/serial/supplier fields), `obd_core.dart` export, `test/generic_scan_test.dart` (new).
- Implementation:
  - [x] Inspected `module_scan.dart`, `elm_session.dart` and the demo ELM.
  - [x] Regression test written first for the generic scan (`generic_scan_test.dart`).
  - [x] Implemented `GenericUdsTarget`, `GenericScanOptions`, `parseGenericDtcs`, `scanGenericUdsModules`.
  - [x] Exported from `obd_core.dart`.
  - [x] Committed/pushed: pending first push of this checkpoint.
- Test plan:
  - [x] `dart analyze` → No issues found.
  - [x] `dart test` (whole package) → 464 passing, including 6 in `generic_scan_test.dart`.
  - [ ] Real adapter + real vehicle — not run; hardware evidence cannot come from the simulator.
- Acceptance:
  - [x] Criterion 1: no make-specific address table is consulted; demo scan passes (evidence below).
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Evidence: 2026-12-07 local Windows; `C:\Users\Warwick\dart-sdk\dart-sdk\bin\dart.exe`; `dart analyze` "No issues found!"; `dart test` "+464: All tests passed!"; code base SHA `3a1a5c5`.
- Risks / rollback: an absent module costs one `presenceTimeout`; default 800 ms × 8 ≈ 6.4 s on a car that ignores the probe. Rollback: delete the new file and its export.
- Blockers / open defects: none. Real-car verification outstanding.
- Handover: next action — open the PR for this branch, then author clean-room brand packs on `UdsProfile` (PROD-040.2).

### PROD-040.2 — Pack-driven brand UDS profile
- Parent / requirement / issue: PROD-040; `docs/SPEC.md` P2 brand packs; decision that brand support is data, not per-make Dart.
- Priority / owner / status / dependencies: P1 / agent (feature/native-dongle session) / REVIEW / PROD-040.1.
- Branch / base SHA / latest remote checkpoint / PR: `feature/native-dongle` / `3a1a5c5` / `dce8f29` / draft PR #32.
- Scope: a pack schema section (`uds` + existing `modules` rows) that supplies probe targets, DTC read chain, identification DIDs and read-only manufacturer live DIDs with scaling. Non-goals: security access, coding, adaptation writes, DTC text databases copied from a third party.
- Current behavior and reproduction: `DataPack` parsed DTC/models/adaptation/etc. but no scan profile, so every make needed code.
- Expected behavior and measurable acceptance: a synthetic pack declaring `modules` rows and `uds` values yields a `UdsProfile` whose targets default `rx = tx + 8`, whose chain/DIDs parse from hex strings, whose live values scale, and whose empty fields fall back to the generic defaults; a pack with neither section yields `uds == null`.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/uds/brand_pack.dart` (new), `lib/src/packs/data_pack.dart` (`DataPack.uds`), `lib/obd_core.dart`, `test/brand_pack_test.dart` (new).
- Implementation:
  - [x] Inspected `DataPack` and the existing `modules` row format.
  - [x] Regression test written first (`brand_pack_test.dart`).
  - [x] Implemented `BrandLivePid`, `UdsProfile.parse`, `UdsProfile.scanOptions`, `DataPack.uds`.
  - [x] Hex-string ids (`"7E0"`, `"F190"`) accepted as documented.
  - [x] Added `UdsProfile.fromScan` / `toJson` so a pack is generated from the owner's own scan rather than a copied address table (only answered CAN pairs, only the identification DIDs that returned a value).
  - [x] Committed/pushed: `1a3f846` plus the seed-profile commit on draft PR #32.
- Test plan:
  - [x] `dart analyze` → No issues found.
  - [x] `dart test test/brand_pack_test.dart test/generic_scan_test.dart` → all passing; full suite 464.
  - [ ] Authoring the first real brand packs against real vehicles — not started (see PROD-040.2.a backlog).
- Acceptance:
  - [x] Criterion 1: pack values drive `GenericScanOptions`; missing values fall back (evidence below).
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Evidence: 2026-12-07 local; `dart test` → "+464: All tests passed!"; `dart analyze` clean; base SHA `3a1a5c5`.
- Risks / rollback: a pack with a wrong `tx` only wastes a probe (read-only). Rollback: drop the `uds` key from packs; parser returns null.
- Blockers / open defects: no clean-room content yet for any specific make — pack content must be derived from public standards or own measurements, never from Car Scanner/CaRPM tables.
- Handover: next action — author 3–4 packs (e.g. VAG, Toyota, Ford, Hyundai/Kia) from public address ranges, marking confidence per row.
- Update 2026-12-07: seed-from-scan added (`fromScan`/`toJson`), so the pack content comes from a measured car. Full suite now 469 passing. Authoring the first real packs still needs a scan of each car; no addresses were invented.
- Update 2026-12-15: `BrandLivePid`/`UdsProfile` gained a `models` list (VIN chars 7–8) so a live PID can be scoped to one platform instead of every car the pack covers; added `UdsProfile.livePidsFor(vin)`. Merged PR #38, with the first model-gated data (10 CC-only PQ35 signals) in the companion `revline-data-pack#1` (merged). Full `obd_core` suite 528 passing. Not in that PR, tracked separately: PROD-040.46 (an app screen that actually shows these pack-declared live values) and PROD-040.45 (nullable `min`/`max` on `BrandLivePid`, matching `DataObjectSpec`).

### PROD-040.3 — Mode 06 and Mode 05 read-only support
- Parent / requirement / issue: PROD-040; gap found in the protocol audit (no Mode 05/06 in `obd_client.dart`).
- Priority / owner / status / dependencies: P2 / agent (feature/native-dongle session) / REVIEW / PROD-040.1.
- Branch / base SHA / latest remote checkpoint / PR: `feature/native-dongle` / `3a1a5c5` / `dce8f29` / draft PR #32.
- Scope: decode and read Service `$06` on both CAN and non-CAN, decode and read Service `$05` on non-CAN only, and expose passive reads through `ObdClient`. Non-goals: Service `$08` actuation, any `$2E`/`$31` write, Mode 05 on CAN (not defined by J1979).
- Current behavior and reproduction: `ObdClient` handled modes 01/02/03/04/07/09/0A; `$05`/`$06` requests would fall through as unknown commands.
- Expected behavior and measurable acceptance: CAN `46 MID [TID UAS V V MIN MIN MAX MAX]` parses to 16-bit values/limits with the appendix-E scaling applied only where verified; non-CAN `46 TID [CID V V LIMIT LIMIT]` parses with the CID bit-7 limit type; `45 TID sensor V [MIN MAX]` parses with limits optional for constant TIDs `$01–$04`; `$05` refuses to run on CAN.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/monitors/service_06.dart`, `service_05.dart`, `uas.dart` (all new), `obd_client.dart` (`discoverMode06Monitors`, `readMode06Records`, `readMode05Tids`, `readMode05Results`), `lib/obd_core.dart`, `test/mode_05_06_test.dart` (new).
- Implementation:
  - [x] Transcribed the message tables from a public copy of SAE J1979 APR2002 (§5.5/§5.6 and §6.6, tables 55–71 and 153–164), then wrote the decoders from those tables.
  - [x] Regression tests written first for both layouts and the UAS ladder.
  - [x] Implemented parsers, readers and client wrappers.
  - [x] Verified each UAS scale against the standard's printed maximum (scale × 65535); unknown/signed ids stay raw.
  - [x] Committed/pushed: pending first push of this checkpoint.
- Test plan:
  - [x] `dart test test/mode_05_06_test.dart` → 15 passing.
  - [x] `dart test` (whole package) → 464 passing; `dart analyze` clean.
  - [ ] Real car: a CAN car answering `$06` and a K-line car answering `$05` — not run.
- Acceptance:
  - [x] Criterion 1: byte layouts match the standard's tables; CAN widths are fixed 16-bit, not length-derived (evidence below).
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Evidence: 2026-12-07 local; `dart analyze` clean; `dart test` "+464: All tests passed!"; standard source: `gov.law.sae.j1979.2002` full text, §§5.5, 5.6, 6.6 and Appendix E (public archive copy).
- Risks / rollback: an ECU that pads with a non-zero byte could confuse the record splitter; padding is trimmed only for `00`/`AA`. Rollback: remove the four client methods and the new directory.
- Blockers / open defects: UAS ids `$0A` and above and the whole signed range are reported raw until transcribed and checked; Mode 05 per-TID units (Appendix C) are not encoded yet.
- Handover: next action — transcribe Appendix E `$0A–$2F` with the same max-value check, then wire a monitor screen.

### PROD-040.4 — K-line fast init in the module scan
- Parent / requirement / issue: PROD-040; gap from the protocol audit — many ISO 14230-4 / late KWP2000 ECUs only accept fast init, and the K-line scan only did the 5-baud wake.
- Priority / owner / status / dependencies: P2 / agent (feature/native-dongle session) / REVIEW / PROD-040.1.
- Branch / base SHA / latest remote checkpoint / PR: `feature/native-dongle` / `3a1a5c5` / `dce8f29` / draft PR #32.
- Scope: ISO 14230-2 fast init (TIdle ≥ 300 ms, TiniL 25 ms low, first StartCommunication bit at TWuP = 50 ms), wiring it into `scanKLineModules` ahead of the 5-baud wake with a fallback, and refusing to throw when nothing answers. Non-goals: AccessTimingParameter negotiation, K-line OBD Mode 01–0A over KWP, any write or security access.
- Current behavior and reproduction: `KLinePort.fastInit` existed but returned `(kb1, kb2)` only and was never called by the scan, so a fast-init-only ECU was reported absent after a 2.7 s 5-baud attempt.
- Expected behavior and measurable acceptance: a fast-init-only KWP2000 module is found with `channel = '0x01, fast init'` in under one second (5-baud costs ≥ 2 s per absent address); a KW1281 module still falls back to the 5-baud wake; `fastInit: false` keeps the old path; the inverted-key-byte exchange is **not** sent after fast init (it belongs to the 5-baud sequence only).
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/kline/kline_port.dart` (`fastInit` now returns `KLineInit?`, flush before the pulse), `lib/src/kline/kline_scan.dart` (`fastInit` option, fast-first order, channel text), `test/kline_test.dart`.
- Implementation:
  - [x] Verified the sequence and timing against a public copy of ISO 14230-2 / SSF 14230-2 (§5.1.2.2, table 5: TiniL 25 ± 1 ms, TWuP 50 ± 1 ms) and the OBD Clearinghouse K-line description.
  - [x] Regression tests written first for fast-init-only and 5-baud-only cases.
  - [x] Implemented the return type, timing tidy-up and scan integration.
- Test plan:
  - [x] `dart test test/kline_test.dart` → 15 passing.
  - [x] `dart test` (whole package) → 467 passing; `dart analyze` clean.
  - [ ] Real KKL cable on a fast-init ECU — not run.
- Acceptance:
  - [x] Criterion 1: fast init used first, fallback intact, no throw on silence (evidence below).
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Evidence: 2026-12-07 local; `dart analyze` clean; `dart test` "+467: All tests passed!"; base SHA `3a1a5c5`, checkpoint `dce8f29`.
- Risks / rollback: a cable that cannot hold a 25 ms break (some USB-serial bridges) will fail fast init and fall back to 5-baud, costing ~0.5 s per address. Rollback: pass `fastInit: false`, or revert the scan call.
- Blockers / open defects: bit-banged break timing over USB-serial is probabilistic on real hardware; retries are not implemented.
- Handover: next action — real-cable timing check, then the monitor/scan UI wiring.

### PROD-040.17 — ISO-TP sequence checks and per-ECU PID reads
- ID note (2026-12-12): renumbered from PROD-040.5 after main assigned that ID to Ford MS-CAN, GM SW-CAN and ELM329 support.
- Parent / requirement / issue: PROD-040; owner request (2026-12-12) to bring the useful parts of `obd2_kit` (github.com/AbdeldjalilChougui/obd2_kit @ `24a3016f3cf88ea394b43182b71733ea91be7908`, v0.1.0) into Revline. Owner chose porting the gains into `obd_core` over adding the package, because `obd_core` already has the multi-transport layer and runs UDS / K-line / TP20 that `obd2_kit` (J1979-only) cannot.
- Priority / owner / status / dependencies: P2 / agent (obd2_kit-gains session) / IMPLEMENTING / none.
- Branch / base SHA / latest remote checkpoint / PR: `feat/prod-040.5-obd2-kit-gains` / `c4a001a` / see PR / draft PR (this change).
- Scope: (1) reject ISO 15765-2 consecutive frames whose sequence number is wrong (gap, repeat, reorder; F→0 wrap allowed) and the ELM headerless `0:`/`1:` segment-index equivalent; (2) `ObdClient.readPidAll(PidDef)` returning one reading per ECU, engine ECU first, plus an optional `PidReading.ecu`. Non-goals: adding `obd2_kit` as a dependency, changing `readPids` (still first answer per PID), UI changes, any transport change.
- Current behavior and reproduction: `_reassembleIsoTp` appended every consecutive frame regardless of its sequence nibble, so a lost or repeated frame produced a full-length but corrupt message (e.g. a wrong VIN). `readPids` keeps only the first ECU's answer, so a second module's value for the same PID was unreachable.
- Expected behavior and measurable acceptance: a broken sequence drops that ECU's message only (logged at WARNING on `revline.elm`), other ECUs in the same reply are unaffected, a later first frame starts clean, the F→0 wrap reassembles; incomplete CAN messages are dropped as on main; `readPidAll` returns `{ecu: reading}` sorted 11-bit before 29-bit then by id, `{}` on `NO DATA`, skips malformed ECUs, throws non-benign `ElmException`, refuses computed PIDs without sending anything.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/elm/elm_response.dart`, `packages/obd_core/lib/src/obd_client.dart` (additive: `PidReading.ecu`, `compareEcuIds`, `readPidAll`), `test/isotp_sequence_test.dart`, `test/read_pid_all_test.dart`, `docs/obd2_kit-comparison.md`.
- Implementation:
  - [x] Verified `obd2_kit`'s frame parser behaviour and API at the pinned commit.
  - [x] Sequence tests written first: 6 of 12 failed on `c4a001a` for the intended reason (corrupt message returned).
  - [x] Implemented sequence checks (headered and headerless) and `readPidAll`.
- Test plan:
  - [x] `dart test` in `packages/obd_core` → 491 passing; `dart analyze` clean.
  - [ ] `flutter analyze` and `flutter test --exclude-tags shots` in `app/` — see PR.
  - [ ] Real adapter on a multi-ECU CAN car — not run (no hardware available to this agent).
- Acceptance:
  - [x] Sequence and per-ECU criteria covered by unit tests.
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Risks / rollback: an adapter that reorders or duplicates frames on the wire will now lose that message instead of returning garbage; callers already handle a missing reply. Rollback: revert the two `elm_response.dart` hunks.
- Blockers / open defects: none known.
- Handover: next action — owner review; hardware check on a car with more than one emissions ECU.
- Merge checkpoint (2026-12-12 UTC): reconciled with main `54ffb31`; main's rejection of incomplete CAN messages is retained. Targeted `dart test test/isotp_sequence_test.dart test/read_pid_all_test.dart test/handshake_test.dart`, `dart analyze`, and app `flutter analyze` could not run (SDKs unavailable, exit 127); CI and independent review remain pending.
- Verification of merge head `4550880` (2026-12-12 UTC, Linux, Flutter 3.50.1 / Dart 3.14.0): `dart test` in `packages/obd_core` → 518 passing; `dart analyze` clean; app `flutter analyze` clean; `flutter test --exclude-tags shots` → 230 passing, 1 skipped. Independent review and hardware checks remain pending.

### PROD-040.5 — Ford MS-CAN, GM SW-CAN and ELM329 protocol support
- Owner: Codex · Status: BLOCKED · Dependencies: existing ELM session and transport support. The production baseline gates remain open.
- Branch: codex/can-adapter-support · Base: 8bbdf513b94d36f2992a88df9d87c1e6b2769945.
- ID note (2026-12-11): renumbered from PROD-040.1, which main assigned to the brand-agnostic UDS scan when PR #32 merged. Both records are kept.
- Scope: explicit adapter configuration for Ford 125 kbit/s MS-CAN and GM 33.3 kbit/s single-wire GMLAN, standard HS-CAN regression checks, and ELM329 user protocol selection. Manufacturer module maps are a separate deliverable.
- Current behavior: the protocol picker exposes standard OBD-II and ELM327 user slots only.
- Acceptance: verify ordered configuration and reset recovery, reject unsupported commands, keep secondary-bus sessions usable in Terminal without Mode 01 traffic, and preserve standard automatic OBD-II behavior. Verify on representative hardware before declaring compatibility.
- Code paths: obd_core ELM session and protocol model, app connection picker and vehicle repository.
- Checks: dart test and dart analyze in packages/obd_core, Flutter analysis and tests in app, then hardware checks and independent review.
- Rollback: revert the feature branch changes. No vehicle or adapter firmware updates.
- Evidence (2026-12-08 UTC, Windows, code revision `6ac2b91`): `dart analyze` and `flutter analyze --no-pub` passed. `dart test` passed 448 tests. `flutter test --no-pub --exclude-tags shots` passed 226 tests with 3 skipped. `git diff --check` passed. `flutter build windows --no-pub` stopped because Flutter requires symlink support.
- Handover: [draft PR #29](https://github.com/walladanger/Revline/pull/29). Bench or vehicle checks for both secondary buses and representative ELM327/ELM329 hardware, plus independent review, remain pending.

### PROD-040.24 — Verify the TP2.0 read-only module scan on a real car
- ID note (2026-12-14): renumbered from PROD-040.17, which main gave to the ISO-TP work when PR #36 merged first.
- Parent / requirement / issue: PROD-040; owner question 2026-12-13 "Do we have full TP 2.0 fully working?"; `Revline-iCarsoft-FINDINGS` (A5: 13 TP2.0 modules, CC: 13).
- Priority / owner / status / dependencies: P1 / Warwick (hardware run), Claude (analysis) / BLOCKED / PROD-040.18 (capture tool) optional.
- Scope / non-goals: run the read-only module scan (UDS then TP2.0: `1A 9B` / `22 F187…`, `18 00 FF 00`, close) on the A5 and the CC with an ELM327 (USB first, then the BLE IOS-Vlink); compare with the iCarsoft scans. Non-goals: any write, live data.
- Current behavior: proven only against simulators and replays of the owner's iCarsoft traces (`tp20_*_test.dart`, `vag_module_map_test.dart`: 151 tests pass on `54ffb31`); never run on a car.
- Expected behavior and measurable acceptance: A5 shows 18 answering modules (5 UDS + 13 TP2.0) with part numbers matching the iCarsoft scan; CC shows 23 (10 UDS + 13 TP2.0); OBD polling works after the scan. Capture file from PROD-040.18 attached (redacted).
- Risks: BLE latency vs the module's ~100 ms ACK window (T1); clones without `ATCRA` / `ATCF` / `ATV1` / `ATCFC`.
- Blockers: needs the owner at the car. Handover: steps given to the owner 2026-12-13 (Settings → Debugging & logging → TP2.0 scan & record).

### PROD-040.18 — TP2.0 scan & record
- Parent / requirement / issue: PROD-040; owner request 2026-12-13 "Can we add a TP2.0 scan and record function within settings?"; picked *Scan + full capture*.
- Priority / owner / status / dependencies: P1 / Claude / REVIEW / none.
- Branch / base SHA / PR: `feature/prod-040.18-tp20-scan-record` / `54ffb31` / PR to be opened.
- Scope / non-goals: one tap runs `VehicleRepository.scanModules()` with the debug log on Verbose for the run, writes every log record of the run plus diagnostics and one result line per module to `debug/tp20-scan-YYYYMMDD-HHMMSS.log` (debug-log line format, so export redaction applies), restores the level, lists earlier captures, shares capture + current debug log as a zip. Non-goals: live data from modules, writes.
- Affected code paths: `app/lib/data/services/log/scan_recorder.dart`, `capture_file*.dart`, `app/lib/ui/features/debuglog/tp20_scan_view.dart`, `app/lib/main.dart` (provider).
- Evidence (2026-12-13 UTC, Linux cloud workspace, Flutter 3.50.1): `flutter analyze` clean; `flutter test --exclude-tags shots` 242 passed, 1 skipped; obd_core `dart test` 496 passed.
- Review (2026-12-13 UTC): one independent reviewer (fresh agent) checked the whole branch at `1361cce`: 1 blocking (recorder stuck `running` when the folder or write failed), should-fix: no guard against a concurrent Codes scan, back unhandled on the wide layout, back didn't close the header panel, scan page list/double tap, missing failure/navigation tests; nits: uncapped format errors, captures outside the size cap, transcripts list not refreshing, no CAN check. All fixed in the follow-up commit (captures capped at 20; the recorder refuses non-CAN cars and concurrent scans). Re-run: `flutter analyze` clean; `flutter test --exclude-tags shots` 250 passed, 1 skipped. Still open: the user's level change during a run is overwritten on restore (nit, accepted).
- Test plan: `flutter test test/tp20_scan_record_test.dart` (recorder on the demo car: capture content, TP2.0 modules found, level restored, refused when not connected; page: start disabled without a car).
- Risks / rollback: a scan holds the adapter like the Codes scan does; revert the branch.

### PROD-040.19 — Settings → Debugging & logging
- Parent / requirement / issue: PROD-040; owner request 2026-12-13 "Create a debugging and logging sub menu in settings"; picked debug log + Copy diagnostics, Terminal + transcripts, recording settings; *move, no duplicates*.
- Priority / owner / status / dependencies: P2 / Claude / REVIEW / PROD-040.18.
- Branch / base SHA / PR: `feature/prod-040.18-tp20-scan-record` / `54ffb31` / PR to be opened.
- Scope: new page `app/lib/ui/features/debuglog/debug_menu_view.dart` (Debug log, Copy diagnostics, TP2.0 scan & record, Terminal as a pushed page, saved terminal transcripts, *Stop recording when the engine is off*); Settings → Data's Debug log row becomes *Debugging & logging*; removed from More (Terminal tile, Copy diagnostics), Settings → Behaviour (auto-stop switch) and the desktop sidebar (Terminal).
- Test plan: `flutter test test/tp20_scan_record_test.dart test/debug_log_view_test.dart`.
- Rollback: revert the branch.

### PROD-040.20 — TP2.0 live data (measuring blocks)
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.24.
- Scope: KWP2000 `21 xx` measuring groups over TP2.0 as live data for a chosen module; the CC engine's 30+ groups are in the replay fixture. Acceptance: values match VCDS/iCarsoft on the same group on a real car.

### PROD-040.21 — Clear fault memory over TP2.0
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.24.
- Scope: KWP `14 FF 00` on a TP2.0 module behind the write gates (ignition, engine off, battery) and a confirmation. Acceptance: codes cleared on a real module, re-read shows the result.

### PROD-040.22 — TP2.0 service functions
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.24, PROD-040.21, a verified procedure per function.
- Scope: CC electronic parking brake (TP2.0 0x19), battery regulation (0x33). Only `verified` procedures run on a real car; no copied paid or SecurityAccess sequences.

### PROD-040.23 — TP2.0 adaptations and coding
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.22.
- Scope: read adaptation channels and long coding over TP2.0 first; any write behind the agent/coding write toggle and a verified procedure.

### PROD-040.35 — VAG live values from an OBDb-derived pack
- Parent / requirement / issue: PROD-040, PROD-040.2 (pack-driven UDS profile); owner request 2026-12-14 (project thread "Survey VW/OBD repos for Revline": survey of 21 reference repos, owner chose "VAG PID catalogue" first). Survey and plan: project files `repo-survey/vag-obd-repo-survey.md`, `repo-survey/vag-pid-catalogue-plan.md`.
- Task ID note: first proposed as PROD-040.25; renumbered to PROD-040.35 on merge with main, where PROD-040.25–.34 belong to the Codex desktop-CAN work.
- Priority / owner / status / dependencies: P2 / Claude / REVIEW / PROD-040.2.
- Branch / base SHA / PR: `feat/prod-040.25-vag-pack-live` / `227359f` / draft PR (this change).
- Scope: (a) `BrandLivePid` gains optional per-row `tx`/`rx`, `session`, `group`, `id`, `years` and the OBDb bit layout (`bix` MSB-first, `len`, `signed`, `lsbFirst`, `mul`/`div`/`add`, `min`/`max` clamp, `map` state texts); old `{bytes, scale, offset}` rows decode as before. (b) `readBrandLive` reads rows module by module with `22 DID`; `10 03` … `10 01` only around rows that declare session 03; NRCs reported per row; adapter restored to 7DF. Only services `10` and `22` (`readBrandLiveServices`). (c) `tools/obdb_to_pack.py` converts OBDb model repos (`signalsets/v3/default.json`) for one model year into a `revline-pack` with `uds.live` rows and the CC BY-SA 4.0 credit in `meta.notice`. Non-goals: app UI (follow-up), bundling or committing OBDb data, TP2.0/K-line live values (PROD-040.20), nullmin/nullmax.
- Licensing: Revline is MIT; OBDb data is CC BY-SA 4.0, so it lives only in generated packs (installed by the user, kept out of the repo and app build as `data_pack.dart` already requires). The converter's test fixture is synthetic. ConnorHowell/vag-uds-ids (no licence) was not used.
- Expected behavior and measurable acceptance: OBDb test vectors decode to OBDb's expected values; legacy rows unchanged; per-row session bracket and restore proven on the demo car; converter applies OBDb's model-year filter, skips 29-bit / extended-address / K-line / non-22 commands and duplicates.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/uds/brand_pack.dart` (`BrandLivePid` fields, `decodeText`, `appliesTo`, `toJson`), `lib/src/uds/brand_live.dart` (new: `readBrandLive`, `BrandLiveReading`), `lib/obd_core.dart`, `lib/src/demo/demo_elm.dart` (extended-session-only DID `11BE` on 7E0, `udsSession` test hook), `test/brand_live_test.dart` (new), `tools/obdb_to_pack.py`, `tools/test_obdb_to_pack.py`, `tools/testdata/obdb_sample/`.
- Implementation:
  - [x] Tests written first (`brand_live_test.dart`); failed to compile on `227359f` for the missing API.
  - [x] `BrandLivePid` bit-level decode and new row fields; `readBrandLive`; converter with unit tests.
  - [ ] App surface for pack live values — follow-up PROD-040.35.1.
- Test plan:
  - [x] `dart test` in `packages/obd_core` → 532 passing; `dart analyze` clean (Dart 3.14.3, Linux).
  - [x] `python3 -m unittest discover -s tools -p test_obdb_to_pack.py` → 4 passing.
  - [x] Off-repo cross-check: all 7,717 OBDb mode 22 test cases for Audi-A5, Volkswagen-CC and Volkswagen-Golf decoded with `BrandLivePid` → 9,649 values match OBDb's expected value, 22 differ (one CC dash ambient-temperature signal whose test cases disagree with its own definition, one A5 post-injection signal), 107 expected nulls come from OBDb nullmin/nullmax (not supported yet), 69 vectors unusable.
  - [x] Sample packs generated: Audi A5 2014 → 580 live values on 11 modules; VW CC 2012 → 850 on 5 modules (not committed).
  - [ ] `flutter analyze` / `flutter test` in `app/` — no Flutter SDK in this session; CI.
  - [ ] Real car: read engine oil temperature, gearbox temperature and battery values on the A5 and the CC against VCDS/iCarsoft — owner hardware run.
- Acceptance:
  - [x] Decode and read-path criteria covered by unit tests.
  - [ ] Independent review / CI / merge policy — pending.
  - [x] Tracker and README mirror updated in this change.
- Risks / rollback: read-only; a wrong row costs one request and shows an NRC. `10 03` changes the module's session briefly and is always followed by `10 01`. Rollback: revert the branch; packs without the new keys are unaffected.
- Blockers / open defects: OBDb asks products shipping its data to contact obdb@clutch.engineering before launch — owner decision before any public pack source.
- Handover: next action — owner review; then the live-data screen for pack values and a real-car check.

### PROD-040.35.1 — App: pack live values (Live → Pack)
- Parent / requirement / issue: PROD-040.35; owner chose "Show pack values in the app" (2026-12-14, project thread "Survey VW/OBD repos for Revline"); owner's VW CC is 2014.
- Priority / owner / status / dependencies: P2 / Claude / REVIEW / PROD-040.35.
- Branch / base SHA / PR: `feat/prod-040.25d-pack-live-ui` / `e9ead1d` (PR 39 head) / draft PR stacked on PR 39.
- Scope: (a) `VehicleRepository.readPackLive(group, rows)` runs `readBrandLive` inside `exclusive()` (polling paused), keeps readings by `packLiveKey`, reports errors; cleared on connect; refuses the non-ELM dongle path with a message. (b) Live gets a "Pack" tab only when the active pack has live rows for the car's model year (from the VIN); one card per group with Read / Read again, unit, "22 DID · TX", and plain texts for NRC 31/12/11, 22, 33, 7E/7F. (c) `tools/obdb_to_pack.py --wmi` (repeatable) fills `meta.wmi` so the pack matches the car; `.pack` output is gzipped as `PackRepository.installBytes` expects. (d) One pack for several cars (owner request 2026-12-15, "combine the current data packs"; owner chose rows tagged per car): rows may carry `wmi` (VIN prefixes); `BrandLivePid.appliesTo(year, vin:)` drops rows for other cars; the converter takes `PATH=WAU,WUA` repo arguments, keeps rows that decode the same on every car once and tags the rest. (e) Every VW and Audi (owner request 2026-12-16; owner chose "one VAG pack, rows by model code"): rows may carry `models` / `notModels` (VIN characters 7–8) and OBDb's full year rule (`yearGap`, `yearList`); `--models tools/data/vag_models.json` (OBDb repo → model codes, from NHTSA VIN decoder pages and factory type codes) and no `--year` build one pack for all 77 OBDb VW/Audi models and every year, with each make repo as the fallback for models it has no repo for. Non-goals: continuous polling of pack values, logging/graphs, TP2.0/K-line.
- Licensing: unchanged from PROD-040.35 — no OBDb data in the repo; test packs are synthetic.
- Expected behavior and measurable acceptance: on the demo car, reading a group returns oil 90.0 °C via the extended-session DID and keeps the connection; nothing happens when disconnected; a converter-shaped gzipped pack installs and matches a WAU VIN; widget shows values and NRC texts.
- Affected code paths: `app/lib/data/repositories/vehicle_repository.dart`, `app/lib/ui/features/live/live_view.dart`, `app/lib/ui/features/live/pack_live_view.dart` (new), `app/test/pack_live_test.dart` (new), `tools/obdb_to_pack.py`, `tools/test_obdb_to_pack.py`.
- Test plan:
  - [x] `flutter analyze` → no issues; `flutter test --exclude-tags shots` → 255 passing (Flutter 3.50.1, Linux).
  - [x] `dart test` in `packages/obd_core` → 532 passing.
  - [x] `python3 -m unittest discover -s tools -p test_obdb_to_pack.py` → 9 passing.
  - [x] All-VW/Audi pack: 12,814 rows, 393 KB gzipped; a 2014 US A5 sees 1,449 rows, a 2014 US CC 997 (not committed).
  - [x] Combined A5 + CC 2014 pack: 1,067 rows (363 shared, 217 A5-only, 487 CC-only), not committed.
  - [ ] Real car: A5 2014 and CC 2014 with generated packs — owner hardware run.
- Risks / rollback: read-only, user-triggered; same `10 03`/`10 01` bracket as PROD-040.35. Rollback: revert the branch; the tab hides when no pack rows apply.
- Handover: next action — owner review, then install the sample packs and try them on the cars.

### PROD-040.40 — mDNS discovery for desktop Link pairing
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-010 (scope). (PROD-050 integration verification is an acceptance gate, not a dependency — avoids the .40→050→040 cycle.) Full record: `docs/research/prod-010-scope.md` §6.
- Inputs/outputs: SPEC P1 mDNS discovery; existing Link stack (features/link, link_repository, desktop WS server + QR + token) → desktop advertises and the phone discovers it on the LAN, pairing without QR; the token check is unchanged.
- Steps: platform capability + plugin licence survey (SPEC §7 allowed list) → discovery service with a test stub → connect-sheet entry → loopback integration test (CI-safe) → owner-LAN hardware acceptance (gated; never from mocks, §4.C).
- Acceptance: phone discovers the desktop on the same Wi-Fi and completes a token-checked stream without QR. Risks: iOS multicast entitlements; plugin licence. Rollback: revert the branch; the QR flow is untouched.

### PROD-040.41 — PDF health report export
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-010. (PROD-060 UI verification is an acceptance gate, not a dependency — avoids the .41→060→040 cycle.) Full record: `docs/research/prod-010-scope.md` §6.
- Inputs/outputs: codes + readiness + care + computed values + recent drives from the existing repositories (no new data sources) → one shareable PDF health summary with the same redaction as the debug export.
- Steps: printing/PDF library choice + licence check → report model over the repositories → render + share (share_plus) → fixture-based content/redaction tests → phone + desktop layout review.
- Acceptance: all sections present with supported/unsupported marked, redaction applied, share smoke on Android + desktop. Risks: plugin licence; cross-platform layout drift. Rollback: revert.

### PROD-040.43 — CAN bus monitor: ATMA capture, frame analysis, DBC import
- Owner: unassigned · Status: BACKLOG · Dependencies: reconcile with in-flight PROD-040.28/.29 (codex desktop CAN workspace) before starting; acceptance intentionally TBD until that reconciliation. Full record: `docs/research/prod-010-scope.md` §6.
- Inputs/outputs: SPEC P1 deferred CAN-monitor line → live frame monitor, decode against user-supplied DBC, capture → analysis.
- Steps: reconcile scope with the .28/.29 owner + Repo Lead → design note (`docs/superpowers/specs`) → implement per the reconciled scope → fixture-based tests (recorded frames, no hardware in CI) → owner hardware verification gate.
- Risks: duplicate work; DBC files are user-supplied only (licensing). Rollback: revert. IDs .25–.39 are reserved for in-flight sessions; do not reuse.

### PROD-040.44 — 29-bit CAN module scan (Honda first)
- Owner: Claude · Status: REVIEW · Branch: `feat/prod-040.44-29bit-can-scan` (base `main` `fcb10f8`) · Dependencies: PROD-040.1 (generic scan).
- Requirement: owner request 2026-12-15 "Create the 29bit can support for Hondas"; survey 2 (`repo-survey/reports/OBD and CAN repo survey 2.md`) found the module scan rejected 29-bit cars.
- Scope: `scanGenericUdsModules` works on ELM protocols 7/9 with ISO 15765-4 normal-fixed addressing (request `18DA<ecu>F1`, answer `18DAF1<ecu>`, broadcast `18DB33F1`). Header set as `ATCP18` + 3-byte `ATSH` (genuine ELM327 v1.x rejects 4-byte `ATSH`). Honda/Acura targets from commaai/opendbc (MIT): PGM-FI 10, meter 60, camera B0/B3; no HDS-derived data. App module scan uses it on 29-bit cars (Honda list when the VIN WMI is Honda/Acura); 11-bit cars keep the VAG UDS + TP2.0 scan unchanged. On a non-CAN car (J1850, ISO 9141-2, KWP2000; owner request 2026-12-16) both CAN scans throw `NotCanBusException` before sending anything and the app shows "No CAN modules to scan: this car uses …, not CAN" instead of a failure.
- Evidence: `packages/obd_core/test/uds29_scan_test.dart` against a fake genuine-v1.5 ELM on CAN 29/500 (`test/support/uds29_elm.dart`); obd_core `dart test`, app `flutter analyze` + `flutter test --exclude-tags shots`.
- Acceptance still open: one read-only scan on a real CAN-era Honda (hardware; mocks can't establish it). Rollback: revert the branch; 11-bit paths are untouched.

### PROD-040.45 — Add nullable min/max to BrandLivePid
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.2 (merged); informs PROD-040.46 (gauge range needs a min/max to show).
- Scope: add `min`/`max` (both nullable `num?`) to `BrandLivePid`, parsed/serialized the same way `DataObjectSpec` already carries them (validation/display hints only, never range-enforced on write). Acceptance: a pack row with `min`/`max` round-trips through `BrandLivePid.parse`/`toJson`; a row without them stays `null` rather than defaulting to 0.
- Handover: reconcile with the overlapping min/max implementation in open PR #39 before starting.

### PROD-040.46 — Live-data screen for pack values
- ID note: renumbered from PROD-040.44 when main assigned that ID to the 29-bit CAN scan.
- Owner: unassigned · Status: BACKLOG · Dependencies: PROD-040.2 (merged — provides `UdsProfile.livePidsFor`).
- Scope: a Live-screen source that reads a connected car's `uds.live` entries (`DongleVag.readDid`/`readDataObject`, decoded with `BrandLivePid.decode`) alongside the existing standard-PID gauges, filtered through `livePidsFor(vin)` so a model-gated signal (e.g. a CC-only PQ35 identifier) only ever appears on a car whose VIN matches. Acceptance: a pack declaring a model-gated live PID shows as a gauge/row on a matching VIN and never on a non-matching one from the same brand pack; an ungated PID shows on every car the pack covers.
- Handover: reconcile with PR #44 (merged into the branch for open PR #39, not main) before starting.

### PROD-060.1 — Phone bar: Care folded into Vehicle, ← back
- Parent / requirement / issue: PROD-060; owner request 2026-12-13 (screenshot) "Merge vehicle and care … Replace the care button with a navigation back button"; approved Agent-tab design §8 (2026-12-01).
- Priority / owner / status / dependencies: P1 / Claude / REVIEW / none.
- Branch / base SHA / PR: `feature/prod-040.18-tp20-scan-record` / `54ffb31` / PR to be opened.
- Scope: phone bar Live · Codes · Vehicle · More · ←; Care opens from the car on Vehicle (and More → Maintenance) and lights Vehicle; Vehicle carries Care's badge; section history (20, no repeats); ← and the phone back button go back one section; with nothing to go back to, back asks "Press back again to exit"; More drops Live data, Read & clear faults and Vehicle information. Desktop unchanged (Care kept, no ←). Non-goals: the Agent tab.
- Test plan: `flutter test test/tp20_scan_record_test.dart test/glass_bars_test.dart`.
- Rollback: revert the branch.

### PROD-060.8 — Live eight-stage diagnostic connection screen driven by actual ECU handshake
- Parent / requirement / issue: PROD-060; [issue #30](https://github.com/walladanger/Revline/issues/30) (P0: Live eight-stage diagnostic connection screen driven by actual ECU handshake).
- Priority / owner / status / dependencies: P0 / Lead Programmer / REVIEW / none.
- Branch / base SHA / latest remote checkpoint / PR: `feat/prod-060.2-eight-stage-connect` / `227359fec058d50c81f8b844ec062776ee5aaa2b` (main has since moved to `80ede1f`; no rebase performed on this tracker refresh) / `4b125b2` + this tracker-refresh commit / [PR #41](https://github.com/walladanger/Revline/pull/41) (open, CI Auditor: code and tests approved).
- Scope: shared pure-Dart per-attempt stage contract (8 ordered stages, statuses, monotonic timestamps, redacted evidence, recovery, attempted vs confirmed protocol, simulated/reconnect flags), real operation-boundary instrumentation in ELM/native dongle/repository, vertical checklist in ConnectSheet + details summary, cancel/retry/copy diagnostics/done controls, read-only optional identity probes. Non-goals: scripted/timer progress, duplicate handshake logic, ECU writes, invented firmware/protocol/VIN, changing the existing 13-command ELM initial wire sequence.
- Current behavior and reproduction: ConnectSheet popped immediately on adapter selection and only showed coarse status text; `ElmSession.initialize`/`probeCar`, `ObdClient`, `DongleClient` and `VehicleRepository` exposed no per-attempt stage events, evidence, recovery, or attempt fencing.
- Expected behavior and measurable acceptance: exact 8 ordered stages render live; stage 6 passes only after a valid parsed Mode 01 PID 00 (`41 00`, >=6 bytes) ECU frame; `NO DATA`/silent car leaves stages 7–8 pending and `waitingForCar`; wake-up moves 5–8 to passed; malformed/echo-only never reaches stage 8; unsupported optional adapter commands are non-fatal; native dongle passes stages 3–4 from protocol ACK/CAN-id config; terminal-only profiles pass stage 5 and skip 6–8; reconnect starts a new attempt id resetting/revalidating 2–8; stale/cancelled events cannot mutate state; VIN/secrets redacted in evidence and copied diagnostics.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/handshake/connection_stages.dart` (new + export), `elm/elm_session.dart`, `obd_client.dart`, `dongle/dongle_client.dart`, `app/lib/data/repositories/vehicle_repository.dart`, `app/lib/ui/features/connect/{connection_stages_view.dart,connect_sheet.dart,connection_details.dart,last_adapter.dart}`, tests under `packages/obd_core/test/` and `app/test/`.
- Implementation:
  - [x] Inspected AGENTS.md, README.md, docs/SPEC.md, connection engine, repository, UI and existing tests.
  - [x] Added shared pure-Dart `HandshakeStageId`/`HandshakeStageStatus`/`HandshakeStageEvent`/`HandshakeEvidenceLine`/`HandshakeStageSnapshot`/`HandshakeAttemptSnapshot`/`HandshakeAttemptTracker` and redaction/report formatting.
  - [x] Instrumented ELM initialize/probeCar, ObdClient connect/waitForCar, DongleClient connect/discoverSupportedPids and VehicleRepository at real operation boundaries with `(gen, attemptId)` fencing.
  - [x] Rendered vertical checklist with expandable evidence/recovery, simulated banner, cancel/retry/copy diagnostics/done and details summary.
  - [x] Commit and push checkpoint; update final evidence and PR link (`4b125b2`, PR #41 open).
- Test plan:
  - [x] `packages/obd_core`: `dart pub get` (exit 0), `dart analyze` (No issues found, exit 0), `dart test` (531 passed, exit 0).
  - [x] `app`: `flutter pub get` (exit 0), `flutter analyze` (No issues found, exit 0), `flutter test --exclude-tags shots` (264 passed, 3 skipped, exit 0).
  - [x] Added deterministic unit/widget tests covering success, adapter-only `NO DATA` + wake-up, malformed/echo-only, unsupported optional command, slow timeout, mid-handshake disconnect, retry, cancel + late completion, optional VIN, native dongle, BLE/Classic/Wi-Fi/USB/Demo transports, reconnect reset/revalidation, VIN redaction, widget rendering + expand/cancel/retry/copy/accessibility/ConnectionDetails summary.
- Acceptance:
  - [x] Criterion 1: all eight exact stages/statuses and per-attempt contract are exported from `obd_core` for Track C #31 reuse.
  - [x] Criterion 2: stage 6/8 only pass from evaluated ECU response + capability discovery; adapter-only stays `waitingForCar`; no invented firmware/protocol/VIN; read-only probes only.
  - [x] Criterion 3 (local): analyzer/test gates green; independent review and CI pending.
  - [x] Tracker and README mirror updated in this change — roadmap checklist row added and this record refreshed against current main `80ede1f` and open PR #41 (2026-12-15).
- Evidence: 2026-12-14 local Windows worktree `C:\Users\Warwick\OpenBot\Shared\revline-wt-issue30`; `packages/obd_core`: `dart pub get` exit 0, `dart analyze` "No issues found!" exit 0, `dart test` "+531: All tests passed!" exit 0; `app`: `flutter pub get` exit 0, `flutter analyze` "No issues found!" exit 0, `flutter test --exclude-tags shots` "+264 ~3: All tests passed!" exit 0; added `connection_stages_test.dart` (13 core + 13 app repository) and `connection_stages_widget_test.dart` (3 widget); also fixed a pre-existing Windows path-separator assertion in `app/test/tp20_scan_record_test.dart` so the local full suite passes.
- Risks / rollback: stage events are additive optional callbacks; rollback reverts the new contract/UI/instrumentation files without touching transport or polling behavior. Timers are never used for progress; only real ACK/parse/connection boundaries emit events. Radio cleanup no longer awaits traffic-stream cancellation; generation/attempt fencing drops late events.
- Blockers / open defects: independent review, CI, and physical hardware verification remain pending; VIN/optional identity availability depends on ECU support.
- Handover: next action — Github Ops commit/push/open PR and CI Auditor verify; Track C #31 reuses exported handshake stage contract.

### PROD-060.9 — Native Vehicle Simulator workspace inside Revline desktop
- Parent / requirement / issue: PROD-060; [issue #31](https://github.com/walladanger/Revline/issues/31) (P0: Native Vehicle Simulator workspace inside Revline desktop).
- Priority / owner / status / dependencies: P0 / Lead Programmer / REVIEW / shares the PROD-060.8 eight-stage handshake contract.
- Branch / base SHA / latest remote checkpoint / PR: `feat/prod-060.3-desktop-vehicle-simulator` / **retargeted onto `feat/prod-060.2-eight-stage-connect` head `6c84974` (rewritten as `ca71313`)** — the simulator genuinely imports #41's `connection_stages.dart` contract (models, engine and `simulator_view.dart` checklist), so the eight-stage commit cannot be dropped; PR #42's base is now the #41 branch and its diff against that base is simulator-only / post-retarget checkpoint: simulator `fb4a3d1` (rewritten as `322c553`) + tracker flags / [PR #42](https://github.com/walladanger/Revline/pull/42) (**merged 2026-12-16**, feature commit `322c553`, merge `1c10862`). Earlier same-day rebase onto main `80ede1f` (head `d9bf3ed`) superseded by this retarget.
- ID collision resolved (2026-12-19, owner-approved): this record was PROD-060.3 in PR #41 and is now PROD-060.9; the eight-stage record was PROD-060.2 and is now PROD-060.8. Main's PROD-060.2 "Shared signal overview" and PROD-060.3 "Unified desktop CAN workspace" records are unchanged. The simulator still shares the PROD-060.8 eight-stage contract. PROD-060.7 was taken on feat/prod-060.7-card-controls (garage card controls), so the eight-stage record moved from .7 to .8 on 2026-12-19.
- Scope: permanent **Simulator** item in the existing desktop sidebar opening in the main workspace; shared pure-Dart deterministic simulator core, in-process transport and opt-in LAN TCP ELM-compatible endpoint; editable synthetic profiles/modules/sensors/ignition/voltage/DTC/freeze-frame/faults; scenario import/export, seed, runner, results export, reset and emergency stop; all 12 internal sections with real TX/RX console and #30 eight-stage integration; persistent session status/stop across navigation and safe exit shutdown; existing Revline tokens/cards/glass/typography/icons only. Non-goals: separate app/window/installer, independent palette, physical vehicle forwarding or real ECU writes, WAN/public bind, invented hardware validation.
- Affected code paths/interfaces/data: `packages/obd_core/lib/src/simulator/{simulator_models.dart,vehicle_simulator.dart}` (new, exported from `obd_core.dart`), `app/lib/data/repositories/simulator_repository.dart` (new), `app/lib/data/services/simulator_server*.dart` (new conditional TCP server), `app/lib/ui/features/simulator/{simulator_view.dart,simulator_forms.dart}` (new), `app/lib/ui/shell.dart`, `app/lib/main.dart`, `app/lib/data/repositories/vehicle_repository.dart`, `app/lib/ui/features/connect/connect_sheet.dart`, tests under `packages/obd_core/test/` and `app/test/`.
- Implementation:
  - [x] Inspected AGENTS.md, README.md, docs/SPEC.md, shell/tokens/surfaces/glass, demo ELM/K-line/TP2.0 simulators, #30 handshake contract and issue #31 acceptance criteria.
  - [x] Added deterministic simulator models/engine in `obd_core`: synthetic `2014 VW CC 2.0T` profile explicitly not hardware-verified; editable profiles/modules/PIDs/sensors/ignition/voltage/DTCs/freeze frame; ELM-compatible AT/OBD emulator (Mode 01/02/03/04/07/09/0A, ISO-TP multi-frame VIN/calibration/ECU name); scripted faults (timeout, malformed, NO DATA, disconnect, unsupported command, multi-frame); repeatable seed; scenario JSON import/export, scenario runner, results export, reset, emergency stop, session history; local in-process transport; real 8-stage handshake runner with timestamped stage events and trace.
  - [x] Added app repository, conditional loopback/default TCP server (configurable bind/port, one client default, client/session monitor, stop, private-LAN exposure warning, WAN/public/all-interface bind rejection, no forwarding) and persistent shell status/stop bar with safe `main()` exit shutdown.
  - [x] Added `Section.simulator` native sidebar item + `SimulatorView` and forms covering all 12 sections (Overview, Vehicle Profiles, ECU Modules, Live Sensors, Fault Injection, Adapter Emulator, Network Server, Connection Tests, Command Console, Test Automation, Session History, Settings) using existing Revline components/tokens, `ConnectionStagesChecklist`, real TX/RX console and timestamped stage log.
  - [x] Marked simulated adapters from `ELM327 v2.2 SIMULATOR`/synthetic metadata in `VehicleRepository` and labelled desktop-local TCP simulator connections in ConnectSheet; simulated banners remain conspicuous everywhere.
  - [x] Added core `vehicle_simulator_test.dart` (16 tests), app `simulator_repository_test.dart` (4 tests including actual TCP socket + `VehicleRepository` handshake, one-client rejection, malformed/reconnect, bind policy, scenario/emergency stop/shutdown) and `simulator_widget_test.dart` (5 desktop widget tests covering sidebar/all 12 sections, live theme presets, session persistence/stop, #30 checklist/stage events/console, loopback/LAN/WAN warning, scenario run/results).
- Test plan / evidence (2026-12-14 UTC, local Windows worktree `C:\Users\Warwick\OpenBot\Shared\revline-wt-issue31`, Flutter/Dart `C:\Users\Warwick\flutter\bin`):
  - [x] `packages/obd_core`: `dart analyze` -> No issues found, exit 0; `dart test` -> 547 passed, exit 0 (includes 16 new simulator tests).
  - [x] `app`: `flutter analyze` -> No issues found, exit 0; `flutter test --exclude-tags shots` -> 273 passed, 3 skipped, exit 0 (includes 4 new repository/TCP tests and 5 new widget tests).
  - [x] Normal Windows build/CI packaging and smoke launch — local `flutter build windows --release` was blocked before compilation by Flutter plugin symlink support (Windows Developer Mode unavailable); verified instead by the main-branch [Builds run 50562660050](https://github.com/walladanger/Revline/actions/runs/50562660050) (2026-12-20, after the PR #42 merge): windows job success, as are test/version/linux/android; the workflow's Windows job carries the package launch checks retained in PROD-100.1.
  - [ ] Independent review and CI pending; physical Android LAN/device validation is separate and not claimed.
- Acceptance:
  - [x] Native sidebar/menu opens simulator in existing desktop workspace; no separate app/window/installer; theme presets propagate through existing tokens/components (widget-tested).
  - [x] Simulator session persists across navigation with persistent simulated status + stop control; server/transport/handshake shut down safely on stop/exit (repository/core/widget-tested).
  - [x] Deterministic shared core/ELM emulator/faults/scenario import-export/runner/results/seed/reset/emergency stop + in-process and actual TCP handshake verified; loopback `127.0.0.1` default, one-client default, explicit private-LAN warning, no WAN/public bind, no physical vehicle forwarding or real ECU writes.
  - [x] All 12 internal sections render via existing Revline components; real TX/RX console and timestamped #30 stage events integrated and simulated labelled.
  - [ ] Independent review/CI/Windows build and physical Android device validation remain pending.
- Risks / rollback: simulator data is in-memory and synthetic only; rollback removes new simulator files/exports and the shell/main/connect-sheet hooks without changing real transport behavior or the merged #30 contract.
- Blockers / open defects: independent review, CI/Windows build and physical Android Wi-Fi validation pending; no hardware validation claim.
- Verification checkpoint (2026-12-25 UTC, Copilot App session, main `0fed849`): the feature is fully merged (PR #42, merge `1c10862`, 2026-12-16) and untouched since; static re-verification of every in-repo acceptance criterion on current main — all 12 `SimulatorSection` entries in `simulator_view.dart`; `Section.simulator` sidebar wiring in `shell.dart`; `SimulatorRepository` provider + `shutdown()` on exit in `main.dart`; loopback-`127.0.0.1` default bind and public/WAN/all-interface rejection in `simulator_server_io.dart`; `ConnectionStagesChecklist` integration with the #30 contract; core/repository/widget test files present (`vehicle_simulator_test.dart`, `simulator_repository_test.dart`, `simulator_widget_test.dart`). Main-branch CI green: [Builds run 50562660050](https://github.com/walladanger/Revline/actions/runs/50562660050) (2026-12-20, test/version/linux/windows/android all success). Issue #31 was reopened 2026-12-14 without a comment and PR #42 carried no closing keyword, which is why it stayed open after the merge; it is now closed with this evidence. Remaining: independent review sign-off and the owner's physical Android Wi-Fi validation (tracked separately; not claimable from software).
- Handover: next action — none in-repo; physical Android validation tracked separately.

### PROD-060.6 — Garage car card: car photo banner
- Parent / requirement / issue: PROD-060; owner request 2026-12-16 (annotated screenshot of the Vehicle tab): remove the service line under the car name, add a stock photo of the car with its background removed, shrink the car's name and details a little and lay them over the photo without making them hard to read; photos fetched automatically for most major makes and models.
- Priority / owner / status / dependencies: P2 / Claude / IMPLEMENTING / none.
- Branch / base SHA / PR: `feat/prod-060.6-car-photo-banner` / `46d153c` / draft PR (this change).
- Scope: `car_panel.dart` header — closed card stays a compact row (service line removed); the open card is a 212 px picture banner from the name down to the buttons: name (15.5) and details (12) over a dark top fade, codes / Loaded / Connect stacked compact (92 px) down the left, edit and menu bottom right (owner markup 2026-12-16). `car_photo.dart` — `CarPhotoKey`, pluggable `CarPhotoSource`, `CarPhotos` (on-demand fetch, disk cache, a week's negative cache, offline-safe), credit line. `data/cars/` — side-view line drawings: `car_shape.dart` (9 body styles, proportions from each model's length/height/wheelbase, `toSvg()`), `car_catalogue.dart` (~220 rows, major makes), `car_lookup.dart` (make aliases, model word match, year ranges); `tool/car_gallery.dart` renders all of them for review. Order: photo if a source has one → the model's drawing → plain outline. Non-goals: bundling photos.
- Traced drawings (owner chose 2026-12-16): `tools/car_trace/trace.py` finds a CC0/PD/CC BY/CC BY-SA photo per catalogue row on Wikimedia Commons, removes the background (rembg U²-Net), keeps true side views (cut-out 2–3.8× wider than tall, turned to face left) or front three-quarter views (`--view 34`, 1.25–2×), and traces outline + inner edges into an SVG (≤2,400 points) with a `.json` credit. `.github/workflows/car-drawings.yml`: samples on PRs as an artifact; full run by hand, `publish` uploads to the `car-drawings` release (never committed or bundled — each drawing keeps its photo's licence). App: `traced_drawings.dart` downloads `<slug>.svg` / `<slug>-34.svg` on demand, caches them, shows the credit; rotate button on the banner switches side ↔ angled (traced three-quarter view, else the side view turned 28° in perspective), drag to turn by hand. `tools/car_trace/LOCAL_AGENT_PROMPT.md`: hand-off for the owner's local agent to grow the catalogue to every model and run/check the trace.
- Local check (2026-12-16): `trace.py --photo` on a synthetic test image → background removed, flipped to face left, 5.0 KB SVG (2.1 KB gzipped). Real Commons photos not reachable from this cloud workspace; first real run is the PR's workflow sample.
- Acceptance: no service line in the header; name/details readable over the picture (floor 15/12 pt); chips stacked left; every catalogue row draws without NaN; nothing added to the app bundle beyond the table.
- Test plan: `flutter analyze`; `flutter test --exclude-tags shots` (new: `car_photo_test.dart`, `car_shape_test.dart`, `traced_drawings_test.dart`); visual review via `flutter test --update-goldens --run-skipped --tags shots test/garage_shots_test.dart` (two pre-existing failures there on `46d153c`: the tests tap a "Care" tab that PROD-060.1 removed).
- Evidence (2026-12-16 UTC, Linux, Flutter 3.50.1): `flutter analyze` — only the known `signal_overview.dart:41` warning; `flutter test --exclude-tags shots` 257 passed, 1 skipped, 1 failed (`can_workspace_test`, fails on main too). Independent review pending.
- Rollback: revert the branch.

### PROD-060.7 — Garage car card: controls off the car picture
- Parent / requirement / issue: PROD-060; owner request 2026-12-18 (annotated screenshot): the rotate / edit / menu buttons and the codes / Loaded / Connect chips sat on the car drawing and kept it small; move them and make them smaller so the car can be larger.
- Priority / owner / status / dependencies: P2 / Claude / REVIEW / PROD-060.6 (merged).
- Branch / base SHA / PR: `feat/prod-060.7-card-controls` / `e58b4e5` / draft PR.
- Scope: `car_panel.dart` open header — status becomes 22 px dots after the name (codes count, Loaded ✓ / Connected link, Connect power; Load stays a small labelled button on cars that aren't loaded), rotate / edit / ⋮ become 18 px icons in 32 px buttons beside the collapse arrow, top right. `car_photo.dart` — picture insets `(16, 52, 16, 18)` (was `(104, 14, 14, 40)`), so the drawing spans the banner's width. Non-goals: banner height, closed-card row.
- Acceptance: nothing drawn over the car on the open card; every control still reachable with one tap and has a tooltip / semantics label.
- Test plan: `flutter analyze`; `flutter test --exclude-tags shots`; visual review via `flutter test --update-goldens --run-skipped --tags shots test/garage_shots_test.dart --plain-name "phone: "` (2 pre-existing failures that tap the removed Care tab).
- Evidence (2026-12-18 UTC, Linux, Flutter 3.50.1): `flutter analyze` no issues; `flutter test --exclude-tags shots` 267 passed, 1 skipped; before/after shots reviewed.
- Rollback: revert the branch.

### PROD-050 — Integration, persistence and recovery
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-030, PROD-040 · Status: REVIEW
- [x] Inventory integration endpoints, stored data/schema, permissions, protocol versions and external failure modes.
- [x] Test real supported integrations using authorized fixtures/dev environments; test disconnect/reconnect, timeouts, duplicate events, corrupt data and recovery. (Software-side: fixtures/simulators + existing suites; real-adapter runs are owner/hardware-gated and remain so.)
- [ ] Verify upgrade/migration against representative prior data, backup and restore; check compatibility and cleanup. (Needs the owner's prior-release app data/builds; no migration framework exists — keys additive, recorded in the evidence doc §5.)
- Evidence: `docs/research/prod-050-integration.md` on branch `prod-050-integration` (stacked on `prod-030-architecture`; merge #45 → #47 → #48 → #49 → this): endpoint inventory (transports, Link WS server io_bits_io.dart:221–249, packs, drives/export/capture), SharedPreferences stores + Android permission manifest review, protocol versions, failure-mode/recovery table mapped to tests (reconnect, prompt recovery, hard timeouts, corrupt CSV, stubs, ScanRecorder fix), and the owner-gated remainder (prior-data migration, backup/restore, real-adapter disconnect). Acceptance: required integration and recovery scenarios pass without data loss; unsupported hardware/environment remains explicit — final closure after PROD-040 lands and the owner runs the hardware/prior-data pass.

### PROD-060 — UI and platform acceptance
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-040 · Status: REVIEW
- [x] Map approved user journeys, layouts, platform targets and accessibility requirements into child tasks. (Journey map, platform matrix and states/screenshot policy in `docs/research/prod-060-ui.md`; accessibility split out as PROD-060.4, golden comparison as PROD-060.5.)
- [ ] Verify navigation, state changes, loading/empty/error states, responsive layouts, keyboard/touch and accessibility where applicable. (Local evidence: connect sheet detection states, live `--` placeholders, error surfacing verified by the app suite, 248+ pass on `prod-020-baseline`; full accessibility audit deferred to PROD-060.4.)
- [ ] Build and exercise each supported target on an appropriate runner/device; record screenshots or test outputs and platform limitations. (Local Windows build blocked by the Developer Mode symlink constraint — PROD-020 evidence doc; on-device matrix and CI artifact inspection owner/CI-gated; 97 shot captures in `app/test/shots` are excluded from CI by design, builds.yml:95–102.)
- Evidence: `docs/research/prod-060-ui.md` (platform matrix android/ios/linux/macos/web/windows, SPEC §4 journey map, states, screenshot policy). Acceptance: each supported journey and target passes its specified criteria — remainder gated on PROD-040 completion, owner hardware and the merge/CI policy.

### PROD-060.4 — Accessibility audit and semantics pass
- Parent / requirement / issue: PROD-060; gap found by the 2026-12-15 UI acceptance pass (`docs/research/prod-060-ui.md` §3–§4).
- Priority / owner / status / dependencies: P2 / unassigned / BACKLOG / PROD-060 (acceptance gate context).
- Scope: screen-reader labels, contrast ratios and touch-target sizes across the phone bar, live view and codes view; current state is sparse — `Semantics`/tooltip usage exists in 15 lib files (e.g. `shell.dart:952`, `rec_pill.dart:200`) with no audit.
- Steps: owner picks the WCAG level → audit the three primary surfaces → file fixes per finding → verify with a screen reader pass and record results.
- Test plan: widget tests asserting semantics labels on primary controls; manual TalkBack/VoiceOver/NVDA pass recorded in the task evidence.
- Risks / rollback: documentation/test-only until fixes land; fixes touch widget trees and need UI review.

### PROD-060.5 — Golden-screenshot comparison in CI
- Parent / requirement / issue: PROD-060; gap found by the 2026-12-15 UI acceptance pass — 97 golden PNGs exist in `app/test/shots` but CI runs `flutter test --exclude-tags shots` ("screenshots are captures, not checks", builds.yml:95–102) and no golden *comparison* is enforced anywhere.
- Priority / owner / status / dependencies: P3 / unassigned / BACKLOG / PROD-060; owner decision required (accepted baseline images + stable runner policy — font/render differences make goldens runner-sensitive).
- Scope: decide whether to enforce `app/test/shots` diffs on a stable runner; if yes, add the comparison job and an owner-blessed baseline.
- Steps: owner decision → if approved, pin runner + Flutter version → generate accepted baselines → add CI job → document the bless workflow.
- Test plan: the golden job itself; verify a deliberate UI change fails the job and a blessed baseline passes.
- Risks / rollback: flaky goldens across platforms would block merges — keep opt-in until baselines are accepted.

### PROD-070 — Security and compliance
- Owner: Lead Programmer (OpenBot) · Dependencies: PROD-020, PROD-040, PROD-050 · Status: REVIEW
- [x] Identify trust boundaries, secrets, permissions, sensitive data, dependency and license obligations.
- [x] Run repository-supported security/dependency/secret scans and inspect findings; triage actual severity, exploitability and scope.
- [x] Test access controls, injection/input validation, safe logging, insecure defaults and failure behavior as relevant.
- [x] Patch or document authorized residual risks; never include private data in public evidence.
- Evidence: `docs/research/prod-070-security.md` on branch `prod-070-security` (stacked on `prod-050-integration`; merge #45 → #47 → #48 → #49 → #50 → this): trust-boundary table (Link token, write gates, redaction, parsing validation, stubs), repo secret scan (no hardcoded secrets; CI signing secrets properly gated, builds.yml:343–361), permission/sensitive-data review (local-only, no telemetry), direct-dependency licence review against SPEC §7, insecure-defaults review (debug-sign warning, release-must-sign gate). Residuals recorded for the owner: transitive dependency licence/version audit on CI (not repo-supported; local `pub get` limited by the Windows Developer Mode symlink constraint), Windows signing (issue #26), ODIS/VCP data rights (PROD-010.1 §2). Acceptance: no unresolved release-blocking risk found in software scope; final re-gate after PROD-040/050 land and the owner schedules the residual audits.

### PROD-080 — Performance and resource use
- Owner: unassigned · Dependencies: PROD-040, PROD-050 · Status: BACKLOG
- [ ] Define representative workloads, hardware, metrics, repeat count and approved budgets; record baseline before optimization.
- [ ] Measure latency, throughput, CPU, RAM, storage, GPU/network/power where relevant; record versions and variability.
- [ ] Create targeted improvement children; rerun identical measurements and functional regression checks.
- Evidence: reproducible benchmark commands and before/after results. Acceptance: approved budgets met or owner accepts documented deviation; no unsupported performance claim.

### PROD-090 — Independent QA
- Owner: unassigned · Dependencies: PROD-040, PROD-050, PROD-060, PROD-070, PROD-080 · Status: BACKLOG
- [ ] Independent reviewer obtains clean candidate revision and requirement matrix.
- [ ] Run complete relevant automated suites and end-to-end acceptance journeys; repeat negative, recovery and compatibility scenarios.
- [ ] Record every failure as a child defect, retest fixes and confirm exact candidate revision.
- Evidence: reviewer identity, candidate SHA, CI links, test counts and acceptance matrix. Acceptance: required gates green; no open release-blocking defect or missing mandatory independent review.

### PROD-100 — Packaging and release readiness
- Owner: unassigned · Dependencies: PROD-090 · Status: BACKLOG
- [ ] Inspect approved versioning, build, packaging, signing and distribution policy.
- [ ] Build candidate artifacts in clean environment; verify hashes/signatures where required, contents and install/start behavior.
- [ ] Test supported upgrades, preservation of user data, uninstall and rollback; verify changelog and release notes match merged changes.
- Evidence: artifact links, hashes, install/upgrade/rollback results and candidate SHA. Acceptance: all required release artifacts verified; no release publication without authorization.

### PROD-100.1 — Verify Windows installer and portable launch
- Parent: PROD-100 · Owner: Codex · Status: DONE · No implementation dependencies.
- Claim and baseline: [issue #26](https://github.com/walladanger/Revline/issues/26), base `8bbdf513`, branch `codex/prod-100-1-windows-packaging`.
- [x] Inspect [reported run](https://github.com/walladanger/Revline/actions/runs/47940021701) and its archives. Setup and the portable executable are unsigned, the portable artifact contains a second ZIP, and the Windows job never ran either package.
- [x] On `659c8f4`, [Windows CI](https://github.com/walladanger/Revline/actions/runs/47947574823) passed the original portable and installed window checks and uploaded both artifacts.
- [x] On the updated candidate, portable and Start-menu launch with five seconds of responsiveness passed, and missing shortcut, early exit, unresponsive window and timeout fail before upload; application source, assets, dependencies and local packages are covered by the PR trigger. Verified in [Builds run 49209024696](https://github.com/walladanger/Revline/actions/runs/49209024696): all 6/6 jobs passed with `macos=true`; all 5 uploaded artifacts carry label `0.1.19+21939393.gh.49209024696.1`; portable archive is single-layer.
- [x] The original PR verification recorded ZIP integrity and a single extraction layer; rerun verification on the updated candidate confirmed the single-layer portable archive.
- [x] [Create APK run 49204512331](https://github.com/walladanger/Revline/actions/runs/49204512331) verified with signature. `app/pubspec.yaml` remains `0.1.19+19`.
- Integrated on `main` and verified by the workflow and artifact evidence above. Windows builds remain unsigned; code signing and Microsoft Defender Security Intelligence submission are tracked separately in PROD-100.3.
- Affected files: `.github/workflows/builds.yml`, `tools/test-windows-packages.ps1`, `README.md`. Rollback: revert the packaging workflow and documentation changes together.

### PROD-100.2 — Centralize Revline CI build versioning
- Parent: PROD-100 · Owner: Codex · Status: DONE · Depends on PR #27 for integration.
- Claim: [issue #34](https://github.com/walladanger/Revline/issues/34). Branch `codex/prod-100-2-build-versioning` from `45f0cecf8e24d0da6410b6a8584f537dd9f786bf`.
- Scope: Resolve CI identity once per run from the committed app version, UTC build time and GitHub run/attempt. Apply it to Windows, Linux, macOS and Android packages, including Create APK. Retain Windows launch checks and Android signing controls.
- Acceptance: Rebuilds keep the stable version and receive new artifact labels. A stable tag must match the application's version core. Version mismatches fail before upload. Verify the package checks and versioned artifacts on every platform in Builds.
- Checks: `python3 -m unittest discover -s tools -p test_build_version.py` 5/5 pass; built-in version/build-identity checks passed. [Builds run 49209024696](https://github.com/walladanger/Revline/actions/runs/49209024696) passed all 6/6 jobs with `macos=true` and all 5 artifacts carry label `0.1.19+21939393.gh.49209024696.1`; [Create APK run 49204512331](https://github.com/walladanger/Revline/actions/runs/49204512331) verified with signature. `app/pubspec.yaml` remains `0.1.19+19`. Implementation is already on `main`.
- Checkpoint: On `4204f62`, the version job and Linux package passed. The Android job stopped at partial signing configuration. The next checkpoint guards all release inputs on PRs and orders APK version codes across both workflows.
- Rollback: revert the versioning PR. Preserve the Windows launch and Defender investigation in #26 and #27.

### PROD-100.3 — Windows code signing and Microsoft Defender Security Intelligence submission
- Parent: PROD-100 · Owner: unassigned · Status: BACKLOG · External/owner action.
- Scope: Sign distributed Windows builds with an external code-signing certificate and submit the signed build to Microsoft Defender Security Intelligence.
- Current state: Windows builds are unsigned; signing and Microsoft Defender Security Intelligence submission are not yet configured.
- Acceptance: Valid code signature on distributed Windows setup and portable artifacts; Defender Security Intelligence submission recorded for the signed build.
- Blockers: Requires an external code-signing certificate and owner action for signing and Defender submission.
- Track signed distribution separately from unsigned verification in [issue #26](https://github.com/walladanger/Revline/issues/26).

### PROD-110 — Release and handover
- Owner: unassigned · Dependencies: PROD-100 · Status: BACKLOG
- [ ] Obtain owner authorization for release/deployment where required; confirm target and candidate.
- [ ] Publish only verified artifacts through approved workflow; verify release metadata, downloads and operational smoke checks.
- [ ] Record remaining accepted risks, support instructions, rollback, monitoring and next roadmap tasks.
- Evidence: authorization, release/deployment links, exact SHA and post-release verification. Acceptance: authorized release confirmed and handover complete.

### New child task template (copy and fill before claim)

```markdown
### PROD-<parent>.<sequence> — <single verifiable deliverable>
- Parent / requirement / issue:
- Priority / owner / status / dependencies:
- Branch / base SHA / latest remote checkpoint / PR:
- Scope / non-goals:
- Current behavior and reproduction:
- Expected behavior and measurable acceptance:
- Affected code paths/interfaces/data:
- Implementation:
  - [ ] Inspect and reproduce; record evidence.
  - [ ] Add failing regression test or document reason not feasible.
  - [ ] Implement explicit ordered code changes (replace with actual steps).
  - [ ] Update docs/config/migrations as applicable.
  - [ ] Commit and push each coherent checkpoint; update record.
- Test plan (replace with actual commands, input fixtures, expected outputs):
  - [ ] Targeted positive/boundary/negative/regression tests.
  - [ ] Relevant lint/type/build/full/integration checks.
  - [ ] Manual/platform/hardware/security/performance tests as required.
- Acceptance:
  - [ ] Criterion 1: exact expected outcome and evidence link.
  - [ ] Independent review / CI / merge policy satisfied.
  - [ ] Tracker and README mirror updated; PR integrated and verified.
- Evidence: timestamp, environment, command, exit code, counts, run URL, candidate SHA.
- Risks / rollback:
- Blockers / open defects:
- Handover: last verified action, exact next action, owner, branch, SHA, PR.
```

### PROD-040.25 - Mode 09 information discovery

- Parent / priority / owner / status / dependencies: PROD-040 / P2 / Codex / TESTING / ELM transport.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Read supported Mode 09 information types per ECU and show them in Vehicle Details. Native dongles are excluded from this increment.
- Acceptance: Follow advertised bitmap pages, retain ECU identity, handle benign errors, and verify with the demo adapter and a supported physical adapter.
- Files: `obd_client.dart`, `car_panel.dart`, `vehicle_info_types_test.dart`.
- Verification: `git diff --check` passed. Dart and Flutter unavailable on PATH, so tests and compilation remain unverified.
- Risks / handover: Verify SDK build, adapter responses and UI before integration. Revert the task commit if needed.

### PROD-040.26 - Alarm activation delay

- Parent / priority / owner / status / dependencies: PROD-040 / P2 / Codex / TESTING / alarm monitor.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Persist optional activation delay, expose it in settings, and record alarm activations during logging. Existing rules default to immediate.
- Acceptance: Verify delay, reset, hysteresis, persistence and missing reads with `computed_test.dart`, plus Flutter settings and logging checks.
- Files: `alarms.dart`, `alarm_settings.dart`, `vehicle_repository.dart`, `computed_test.dart`.
- Verification: `git diff --check` passed. Dart and Flutter unavailable on PATH. Computed signals may still depend on cached inputs.
- Risks / handover: Verify with the SDK and replayed polling before integration. Revert the task commit if needed.

### PROD-040.27 - KW1281 pilot decoding regression tests

- Parent / priority / owner / status / dependencies: PROD-040 / P2 / Codex / TESTING / existing pilot decoder.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Test ECU matching, four measurement formats, raw preservation, zero divisor and incomplete groups. No hardware writes.
- Acceptance: Run `dart test test/kline_measurements_test.dart` in `packages/obd_core` and the full package suite.
- Verification: `git diff --check` passed. Dart unavailable on PATH, so tests have not run.
- Risks / handover: Verify against the SDK and independently captured read-only fixtures before expanding the pilot.

### PROD-060.2 - Shared signal overview

- Parent / priority / owner / status / dependencies: PROD-060 / P2 / Codex / TESTING / live dashboard.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Toggle a shared phone and desktop overview of selected signals, units, alarms, missing readings and link loss.
- Acceptance: Verify narrow and wide layouts, missing values and alarm status with Flutter tests and visual review.
- Files: `signal_overview.dart`, `live_view.dart`. Read-only K-line regression coverage was also added in `kline_measurements_test.dart` for the existing KW1281 pilot.
- Verification: `git diff --check` passed. Flutter and Dart unavailable on PATH. Per-signal freshness remains future work.
- Risks / handover: Run Flutter analysis and tests, then inspect both layouts. Revert the task commit if needed.

### PROD-040.28 - Desktop CAN trace analysis

- Parent / priority / owner / status / dependencies: PROD-040 / P2 / Codex / TESTING / existing Terminal.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Open or paste timestamped classic `candump -L` traces. Group by interface and ID with counts, changes and mean interval. Offline only.
- Acceptance: Verify parsing, invalid frames, size limits, desktop file selection and filtering. CAN FD, remote and error frames are skipped.
- Verification: Tests added in `can_trace_test.dart`. Dart and Flutter unavailable on PATH. Run package tests and Flutter analysis before integration.
- Risks / handover: No physical capture or live link in this increment. Revert the task changes if needed.

### PROD-040.29 through PROD-040.34 - Desktop-first follow-up work

See [desktop-first roadmap](docs/research/desktop-first-roadmap.md) for scope, dependencies and verification. All remain BACKLOG and unassigned. OpenBot dispatch was attempted through a local bridge status check and was unavailable because the automation directory was missing. No task was delivered. Create individual implementation records before starting each task.

### PROD-060.3 - Unified desktop CAN workspace

- Parent / priority / owner / status / dependencies: PROD-060 / P2 / Codex / TESTING / existing adapter traffic and trace parser.
- Branch / base / remote / PR: `codex/desktop-first-can-workspace` / `227359fec058d50c81f8b844ec062776ee5aaa2b` / `320a302` / draft PR #43.
- Scope: Put live adapter traffic, offline trace analysis and the existing console in one desktop workspace. Preserve the phone terminal.
- Acceptance: Verify navigation, selected ID payload inspection, traffic filtering and pause/resume, and desktop layout at multiple widths.
- Verification: `git diff --check` passed. Dart and Flutter unavailable on PATH. Compilation and UI tests remain pending.
- Risks / handover: Live traffic is buffered adapter text. Raw physical capture and transmission require supported interfaces. Revert the workspace change if needed.

### PROD-040.47 — Recording quality, adapter benchmark and recording settings page
- Parent / requirement / issue: PROD-040; Warwick 2026-12-12: "I don't want to record 50 lines if all the data is wrong"; spec `docs/superpowers/specs/2026-12-12-recording-quality-design.md`; plan `docs/superpowers/plans/2026-12-12-recording-quality.md`.
- Priority / owner / status / dependencies: P1 / Claude (claude.ai session) / REVIEW / none.
- Branch / base SHA / latest remote checkpoint / PR: `feature/PROD-040.47-recording-quality` / `54ffb31`, merged up to `main` `ba48244` on 2026-12-22 / pushed 2026-12-22 / PR to open. Commits before the merge say PROD-040.18: that ID was taken on `main` by the TP2.0 scan task meanwhile, so this work was renumbered.
- Scope: one record pill on every preset with a quick menu (record sets, System data, Quick benchmark); per-value quality marks (fresh / stale / timeout / no data) in the CSV and drive file; low-quality pop-up, event rows and a saved quality summary with drive badges (green from 90 %, setting); System data recordings (adapter traffic + link stats, drive viewer System tab, warning before sharing); read-only adapter benchmark (quick and full, saved per adapter); Settings → Data logging & diagnostics (Recording, Quality, Benchmark, Debug log) replacing the Debug log page. Drive file format 2, additions only. Non-goals: multi-PID strategy changes, auto-start recording, any write to the car.
- Current behavior and reproduction: (before) two record buttons (Studio split pill, REC pill elsewhere); slow sensors repeated their last value with no age; adapter traffic only in the Verbose debug log; Debug log page in its own Material look.
- Expected behavior and measurable acceptance: spec §3 goals; each pinned by tests in `recording_quality_test`, `benchmark_repo_test`, `record_pill_test`, `quality_ui_test`, `logging_view_test`, `recording_settings_test`, `session_test` (format 2), `quality_test`, `benchmark_test`.
- Affected code paths/interfaces/data: `obd_core` `session/drive_session.dart` (format 2), `session/quality.dart`, `session/benchmark.dart`; app `vehicle_repository.dart`, `settings_repository.dart`, `models/record_set.dart`, `ui/features/record/*`, `ui/features/drives/*` (badge, share warning, System tab), `ui/features/logging/*`, `ui/core/widgets/pill_tabs.dart`, `settings_view.dart`, `debug_log_view.dart`, `shell.dart`.
- Implementation:
  - [x] Tests written first for every task (ledger in the session; rulings listed in the handover).
  - [x] Committed on the task branch.
  - [ ] Pushed: pending (Warwick runs the push script).
- Test plan:
  - [x] `dart analyze` / `flutter analyze` → No issues found.
  - [x] `dart test` (packages/obd_core) → 616 passing (after merging main, 2026-12-22).
  - [x] `flutter test` (app) → 360 passing, 8 skipped (after merging main, 2026-12-22) (screenshot goldens, run with `--run-skipped --tags shots`).
  - [ ] Real adapter + real car — not run.
- Acceptance:
  - [x] Spec goals covered by the tests above on the demo car and a simulated native dongle.
  - [x] Independent review — fresh-context review of the whole branch (2026-12-12): 0 critical, 4 important (fixed, test-first), 13 minor (deferred, listed in the handover). CI and merge pending.
  - [x] Tracker and README mirror updated in this change.
- Evidence: 2026-12-12, Linux session, Flutter 3.50.1 / Dart 3.14; commands above; base `54ffb31`.
- Risks / rollback: older Revline opens format-2 drives without the marks (checked against `DriveSession.parse`); stale cells are now blank, not repeated, so CSVs read differently. Rollback: revert the branch.
- Blockers / open defects: none known. Not proven on a real car or adapter.
- Handover: push the branch, open the PR, record one drive on the A5 with System data on and run a quick benchmark on each adapter.

## 6. Evidence and change history

Use dated UTC entries in the task record or link a durable GitHub issue/PR/CI run. Do not replace old failure evidence with a passing result; append the new outcome. Record only redacted evidence appropriate to repository visibility.

Checkpoint format: `UTC | task ID | agent | stage/status | branch | commit/PR | commands and actual results | unresolved work | next owner/action`.

A commit cannot contain its own final SHA; record the prior verified code SHA in the tracker and link the PR or subsequent checkpoint for the final integration SHA. For a task blocked by unavailable permissions, CI, device or approval, record what is missing and what was actually verified. No fake green statuses.

## 7. Repository-specific configuration — replace when installing in another repository

**Project:** Revline. **Specification:** [docs/SPEC.md](docs/SPEC.md). **Build details:** [README.md](README.md#building). Existing code is not reset by installing this standard.

Known package checks from the current README (verify toolchain and CI before executing):
- `packages/obd_core/`: `dart test`.
- `packages/serial_ffi/`: `dart test`.
- `app/`: `flutter test`; verify analyzer/build commands and platform requirements against CI.
- GitHub Actions **Builds** for supported packaged targets; platform-specific hardware/device tests require access and must not be claimed from a simulated pass.

During PROD-000 map every P0/P1 requirement in the approved spec, existing features and open issues to individual child tasks. In particular, distinguish adapter transport connection from a valid vehicle response, verify unsupported PIDs are not shown as fabricated readings, and test reconnect, persistence, read-only diagnostics and confirmation/gating for any permitted vehicle-changing operation. Do not bypass vehicle security or implement excluded functions. Existing release/signing policy remains in effect. No vehicle-connected or destructive test without authorization and safe conditions.

## 8. Reuse in every project

Copy this root file to the target repository as `AGENTS.md`. Preserve any existing project/agent rules: merge them rather than overwriting. Replace §7 with the actual project, specification, paths, commands and platform constraints; start gates unchecked unless genuine evidence supports a completed task. Put the vertical roadmap near the top of the root README with a link back to this file; keep its checklist and IDs synchronized. For agents that do not automatically read AGENTS.md, configure their startup instructions to read it first (for example, a short CLAUDE.md or Copilot instructions pointer, or the agent's system/project prompt). Each delegated agent must be given this rule and its assigned task ID.

This is a mandatory operating policy, not a CI enforcement mechanism by itself. For machine enforcement, add a separate approved task to implement a required tracker consistency/PR check and configure branch protection via the owner; never claim those controls exist before verification.

## 9. Installation record

- 2026-12-06 — Initial documentation-only production standard and README roadmap introduced. Existing application tasks have not been audited or marked done. Application code and CI configuration are unchanged. Installation PR is the evidence for publication; production baseline audit is the first ready task.

2026-12-08 UTC | PROD-040.10 | CI app analysis rejected the module card due to four non-UTF-8 bytes. Normalized the source to UTF-8 and local Flutter analysis passed. Tracking the retry in PR #33.

## 10. Autonomous multi-repository engineering task — work records (append-only)

Checkpoint format per §6: `UTC | task ID | agent | stage/status | branch | commit/PR | commands and actual results | unresolved work | next owner/action`.

2026-12-25 07:05 UTC | ARS-20261225-004 | Unsloth Studio lead agent (Qwen-class orchestration on DESKTOP-TTH7BLV) | audit+preserve COMPLETE, push BLOCKED | eng/docs-2026-12-25 (worktree copilot-worktrees/revline-docs) | PR pending (B-01: no GitHub auth on host) | Commands+results: `git fetch` (anonymous, public repo) → local main 137 behind, feature branch 21 behind, both 0 local-only → feature fast-forwarded to 69c2916, main ref to ca16a53; secret scan of untracked docs/signing scripts CLEAN (no *.jks/key.properties/tokens anywhere untracked); Revline-signing-script/ verified byte-identical duplicate of tracked tools/make-signing-key.* (not committed); 2 untracked research notes (obdeleven2-ble.md, revline-mcp.md) preserved in commit; .gitignore artifact hygiene added (/Revline-android/, /Revline-*.apk, /revline-*.zip, /revline-*.pack, __pycache__/) — ~205 MB artifacts stay on disk uncommitted per §25; workflows builds.yml/bluetooth-checks.yml/create-apk.yml reviewed HEALTHY and kept; CI runs green per anonymous API read 01:45 -0500 | unresolved: push/PR blocked (owner must run `gh auth login` once); Flutter/Dart absent on host so no local `flutter test` run — CI coverage documented, not claimed locally; owner decision pending on duplicate signing-script folder and artifact relocation | next: push branch + PR when auth exists; then W-04..W-06 in docs/engineering/WORK_QUEUE.md
 2026-12-25 UTC | ARS-20261225-004 | Copilot App session | push + PR UNBLOCKED | eng/docs-2026-12-25 | B-01 resolved: gh authenticated (account walladanger, repo+workflow scopes); records docs updated (BLOCKERS B-01 resolved, WORK_QUEUE W-03 done, SESSION_STATE next action); branch pushed and PR opened against main | unresolved: merge is owner's call; W-04..W-06 remain owner decisions / optional | next: none for this task; see docs/engineering/WORK_QUEUE.md
 2026-12-25 UTC | ARS-20261225-004 | Copilot App session | decoder preserved | eng/docs-2026-12-25 | tools/obdeleven_hci_decode.py (untracked in user checkout) secret-scanned CLEAN, copied to records branch and committed; complements docs/research/obdeleven2-ble.md Phase-1 tooling | unresolved: none for this task | next: none
