---
title: Revline — Project Summary
date: 2027-01-02
version: "1.1"
audience: Engineering Team, Architects, Stakeholders
---

# Revline — Project Summary

## 1. Executive Summary

Revline is a local-first OBD super app for cars: a single Flutter codebase that runs on Android, iOS, Windows, macOS and Linux and talks to common ELM327-family adapters over Bluetooth LE, Bluetooth Classic, Wi-Fi, USB and a built-in demo ECU. It combines live gauges, trouble codes, a multi-car garage, an odometer-driven service ("Care") schedule, drive recording to `.revline` files with live quality tracking and benchmarks, a phone-to-desktop LAN link, a raw AT/OBD terminal with a CAN-trace workspace, read-only UDS/K-line/TP2.0 module scans, per-make data packs and a full vehicle simulator for hardware-free development. The protocol core (`packages/obd_core`) is pure Dart and transport-agnostic, built clean-room from SAE J1979 formulas and the ELM327 datasheet; the app layer is MVVM with `provider`. There is no cloud component — everything stays on the device or the local network.

## 2. Architecture Overview

![High-Level Architecture](diagrams/high-level-architecture.drawio.png)

The system has three moving parts:

- **The adapter and the car.** A standard OBD adapter bridges the vehicle's diagnostic bus (OBD-II on CAN, K-line KWP2000, or TP2.0) to the device. Revline never talks to the car directly; it speaks AT commands and OBD/UDS requests to the adapter.
- **The Revline app.** One Flutter codebase produces the phone/tablet experience (connect, live data, codes, garage, care, recording) and the desktop experience (Drives library, charts, compare, remote dash). Both builds embed the same `obd_core` protocol engine.
- **Data packs and local storage.** Per-make data packs (DTC text, service guides, UDS profiles) are installed by link or file and matched by VIN. Recorded drives, CSV exports, the debug log and settings live in local storage; by design there is no cloud sync.

Two simulation layers let the whole app run with no hardware: the **Demo ECU** (`DemoElm327`, K-line and TP2.0 simulators inside `obd_core`) and the newer **Vehicle Simulator** (`src/simulator/`) — profile-driven virtual cars with scripted scenarios and fault injection (timeouts, malformed frames, disconnects, unsupported commands) exposed through `InProcessSimulatorTransport` and a desktop simulator workspace. Both also power the automated test suite, which exercises the protocol stack end to end without an adapter.

Key design decisions:

| Decision | Rationale |
|---|---|
| Pure-Dart protocol core, transports injected as `ObdTransport` | One protocol implementation for every platform and adapter type; hardware-free testing via `DemoTransport` |
| MVVM + `provider` in the app | Official Flutter guidance; repositories are `ChangeNotifier`s the UI listens to |
| Clean-room licensing | Formulas from SAE J1979 and the ELM327 datasheet only; GPLv3 projects (OpenOBD etc.) used for ideas, never code |
| Local-first, LAN-only Link | No accounts, no cloud; phone ↔ desktop streaming uses a QR code and a token-checked WebSocket |
| Read-only diagnostics by default | Service functions (oil reset, EPB, battery registration) are gated behind verified data packs; security-access bypasses are explicitly a non-goal |

## 3. Processing Pipeline

![Processing Pipeline](diagrams/processing-pipeline.drawio.png)

A live-data reading travels six stages:

