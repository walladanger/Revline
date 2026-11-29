# Header details panel and REC pill — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tapping the top bar's car / protocol area drops down every connection detail, and the record button becomes a labelled REC pill that glows and pulses while recording.

**Architecture:** The panel is an `OverlayPortal` owned by the shell header, placed under the header's rect, so it floats over the page without changing the measured header height that the glass bars use. Panel content comes from one pure function over `VehicleRepository`. The REC pill and its glow are their own widgets, driven by a 20 fps `Timer` (not a ticker) so the bar blur isn't redrawn 60 times a second.

**Tech Stack:** Flutter 3.50.1 / Dart 3.14, provider, obd_core.

**Spec:** `docs/superpowers/specs/2026-11-29-header-details-design.md`

**Execution:** native (Warwick: "Finish it").

## Global Constraints

- Panel opens for `connected`, `connecting`, `reconnecting`, `waitingForCar`; `idle` / `failed` tap opens Connect.
- Glow: 2 s per pulse; blur 5 → 13 px, spread 0 → 2 px, opacity 0.23 → 0.58 of `t.danger`; ease-in-out; steady (blur 9, spread 1, opacity 0.4) when `MediaQuery.disableAnimations` is true.
- Hz leaves the bar below 560 px width.
- Version `0.1.13-header.1+13`.
- No change to writes, gates or the Details tab content.

## Review Focus

- Panel open, then the adapter drops (reconnecting → failed): panel must close, no stale overlay. → Task 3 test `panel closes when the connection fails`.
- Panel open, user switches page via the nav: panel must not stay over the new page. → Task 3 test `page change closes the panel`.
- Recording longer than an hour: time reads `1:02:05`, not `62:05`. → Task 2 test `elapsedText formats hours`.
- Native dongle (no `AdapterInfo`): panel shows "—", doesn't throw. → Task 2 test `details with no adapter info`.
- Studio preset on a phone: tapping its single-line status opens the panel too. → Task 3 test `studio header opens the panel`.

---

### Task 1: Data — serial speed, protocol facts, tab request

**Files:**
- Modify: `app/lib/data/repositories/vehicle_repository.dart` (connection getters)
- Modify: `app/lib/data/repositories/garage_repository.dart`, `app/lib/ui/features/vehicle/car_panel.dart`
- Create: `app/lib/ui/features/connect/connection_details.dart` (pure helpers)
- Test: `app/test/header_details_test.dart`

**Interfaces — produces:**
- `int? VehicleRepository.lineBaud` — `activeBaud` of the `SerialObdTransport` in use, else null.
- `String shortProtocol(String atdp)` — text inside the parentheses, else the text without `SAE `.
- `String? busSpeedOf(ObdProtocol p)`, `String? idSizeOf(ObdProtocol p)`.
- `String elapsedText(Duration d)` — `m:ss`, or `h:mm:ss` from one hour.
- `void GarageRepository.requestTab(String carId, int tab)`, `int? GarageRepository.takeTabRequest(String carId)` (no notify on take).

- [ ] Tests: `shortProtocol('ISO 15765-4 (CAN 11/500)') == 'CAN 11/500'`; `shortProtocol('SAE J1850 PWM') == 'J1850 PWM'`; `busSpeedOf(can11_500) == '500 kbit/s'`, `busSpeedOf(can29_250) == '250 kbit/s'`, `busSpeedOf(j1850Pwm) == '41.6 kbit/s'`, `busSpeedOf(j1850Vpw) == '10.4 kbit/s'`, `busSpeedOf(kwpFast) == '10.4 kbaud'`, `busSpeedOf(user1) == 'set in the adapter'`; `idSizeOf(can29_500) == '29-bit'`, `idSizeOf(iso9141) == null`; `elapsedText(42 s) == '0:42'`, `elapsedText(1 h 2 m 5 s) == '1:02:05'`; `lineBaud` is 38400 over a `SerialObdTransport` on a `DemoSerialLink` with `baud: 38400`, null for `DemoTransport`.
- [ ] Run `flutter test test/header_details_test.dart` → fails (missing symbols).
- [ ] Implement; `CarPanel.build` takes a pending tab for its car.
- [ ] Run → pass. Commit.

