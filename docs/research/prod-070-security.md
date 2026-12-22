# PROD-070 — Security, privacy, dependency and license review

Task: PROD-070 (AGENTS.md §5). Owner: Lead Programmer (OpenBot). Branch: `prod-070-security`,
stacked (merge order #45 → #47 → #48 → #49 → #50 → this). Base: `main` `80ede1f`. Date: 2026-12-15.
Dependencies PROD-020 (done, PR #46), PROD-040 (IMPLEMENTING), PROD-050 (PR #50): this pass
covers the software-side review now; final acceptance re-gates after PROD-040 lands. No code changed.

## 1. Trust boundaries

| Boundary | Control | Evidence |
|---|---|---|
| Phone ↔ desktop Link | Per-session pairing token, checked server-side; LAN-only (`HttpServer.bind` on chosen port, no cloud path exists) | `io_bits_io.dart:221–249`, `features/link`; app_smoke_test (P0-10) |
| Vehicle writes | `ServiceStep.isRead` derived from the request's service id regardless of `kind`; conditions (RPM/voltage/STN); code clear double-confirm; TP2.0 clear behind ignition/engine/battery gates + verified procedure | `service_function.dart:121`, `just_works_test.dart` |
| Logs/captures/exports | One shared redaction path | `src/log/redact.dart`, `redact_test.dart` |
| Adapter input parsing | ELM response validation, ISO-TP sequence checks (deep fixes: PROD-030.1/.2, Codex PR #33 REVIEW); corrupt CSV → `FormatException` | `isotp_sequence_test.dart`, `session_test.dart:200` |
| Platform IO | Typed `UnsupportedError` stubs; platform-native path building (ScanRecorder fix `76f5aee`) | app suite green |

## 2. Secrets scan (repo-supported greps, 2026-12-15)

- `app/lib`, `packages/*/lib`, `tools`: **no hardcoded secrets** (patterns: api key/secret/password/
  private-key blocks/AKIA ids). The only `secrets.*` references are GitHub repo secrets in
  `.github/workflows/builds.yml` (REVLINE_KEYSTORE_* / PASSWORD / ALIAS / CERT_SHA256).
- Signing-secret hygiene is **well-gated**: used only when `github.event_name != 'pull_request'`;
  a partially-set secret set fails the run with an actionable error (builds.yml:343–356); PRs get
  empty values and a debug-signed APK with an explicit warning message (builds.yml:361). No secret
  values appear anywhere in the repo (never record them — confirmed).

## 3. Permissions and sensitive data

Android manifest is scoped and purpose-bound (BLUETOOTH_SCAN `neverForLocation`, CONNECT, legacy
caps at SDK 30; WRITE_EXTERNAL_STORAGE cap 29; CAMERA for QR; WAKE_LOCK; no cloud permissions) —
full list in `docs/research/prod-050-integration.md` §2. Sensitive data: VIN/cal IDs live in local
SharedPreferences only; no analytics, no accounts, no telemetry (SPEC §3 non-goals; grep: no
analytics SDK in `app/pubspec.yaml`).

## 4. Dependency and license review (direct deps, `app/pubspec.yaml` + `packages/obd_core/pubspec.yaml`)

app: material_ui, provider, shared_preferences, path_provider, share_plus, universal_ble,
flutter_classic_bluetooth, qr_flutter, mobile_scanner, wakelock_plus,
flutter_local_notifications, file_selector, crypto, desktop_drop, logging, path, archive, ffi
(+ local `obd_core`, `serial_ffi`; dev: flutter_test, flutter_lints). obd_core: logging (+ test).
All are established packages under MIT/BSD/Apache-2.0-style licences, matching the SPEC §7 allowed
list. **Residual (recorded, not resolved here):** a full transitive-dependency licence/version
audit (e.g. `dart pub deps --json` + a licence checker, or FOSSA/ScanCode-class tooling) is not
repo-supported and `flutter pub get` is locally limited by the Windows Developer Mode symlink
constraint (PROD-020 evidence doc); recommend the owner schedule it on a CI runner as part of the
PROD-070 final gate. No known-unsafe direct dependency found.

## 5. Insecure defaults and failure behaviour

- Debug-signed APK fallback prints an explicit warning and cannot silently masquerade as a release
  (builds.yml:356–361); release tags must be signed with the Revline key or the run fails.
- Windows artifacts are currently **unsigned** — tracked in issue #26 / PROD-100.1 (Codex); listed
  here as a known residual risk, not a new finding.
- Failure behaviour: timeouts close rather than hang (ElmSession hard timers), stubs fail loudly
  with typed errors, write paths require explicit confirmation. No destructive default path found.

## 6. Verdict

- Trust boundaries, secrets, permissions, sensitive data, direct-dependency licences, insecure
  defaults and failure behaviour: **reviewed; no unresolved release-blocking risk found in
  software scope**.
- Residuals (owner-scheduled): transitive dependency licence/version audit on CI; Windows signing
  (issue #26); ODIS/VCP-type data rights (PROD-010.1 §2). PROD-040/050 completion re-gates final
  acceptance. Status: REVIEW (OpenBot).