1. **Transport** — an `ObdTransport` implementation moves bytes. Implementations: `universal_ble` (BLE), `flutter_classic_bluetooth` (Classic SPP), Wi-Fi TCP with discovery, Android USB OTG (`usb-serial-for-android`), desktop serial via `serial_ffi` (Windows COM, Linux tty, macOS `cu.*`), and `DemoTransport`. The protocol layer only ever sees bytes in and bytes out.
2. **Adapter session** — `ElmSession` (`packages/obd_core/src/elm/`) runs the init sequence (`ATZ E0 L0 S1 H1 AT1 SP0` → `AT I`, `AT @1`, `AT RV`), auto-detects the protocol (`AT SP0`), and reassembles ISO 15765-4 (ISO-TP) multi-frame CAN responses. The connection is tracked as ordered **handshake stages** (`src/handshake/connection_stages.dart`) so the connect screen can show exactly which step is running, passed or retrying, with tx/rx evidence lines.
3. **OBD client** — `ObdClient` (`packages/obd_core/src/obd_client.dart`) discovers supported PIDs with the `00/20/40…` chain, batch-polls PIDs (multi-PID requests when the adapter supports them), and implements OBD modes 01/02/03/04/05/06/07/09/0A including DTC decode, freeze frame and readiness monitors.
4. **Computation** — the PID table applies SAE J1979 scalings to produce `PidReading`s grouped into a `LiveFrame` with its cycle time (the displayed Hz). Trip computer, alarms and Care maths run on these readings; VIN decoding turns mode 09 output into maker/year/region plus a check digit.
5. **App state** — `VehicleRepository` owns the connection, polling loop and recording; `GarageRepository`, `CareRepository`, `DriveLibrary`, `LinkRepository`, `PackRepository` and `SettingsRepository` hold the rest of the state. All are `ChangeNotifier`s.
6. **Presentation & persistence** — gauge cards, HUD and full-screen dash skins are drawn with `CustomPainter` from the active style preset's tokens. Recording writes `.revline` drive files (JSON Lines: header, `{"s":…}` samples, event markers, code/readiness snapshots, `{"end":…}`) plus CSV export.

Off the main path, the deep-dive scanners plug into stage 3: the generic UDS module scan probes the standard `7E0–7E7` pairs (brand-agnostic, pack-extendable), the K-line scan tries ISO 14230-2 fast init before falling back to the 5-baud wake, and TP2.0/KWP2000 channels cover pre-MQB VW-group modules.

## 4. Core Components

![Component Relationships](diagrams/component-relationships.drawio.png)

### `packages/obd_core` — protocol core (pure Dart)

| Component | File(s) | Responsibility |
|---|---|---|
| `ObdTransport` | `src/transport.dart` | Byte-level link interface (`connect`/`write`/`incoming`/`done`); every adapter type implements it |
| `ElmSession`, `Protocols` | `src/elm/` | ELM327 AT layer, protocol definitions and auto-detect, ISO-TP parser |
| `ObdClient` | `src/obd_client.dart` | High-level OBD API: PID discovery, batched polling, modes 01–0A, `LiveFrame` production |
| PID table | `src/pids/pid_table.dart` | `PidDef` definitions with J1979 formulas, units, min/max |
| DTC decode | `src/dtc.dart` | Code parsing and description lookup |
| UDS scan | `src/uds/generic_scan.dart`, `module_scan.dart`, `brand_pack.dart`, `uds_services.dart`, `service_function.dart` | Brand-agnostic `7E0–7E7` probe, pack-driven `UdsProfile`, identification DIDs, gated service functions |
| K-line | `src/kline/` | `KLinePort` (5-baud wake + fast init), module scan, KWP2000 sessions |
| TP2.0 | `src/tp20/` | TP2.0 channels, KWP2000 over CAN-port adapters |
| Monitors | `src/monitors/` | Mode 05/06 test records with UAS ladder scaling |
| Data packs | `src/packs/data_pack.dart`, `pack_screen.dart` | Per-make database format: DTC text, models, guides, specs, UDS profile, live DIDs |
| Drive sessions | `src/session/drive_session.dart` | `.revline` JSONL format: channels, samples, events, snapshots |
| Computed values | `src/computed/`, `src/care/`, `src/vehicle/` | Trip computer, alarms, service schedule maths, VIN decode |
| Native dongle | `src/dongle/` | Binary-framed dongle protocol, session client, pack loader, VAG UDS |
| Demo ECU | `src/demo/` | `DemoElm`, K-line and TP2.0 simulators for hardware-free runs and tests |
| Vehicle simulator | `src/simulator/` | `VehicleSimulator`, `SimVehicleProfile`, `SimScenario` scripts and `SimFault` injection (timeout, malformed, noData, disconnect…) over `InProcessSimulatorTransport` |
| Quality & benchmarks | `src/session/quality.dart`, `benchmark.dart` | `QualityTracker` grades recorded reads (`CellQuality`), `BenchStep`/`BenchResult` measure adapter speed |
| CAN trace | `src/can/can_trace.dart` | `CanTraceSummary`/`CanTraceChannel` capture and channel stats for the terminal's CAN workspace |
| Handshake stages | `src/handshake/` | `HandshakeAttemptTracker` models the connect sequence as observable stages with evidence |
| Brand live data | `src/uds/brand_live.dart` | `BrandLiveReading` — pack-driven manufacturer live PIDs with scaling |
| Logging | `src/log/` | `RevLog` with redaction helpers |