### Task 2: Details content and panel widget

**Files:** `app/lib/ui/features/connect/connection_details.dart`; test in `app/test/header_details_test.dart`

**Interfaces — produces:**
- `class DetailGroup { String title; List<(String, String)> rows; String? warning; }`
- `List<DetailGroup> connectionDetails(VehicleRepository v)` — groups `Car bus`, `Adapter`, `Live`, `Car`, in that order; "—" for unknown.
- `class ConnectionDetailsPanel extends StatelessWidget { onAdapterSettings, onCarDetails }`

- [ ] Tests: connected demo → `Car bus` has `('Bus speed', '500 kbit/s')`, `('IDs', '11-bit')`; `Adapter` has `('Serial speed', 'none (Demo link)')`; `Live` has refresh row ending ` Hz`; a fresh `VehicleRepository()` (no info) → every value is `—` or a state word, no throw.
- [ ] Implement; panel uses `t.surfaceHigh`, blur 14 when `settings.glassBars`, rows label/value with `SelectableText` values, two `OutlinedButton`s.
- [ ] Run → pass. Commit.

### Task 3: Header — tap to open, overlay, Hz on narrow, Studio

**Files:** `app/lib/ui/shell.dart`; test `app/test/header_details_test.dart`

**Interfaces — consumes:** Task 2 panel; `showConnectSheet`; `ShellNav.go`; `GarageRepository.requestTab`.
**Produces:** `_Header({required Section section})` (stateful), key `ValueKey('header-details')` on the tap area, panel key `ValueKey('details-panel')`.

- [ ] Tests (full `RevlineApp`, phone 412×900): idle tap → `ConnectSheet` shown, no panel; connected demo tap → panel with `Bus speed`; tap again → closed; tap outside (barrier) → closed; nav to Care → closed; disconnect → closed; Studio preset tap → panel; Hz text absent from the bar at 412 px; *Car details* → Vehicle page with the Details tab selected.
- [ ] Implement with `OverlayPortalController`, header rect from a `GlobalKey`, barrier from header bottom to screen bottom, 160 ms fade/slide (instant with reduced motion).
- [ ] Run → pass. Commit.

### Task 4: REC pill and glow

**Files:** Create `app/lib/ui/features/record/rec_pill.dart`; modify `app/lib/ui/shell.dart`; test `app/test/header_details_test.dart`

**Interfaces — produces:** `RecGlow({required bool on, required Widget child})`, `RecPill({required VehicleRepository v, required VoidCallback onStart, required VoidCallback onStop})`; `RecGlow.levelAt(double phase)` → `(blur, spread, opacity)`.

- [ ] Tests: `RecGlow.levelAt(0) == (5, 0, 0.23)`, `levelAt(1) == (13, 2, 0.58)`; idle connected pill shows `REC`; tap → `v.logging` true, pill shows `0:00`, after 2 s of fake time shows `0:02`; tap → stop; with `disableAnimations` the glow's shadow doesn't change between frames.
- [ ] Implement; replaces `_RecButton`; Studio pill wrapped in `RecGlow(on: v.logging)`.
- [ ] Run → pass. Commit.

### Task 5: Screenshots, full suite, release notes

**Files:** Create `app/test/header_shots_test.dart` (tag `shots`); `app/pubspec.yaml`, `app/lib/version.dart`, `docs/CHANGELOG.md`, `docs/SPEC.md`

- [ ] Shots: `header_phone_closed`, `header_phone_open`, `header_phone_recording`, `header_phone_studio_open`, `header_phone_idle`.
- [ ] `flutter analyze` clean; `flutter test --exclude-tags shots,perf` all pass; `dart test` in obd_core unaffected.
- [ ] Version bump, changelog entry, SPEC phase line. Commit, push branch (no merge).
