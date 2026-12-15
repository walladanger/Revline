# PROD-010.1 — Remaining diagnostic research opportunities (tracking record)

Task: PROD-010.1 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch:
`prod-010.1-research-tracking`, stacked on `prod-010-scope` (merge order: #45 → #47 → this).
Date: 2026-12-15.

**Source note (honesty):** a repo-wide grep (`MIB2|ODIS|VCP|driver-ID`) found **no originating
source** for these four items in the repository — no docs, no issues, no code (the `builds.yml`
hit is `msvcp140.dll`, and the PNG hits are binary false positives). The PROD-010.1 acceptance
line is the only specification. Each item is therefore tracked below with: the most plausible
reading (marked *inferred*), related infrastructure that already exists (with evidence), the
gap, and the decision or access needed before implementation. Nothing here is implemented.

## Status table

| # | Opportunity | Status | Needs |
|---|---|---|---|
| 1 | MIB2 read-only inventory | tracked — not started | owner vehicle/unit access + address research |
| 2 | ODIS/VCP dataset rights and use case | tracked — **blocked on owner/legal decision** | rights determination + use-case definition |
| 3 | Offline replay | tracked — largely exists as test infrastructure | owner use-case decision (productize or keep internal) |
| 4 | Driver-ID trip-level validation | tracked — **needs owner clarification** (no repo source; meaning ambiguous) | originating context from the owner |

## 1. MIB2 read-only inventory

- *Inferred meaning:* enumerate the control modules/addresses of a VW MIB2 infotainment head
  unit over diagnostics, read-only (no session changes, no writes).
- **Exists already:** generic UDS scan over the standard `7E0–7E7` pairs + `7DF`
  (`packages/obd_core/lib/src/uds/generic_scan.dart`, PROD-040.1 via #32), pack-driven brand UDS
  profiles (PROD-040.2), TP2.0 module scan (PROD-040.18, merged via #37), read-only gating and the
  no-fabricated-readings rule (AGENTS.md §4), demo/simulator fixtures for offline tests.
- **Gap:** MIB2 units do not answer on the standard `7Ex` pairs; the addresses/protocol are unknown
  to the repo. Needs address research from open sources under the clean-room policy (SPEC §7 /
  Licensing: ideas and UX only, no copied paid sequences) and a physical unit or captured traffic
  to verify against.
- **Next actions:** (1) owner provides a MIB2 unit/vehicle or an authorized trace; (2) research
  candidate addresses (open-source CAN ID assessments under `docs/research/`); (3) extend the
  generic scan targets behind a pack or scan option; (4) verify read-only on the unit (owner-gated).
- **Blockers:** hardware/owner access. No code until then (mirrors PROD-040.11–.16 handling).

## 2. ODIS/VCP dataset rights and use case

- *Inferred meaning:* evaluate whether datasets derived from VW ODIS (official diagnostic system)
  / VCP (its dataset platform) may be used by Revline, and for what (e.g., measuring-block layouts,
  DIDs, module maps as a brand-pack source).
- **Exists already:** the licensing baseline — clean-room policy, allowed dependency licences
  (MIT/BSD/Apache-2.0, SPEC §7), packs currently sourced from OBDb-derived data (in-flight PR #39)
  and the owner's VW CC manuals (CHANGELOG 0.1.6); `docs/research/awesome-automotive-can-id-assessment.md`
  and `references.md` collect open data sources.
- **Gap:** a **rights/legal determination** — ODIS/VCP data is proprietary; using it would conflict
  with the clean-room and licensing posture unless the owner has authorized access and a use plan.
  No use case is defined in the repo.
- **Next actions:** (1) owner decision: does Revline pursue ODIS/VCP-derived data at all, under what
  license/authorization, and for which use cases? (2) only then a child task per approved use case.
- **Blockers:** owner/legal decision. **Routed via Repo Lead.** No implementation until decided —
  this is exactly the kind of scope question PROD-010 says to escalate, not guess.

## 3. Offline replay

- *Inferred meaning:* replay recorded vehicle/adapter traffic offline (no car) for development,
  testing and review.
- **Exists already (strong):** capture importer — candump, PCAN `.trc`, Android btsnoop, ELM
  transcripts → draft procedures (CHANGELOG 0.1.7; `tools/capture_to_procedure.py` in the private
  decode repo); TP2.0 simulator replays the CC engine's 3,965 recorded exchanges byte-for-byte
  (`tp20_sim_test.dart`, CHANGELOG); built-in Demo ELM327 emulator (`obd_core/lib/src/demo`);
  `.revline` drive sessions + Drives viewer; `docs/research/icarsoft-vci-traces.md` documents trace
  replay; `docs/research/references.md` lines 289/329/351 list replay as a competitor/common feature.
- **Gap:** the capability exists as **test/development infrastructure**, not as a documented user
  feature decision. Whether to productize (e.g., user-loadable captures, desktop replay UI) is
  undefined in the repo.
- **Next actions:** (1) owner decision: keep internal (status quo, no work) or productize (then a
  child task with scope + QA under PROD-060/090); (2) if productized, reuse the importer +
  simulator paths above rather than new plumbing.
- **Blockers:** none hard; owner use-case decision only.

## 4. Driver-ID trip-level validation

- **No repo source found** (see source note) and the phrase is ambiguous. Plausible readings
  (*inferred*, none confirmed):
  a. trip/drive recordings attributed and validated per driver (multi-driver households, garage);
  b. software-driver identification for serial adapters (Windows driver context — cf. PROD-100.1
     Windows packaging verification);
  c. driving-style/trip validation as described in `references.md` (trip records, driving-style score).
- **Exists already:** drive library + recorder + auto-stop guard (CHANGELOG 0.1.17), garage with
  multiple cars by VIN, drives viewer/chart/export — none driver-attributed.
- **Next actions:** (1) ask the owner (via Repo Lead) for the originating conversation/context and
  the intended meaning; (2) only then define acceptance and, if approved, a child task.
- **Blockers:** owner clarification. **Routed via Repo Lead.** Deliberately not guessed at.

## What the next agent should do

1. Do **not** implement any of the four items yet: #2 and #4 need owner decisions, #1 needs
   hardware/access, #3 needs a product decision.
2. When the owner answers #2/#4 (via the Lead), convert the answer into child task records here or
   under PROD-040.x, then close this tracking record with the links.
3. Keep this document updated as opportunities mature; it is the single tracking place for
   PROD-010.1's acceptance list.