### `packages/serial_ffi` — desktop serial (pure Dart, `dart:ffi`)

`FfiSerialLink` implements `ObdTransport` over native serial ports: `WindowsPort` (COM, USB and Bluetooth Classic adapters), `PosixPort` (Linux `tty`, macOS `cu.*`), plus port listing. This is what makes classic Bluetooth and USB adapters work on the desktop.

### `app/` — Flutter application (MVVM + provider)

| Layer | Contents | Responsibility |
|---|---|---|
| `data/repositories/` | `vehicle_repository.dart`, `garage_repository.dart`, `care_repository.dart`, `drive_library.dart`, `link_repository.dart`, `pack_repository.dart`, `settings_repository.dart` | Stateful app logic as `ChangeNotifier`s; `VehicleRepository` owns connection + polling + recording |
| `data/services/` | `ble_transport.dart`, `classic_transport.dart`, `usb_otg.dart`, storage/data-folder, debug log, exporters, pack IO, reminders | Platform integrations behind small interfaces with `*_io.dart` / `*_stub.dart` conditional imports |
| `ui/core/` | `tokens.dart`, `gauges.dart`, `glass_bars.dart`, `surfaces.dart` | Design system: five style presets (Garage, Telemetry, Workshop, Glass, Studio) as a `ThemeExtension`; all gauges/charts are `CustomPainter` |
| `ui/features/` | live, dash, codes, vehicle (garage + car catalogue with traced drawings), care, drives, terminal (CAN workspace/trace), link, service, packs (pack live view), settings, storage, debuglog, logging (debug/benchmark/quality/recording tabs), simulator, record | One folder per screen; the shell's nav sections map 1:1 to these |
| `data/cars/` | car catalogue, lookup, car shapes, traced drawings | Per-model outlines/photos rendered with `CustomPainter`; drawings are generated tool-side (`tools/car_trace/`) and checked in as data |
| `ui/shell.dart` | — | Navigation shell with sections: Live, Codes, Vehicle, Service, Care, Drives, Dash, Terminal, Link, Settings, More |
| `main.dart` | — | Dependency wiring: repositories, transports, debug log from first line, licence collection |

### Phone ↔ desktop Link

`LinkRepository` hosts a WebSocket server on the desktop (default port 35100) and shows a QR code encoding `revline://link?h=…&p=…&k=…` (host, port, token). The phone scans it and streams live frames to the desktop's remote dash. Token-checked, LAN-only, no cloud.

## 5. Data Contracts

### `.revline` drive file (JSON Lines, format 1)

| Line type | Shape | Notes |
|---|---|---|
| Header | `{"revline":"session","format":1, …identity…, "channels":[…]}` | Car identity, codes context, channel definitions |
| Sample | `{"s":0.512,"v":[812,0,21,null,12.41]}` | Seconds since start; one value per channel, metric units as reported |
| Event | `{"e":"link lost","s":31.2}` | Disconnects, link loss, user events |
| Snapshot | `{"k":"codes","s":40.0,"dtcs":[…]}` | Identity, codes, freeze frame, readiness, module scan |
| End | `{"end":true,"s":1510.2,"rows":15004}` | Written when recording stops |

