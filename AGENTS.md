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
- [ ] PROD-000 — Establish baseline and inventory existing requirements — READY
- [ ] PROD-010 — Reconcile approved scope, dependencies and acceptance criteria — BACKLOG
- [ ] PROD-010.1 — Track remaining diagnostic research opportunities — BACKLOG (unassigned)
- [ ] PROD-020 — Verify reproducible build, lint and automated test baseline — BACKLOG
- [ ] PROD-030 — Verify core architecture, interfaces and failure handling — BACKLOG
- [ ] PROD-030.1 — Recover ELM prompt after timeout — REVIEW (Codex)
- [ ] PROD-030.2 — Validate complete ISO-TP responses — REVIEW (Codex)
- [ ] PROD-040 — Implement/repair outstanding functional requirements in individual task records — BACKLOG
- [ ] PROD-040.10 — Read live KW1281 measuring blocks over KKL — BLOCKED (Codex)
- [ ] PROD-040.11 — Identify one Ford MS-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.12 — Identify one GM SW-CAN module — BLOCKED (unassigned)
- [ ] PROD-040.13 — Verify legacy Ross-Tech HEX-USB wake-up — BLOCKED (unassigned)
- [ ] PROD-040.14 — Verify VasyaDiagnost wake-up — BLOCKED (unassigned)
- [ ] PROD-040.15 — Pilot read-only BMW and MINI diagnostics — BLOCKED (unassigned)
- [ ] PROD-040.16 — Pilot preOBD custom telemetry — BLOCKED (unassigned)
- [ ] PROD-050 — Verify integrations, persistence, compatibility and recovery — BACKLOG
- [ ] PROD-060 — Verify UI/UX and supported platform behavior — BACKLOG
- [ ] PROD-070 — Complete security, privacy, dependency and license review — BACKLOG
- [ ] PROD-080 — Measure performance, resource usage and regressions — BACKLOG
- [ ] PROD-090 — Independent end-to-end QA and acceptance — BACKLOG
- [ ] PROD-100 — Verify packaging, upgrade, rollback and release readiness — BACKLOG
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
- Owner: unassigned · Dependencies: none · Status: READY
- Objective: determine what exists, what is approved and what is genuinely unfinished.
- [ ] Fetch remote default branch; record exact SHA, branch, toolchain, worktree state.
- [ ] Inspect source tree, specifications, README, CI definitions, open issues/PRs, existing task lists and recent releases.
- [ ] Map each approved requirement to implementation paths, tests, known issues and current evidence; classify verified/partial/unverified/missing without assuming absence.
- [ ] Add individual child task records for gaps and outstanding obligations, retaining existing IDs/references.
- [ ] Verify every approved requirement is represented, dependencies have no cycles, no duplicate tasks exist, and README mirror matches tracker.
- Evidence: inventory and requirement mapping committed, links to sources and baseline SHA. Acceptance: another agent can select a ready task without guessing. Rollback: documentation revert only.

### PROD-010 — Scope and acceptance
- Owner: unassigned · Dependencies: PROD-000 · Status: BACKLOG
- [ ] Compare approved specification, current code, user requests and issue scope; record contradictions and non-goals.
- [ ] For each deliverable create a child task with inputs, outputs, intended behavior, files/interfaces, ordered implementation steps, exact acceptance tests, dependencies, risk and rollback.
- [ ] Prioritize security/data-loss blockers before feature work; sequence dependencies and independent tasks.
- [ ] Review requirements against source evidence; obtain owner decision where scope materially conflicts.
- Evidence: linked scope decisions and complete child records. Acceptance: no unspecified required behavior or unresolved release-blocking scope ambiguity.

### PROD-020 — Reproducible baseline
- Owner: unassigned · Dependencies: PROD-000 · Status: BACKLOG
- [ ] Identify pinned toolchains, package managers, lockfiles, CI runners and required environment variables; never record secret values.
- [ ] Reproduce dependency restore and clean build using documented commands; capture versions and exit status.
- [ ] Run lint/format/static analysis, unit/integration suites and CI-equivalent checks; record existing failures individually.
- [ ] Create remediation children for blockers; do not hide failures or relax thresholds.
- Evidence: exact commands and outputs from a clean checkout/runner. Acceptance: required baseline checks pass, or gate remains blocked with linked failure tasks.

### PROD-030 — Architecture and resilience
- Owner: unassigned · Dependencies: PROD-010, PROD-020 · Status: BACKLOG
- [ ] Map modules, interfaces, data flows, boundaries, concurrency and error ownership.
- [ ] Inspect failure paths, lifecycle, cleanup, input validation and state transitions; create targeted defect tasks.
- [ ] Test contracts, malformed input, timeout/cancellation, retries, restart and resource cleanup as applicable.
- Evidence: architecture notes, contract tests and failure-path evidence. Acceptance: approved interfaces and resilience requirements verified with no unresolved blocking defect.

### PROD-040 — Functional implementation
- Owner: unassigned · Dependencies: PROD-010, PROD-020, PROD-030 · Status: BACKLOG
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
- Owner: unassigned · Status: BACKLOG
- Acceptance and dependencies: MIB2 read-only inventory, ODIS/VCP dataset rights and use case, offline replay, and driver-ID trip-level validation.

### PROD-050 — Integration, persistence and recovery
- Owner: unassigned · Dependencies: PROD-030, PROD-040 · Status: BACKLOG
- [ ] Inventory integration endpoints, stored data/schema, permissions, protocol versions and external failure modes.
- [ ] Test real supported integrations using authorized fixtures/dev environments; test disconnect/reconnect, timeouts, duplicate events, corrupt data and recovery.
- [ ] Verify upgrade/migration against representative prior data, backup and restore; check compatibility and cleanup.
- Evidence: repeatable integration cases, recovery and migration results. Acceptance: required integration and recovery scenarios pass without data loss; unsupported hardware/environment remains explicit.

### PROD-060 — UI and platform acceptance
- Owner: unassigned · Dependencies: PROD-040 · Status: BACKLOG
- [ ] Map approved user journeys, layouts, platform targets and accessibility requirements into child tasks.
- [ ] Verify navigation, state changes, loading/empty/error states, responsive layouts, keyboard/touch and accessibility where applicable.
- [ ] Build and exercise each supported target on an appropriate runner/device; record screenshots or test outputs and platform limitations.
- Evidence: platform matrix and journey results. Acceptance: each supported journey and target passes its specified criteria.

### PROD-070 — Security and compliance
- Owner: unassigned · Dependencies: PROD-020, PROD-040, PROD-050 · Status: BACKLOG
- [ ] Identify trust boundaries, secrets, permissions, sensitive data, dependency and license obligations.
- [ ] Run repository-supported security/dependency/secret scans and inspect findings; triage actual severity, exploitability and scope.
- [ ] Test access controls, injection/input validation, safe logging, insecure defaults and failure behavior as relevant.
- [ ] Patch or document authorized residual risks; never include private data in public evidence.
- Evidence: redacted findings, remediation PRs and scan runs. Acceptance: no unresolved release-blocking risks, required scans and approvals satisfied.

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