JSON Lines means a file cut short by a crash or flat phone still opens — the viewer scans for `{"s"` lines without decoding everything.

### `ObdTransport` interface

| Member | Type | Purpose |
|---|---|---|
| `kind` / `name` | `TransportKind` / `String` | Adapter type and human-readable name |
| `incoming` | `Stream<Uint8List>` | Raw bytes from the adapter |
| `isConnected` / `done` | `bool` / `Future<void>` | Link state and drop notification |
| `connect()` / `write()` / `disconnect()` | futures | Lifecycle |

### Data pack contents (per make)

DTC descriptions, vehicle models, maintenance schedules and guides, service procedures (gated runner), specs, and a `uds` profile section (probe targets, DTC read chain, identification DIDs, read-only manufacturer live DIDs with scaling). `UdsProfile.fromScan` generates a pack section from the owner's own measured scan — brand support is data, not per-make Dart code.

## 6. Infrastructure & Deployment

![Build & Deployment](diagrams/build-deployment.drawio.png)

- **Local checks**: `dart test` in `packages/obd_core` and `packages/serial_ffi`; `flutter test` in `app/`; analyzer via `analysis_options.yaml`.
- **CI**: GitHub Actions **Builds** workflow (`.github/workflows/builds.yml`), manually dispatched, builds Windows zip, Linux tar.gz and Android APK, optionally a zipped macOS `.app`.
- **Android signing**: one permanent release key created by `tools/make-signing-key.cmd` (never overwrites; sets repo secrets). With secrets set, CI signs and verifies against `REVLINE_CERT_SHA256` so updates install over the old version and keep data; without secrets a hand-started run produces a debug-key test APK.
- **Android targets**: compileSdk 37, targetSdk 36, minSdk 24.
- **Licences**: MIT project licence; dependencies restricted to MIT/BSD/Apache-2.0 and credited under Settings → Licences; DM Sans font under SIL OFL.

## 7. Extension Patterns

**Add a new transport.** Implement `ObdTransport` (`packages/obd_core/lib/src/transport.dart`), usually in `app/lib/data/services/` next to `ble_transport.dart`. Wire it into the connect sheet (`app/lib/ui/features/connect/connect_sheet.dart`) and the transport tab in `transport_specs.dart`. Add a `DemoTransport`-backed test so it runs hardware-free.

**Add a PID.** Append a `PidDef` to `packages/obd_core/lib/src/pids/pid_table.dart` with its J1979 formula, units and range. Gauges, the telemetry picker and recording pick it up automatically; the picker's "supported sensors" filter comes from mode 00 discovery, so unsupported PIDs never show a fake value.

**Add a brand pack.** Packs are data: extend the pack format parsed by `packages/obd_core/lib/src/packs/data_pack.dart`. For UDS scan profiles use the `uds` section (see `src/uds/brand_pack.dart`); you can generate a starting profile from a real car with `UdsProfile.fromScan` / `toJson` instead of hand-copying address tables. Install flow lives in `app/lib/data/services/packs/`.

**Add a screen.** Create `app/lib/ui/features/<feature>/<feature>_view.dart`, add a `Section` value in `app/lib/ui/shell.dart`, and read state from an existing repository or add one under `app/lib/data/repositories/`. Read colours/radii/labels from `RevlineTokens` — never hard-code them — so all five style presets keep working.

## 8. Rules & Anti-Patterns

- **Do** keep `obd_core` pure Dart and transport-agnostic; platform code belongs in `app/` or `serial_ffi`.
- **Do** show `--` / "no signal" for PIDs the car doesn't support; never fabricate a 0.
- **Do** gate vehicle-changing operations (clear codes, service resets) behind confirmation; code-clear is disabled while the engine runs unless confirmed twice.
- **Do** follow the AGENTS.md tracker workflow: claim a task ID, commit and push verified checkpoints, record evidence.
- **Don't** bypass security access, SFD/SGW gates, immobilisers or odometer limits — Revline detects and explains gated features; it never defeats them.
- **Don't** copy GPL code (OpenOBD, OBDGauge, FoxTune, LibreTune) or third-party DTC/address databases; content comes from public standards or the owner's own measurements.
- **Don't** add cloud dependencies or analytics; local-first is a product requirement.
- **Don't** hard-code UI colours — read from the token set.

## 9. Dependencies

| Package | Scope | Licence | Purpose |
|---|---|---|---|
| `provider` | app | MIT | MVVM state (ChangeNotifier + InheritedProvider) |
| `universal_ble` | app | BSD-3 | BLE adapters (chosen over paid flutter_blue_plus) |
| `flutter_classic_bluetooth` | app | MIT | Classic SPP on Android |
| `shared_preferences`, `path_provider` | app | BSD | Settings and file locations |
| `share_plus`, `file_selector`, `desktop_drop` | app | MIT / BSD / Apache-2.0 | Sharing, file picking, drag-and-drop drives |
| `qr_flutter`, `mobile_scanner` | app | MIT / Apache-2.0 | Link QR code and scanning |
| `flutter_local_notifications`, `wakelock_plus` | app | MIT / BSD | Care reminders, screen hold |
| `archive`, `crypto`, `ffi`, `logging`, `path` | app/core | MIT / BSD | Pack zips, hashes, FFI, logging |
| `material_ui` | app | MIT | Extended Material widgets |
| `usb-serial-for-android` | app (native) | Apache-2.0 | Android USB OTG serial |
| `test`, `flutter_test`, `flutter_lints` | dev | BSD | Testing and linting |

Gauges and drive charts are drawn with `CustomPainter` (no commercial gauge libraries).

## 10. Code Structure

```
Revline/
├── app/                          # Flutter app (MVVM + provider)
│   ├── lib/
│   │   ├── main.dart             # DI wiring, debug log, licences
│   │   ├── data/
│   │   │   ├── models/           # garage_car, terminal_traffic
│   │   │   ├── repositories/     # vehicle, garage, care, drives, link, pack, settings
│   │   │   └── services/         # transports, storage, log, export, packs, platform shims
│   │   └── ui/
│   │       ├── shell.dart        # nav sections
│   │       ├── core/             # tokens (5 presets), gauges, glass bars, surfaces
│   │       └── features/         # live, dash, codes, vehicle, care, drives, terminal,
│   │                             # link, service, packs, settings, storage, debuglog…
│   └── test/
├── packages/
│   ├── obd_core/                 # pure-Dart protocol core (transport-agnostic)
│   │   ├── lib/src/              # elm, obd_client, uds, kline, tp20, packs, session,
│   │   │                         # pids, dtc, computed, care, vehicle, dongle, demo,
│   │   │                         # simulator, can, handshake, log
│   │   └── test/                 # 616 tests (47 files) incl. demo-ELM end-to-end
│   └── serial_ffi/               # dart:ffi serial ports (Windows/Linux/macOS)
├── docs/
│   ├── SPEC.md                   # product spec (goals, requirements, design system)
│   ├── CHANGELOG.md              # version history
│   ├── session-format.md         # .revline file format
│   ├── engineering/              # audit, work queue, blockers, session state
│   ├── research/                 # protocol and ecosystem research notes
│   └── diagrams/                 # architecture diagrams (draw.io + PNG)
├── tools/                        # signing key generator, pack builder, versioner, car trace, helpers
├── .github/workflows/            # builds.yml, create-apk.yml, bluetooth-checks.yml, car-drawings.yml, defender-diagnostic.yml
├── AGENTS.md                     # production operating standard + live task tracker
└── README.md
```