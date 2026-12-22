# Revline — Product Spec (v0.1 "Scanner + Link")

Status: approved direction 2026-11-19 · Owner: Warwick · Codebase: Flutter (one codebase → Android, iOS, Windows, macOS, Linux)

## 1. Problem

Car people juggle three kinds of tool: a phone OBD2 scanner (Car Scanner, Torque, OBDeleven), a desktop tuner for standalone ECUs (TunerStudio, closed-source, $70–100, no iOS, Android dash abandoned since 2018), and a notebook for maintenance. None of them works on every platform and every adapter type:

- **efi2000.com** (browser-only TunerStudio alternative) can't run on iOS at all (Safari has no Web Serial/Web Bluetooth) and can't use Wi-Fi or Classic-Bluetooth ELM327s, the most common adapters.
- **TunerStudio** has no OBD2 support and no mobile tuning.
- **OpenOBD** (GPLv3, Android-only) is clean and loved, but has no Wi-Fi/USB adapters, no reconnect, no iOS, and is km-only.

## 2. Goals (v0.1)

1. Connect to any common ELM327-family adapter (BLE, Classic BT on Android, Wi-Fi TCP, built-in Demo ECU). Target: first live gauge in **under 10 s** after you tap Connect on a known adapter.
2. Live data that feels instant: batched PID polling on CAN; show the cycle rate (Hz). Target ≥ 8 Hz for 4 fast PIDs on an OBDLink/vLinker over CAN.
3. Read, explain and clear trouble codes (stored, pending, permanent, plus freeze frame and readiness), with a confirmation step before clearing.
4. "Care": an odometer-driven service schedule in **miles or km** (whichever comes first, distance or time), with the odometer read from the car (PID A6) when supported.
5. Phone ↔ desktop **Link** over the LAN with no cloud: the desktop shows a QR code, the phone scans it and streams its live data to the desktop's big-screen dash.

## 3. Non-goals (v0.1)

| Out of scope | Why |
|---|---|
| Standalone-ECU tuning (Speeduino/rusEFI INI, MSQ, burn) | Milestone v0.2. Architecture reserves `packages/tune_core` (msEnvelope framing + INI parser) |
| Manufacturer UDS coding/adaptations (VAG long coding etc.) | Needs STN-class adapters, backups and undo; later |
| SFD/SGW unlocks, immobiliser, odometer edits, emissions-defeat tuning | Never. We detect and explain gated features; we don't bypass them |
| Cloud accounts/sync | Local-first by design; LAN Link only |

## 4. Users & stories

**Weekend DIYer (phone, cheap adapter)**
- As a DIYer, I want to plug in any $15 adapter and see RPM/coolant/speed so I know the car is healthy.
- As a DIYer, I want plain-English code descriptions and to clear the check-engine light after a repair.
- As a DIYer, I want the app to tell me when the oil change is due, in miles, without me doing math.
- As an iPhone owner, I want BLE and Wi-Fi adapters to work, because iOS can't use Classic Bluetooth.

**Enthusiast / tuner (phone + laptop in the car)**
- As an enthusiast, I want to choose what each gauge shows and switch its style (arc, needle, digital, bar) with a tap.
- As an enthusiast, I want min/max per gauge and a CSV log I can open later.
- As an enthusiast, I want my laptop to mirror the phone's live data on a big screen without signing in anywhere.
- As a power user, I want a raw terminal to send AT/OBD commands and see the adapter's exact replies.

**Edge cases**
- Adapter drops mid-drive (common with BLE clones, about every 35 s) → auto-reconnect and keep logging.
- Car doesn't support a PID → gauge shows `--` and "no signal", never a fake 0.
- Clone adapter → flagged in Vehicle info ("clone ELM327: some features may be slow").

## 5. Requirements

### P0 — must ship
| # | Requirement | Acceptance |
|---|---|---|
| P0-1 | Transports: Demo, BLE (universal_ble), Classic SPP (Android; desktop via the OS serial port), Wi-Fi TCP (with Find), USB serial (Android OTG via usb-serial-for-android; desktop COM/tty via `serial_ffi`) with line-speed detection | Each connects, runs init, reaches the Live screen. Demo needs no hardware |
| P0-2 | ELM init: ATZ E0 L0 S1 H1 AT1 SP0 → I, @1, RV → 0100 → DPN/DP | Protocol shown like "ISO 15765-4 (CAN 11/500)". Voltage pill updates every 5 s |
| P0-3 | Supported-PID discovery (00/20/40… chain, union across ECUs) | "All sensors (N)" lists only supported PIDs |
| P0-4 | Live: 4–8 gauge cards, tap to pick the PID, long-press to cycle the style; RPM LED bar; min/max; Hz | Cards show `--` until data arrives. Min/max can be reset |
| P0-5 | Codes: 03/07/0A + descriptions + freeze frame + readiness (0101); clear (04) with confirmation | Clear disabled while the engine is running (RPM > 0) unless confirmed twice |
| P0-6 | Vehicle: VIN (0902) decode (maker, year, region, check digit), ECU name, cal ID, adapter, protocol | |
| P0-7 | Care: odometer manual + "Read from car" (01A6), schedule with add/edit/record/delete, km/mi | Fraction = min(distance, time); red ≤0, amber ≤10 %, green otherwise; most urgent sorted first |
| P0-8 | Terminal: raw commands, history, quick-command chips | Never throws; shows timeouts |
| P0-9 | CSV logging of the watched PIDs, in display units, keeps logging when you leave Live | File saved; share sheet on mobile |
| P0-10 | Link: desktop WebSocket server + QR; phone connects and streams frames; desktop "Remote" dash | Works on the same Wi-Fi; token-checked |
| P0-11 | Style presets: Garage, Telemetry, Workshop, Glass, Studio (see §6) | Switch in Settings; applies instantly; remembered |
| P0-12 | Units: metric / imperial (mph, °F, psi, mi, MPG) | Persisted |

### P1 — fast follow
**Already in v0.1:** 5 full-screen Dash skins (GT, Twin bar, Pursuit LED, Sport sedan, Vector — original Revline art), a grouped and searchable "Choose telemetry" picker, and a connect sheet with Demo / BLE / Classic / Wi-Fi / USB tabs plus a protocol override.
**Deferred from the 2nd screenshot batch (Warwick, 2026-11-19):** picker quick sets (Essentials / Fuel & air / Temperatures / Clear); an adapter-speed control in the connect sheet; Diagnostics tabs (Vehicle / Readiness / Resets / Advanced → Terminal, CAN bus monitor via ATMA, frame analysis + DBC import).

Auto-reconnect with log continuity · mDNS discovery for Link · adapter self-test/grade · alarms (thresholds + vibration) · HUD mirror mode · 8 card styles · garage (multiple cars by VIN) · maintenance notifications · Mode 06 · PDF health report · USB serial · computed values (fuel rate from MAF, trip MPG, 0–60 timer).

### P2 — design for, don't build
`tune_core`: msEnvelope_1.0 framing (BE length + payload + CRC32), INI parser (clean-room; MIT hyper-tuner ini_parser as a reference), MSQ read/write, MLG v2 reader, VE table editor with live trace, autotune. UDS multi-module scan (0x19/0x22), brand packs, read-only coding viewer.

## 6. Design system — style presets

One token set (`RevlineTokens`, a `ThemeExtension`), five presets (the fifth, **Studio**, is specified under the table). Every widget reads tokens, never hard-coded colours.

| Token | Garage (OpenOBD) | Telemetry (Motorpedia) | Workshop (OBDeleven) | Glass |
|---|---|---|---|---|
| background | `#0E1116` | `#0A0C0F` | `#F4F5F7` | gradient `#070B16 → #131A33` + blurred colour blobs |
| surface | `#161A21` | `#12151A` | `#FFFFFF` | white @ 7 % + 18 px backdrop blur |
| surfaceHigh | `#1E232C` | `#1A1E25` | `#EEF0F3` | white @ 12 % |
| outline | `#2A303B` | `#2B313B` (1 px on every card) | `#E2E5EA` (1 px) | white @ 16 % (1 px) |
| text / muted | `#E8ECF2` / `#8B95A5` | `#E6E9EE` / `#8A93A0` | `#111418` / `#6B7280` | `#F1F5FF` / `#9AA6C3` |
| accent | sky `#38BDF8` | neon green `#22E07A` (chips), cyan `#38BDF8` (links) | ink `#111418` | cyan `#7DD3FC` + violet `#A78BFA` edge glow |
| ok / warn / danger | `#34D399` / `#FBBF24` / `#F87171` | `#22E07A` / `#F5B700` / `#E5484D` | `#16A34A` / `#D97706` / `#DC2626` | `#5EEAD4` / `#FCD34D` / `#FB7185` |
| radius | 20 | 10 | 8 | 24 |
| labels | Sentence case | UPPERCASE, letter-spaced, PID hex tag on each card | Sentence case, bold section headers | Sentence case |
| default card style | Arc | Needle + digital + bar mix | Digital | Arc with glow |
| navigation | Nav rail (≥600 dp) / bottom bar | Same + top action strip (HUD, REC pill) | Same, icon tiles on Home | Same, frosted rail |


**Studio, v2 (2026-11-19, from efi2000 scanner screenshots):** canvas `#F7F8FA`, white surfaces and sidebar, outline `#E1E4E9`, text `#1A1D21` / muted `#5B6573`, accent `#0B5CB8`, radius 8, bundled **DM Sans** (SIL OFL, licence in `assets/fonts`). Desktop layout uses a dedicated 216 px labelled sidebar (outline icons; selected row = stadium pill with a 1.6 px accent outline and a tinted icon disc; red count badges), a grey **● Record ▾** split pill at the top left (menu: gauges on screen / every supported sensor), grey pill segmented controls with a white thumb, grey slab secondary buttons and blue primary buttons.

Gauge styles (all presets): **Arc** (240° sweep from 150°, round caps, stroke 7.5 % of the short side, 450 ms ease), **Needle** (dial with ticks and a red zone from `warnAbove`), **Digital** (big tabular number + MIN/MAX row), **Bar** (segmented horizontal LED bar). The RPM LED strip runs full width, with redline segments in danger colour.

## 7. Architecture

```
efi/ (repo "revline")
├─ packages/obd_core     pure Dart: transport iface, ElmSession, ISO-TP parser, PID table,
│                        DTCs, VIN, Care math, Demo ELM327 emulator, drive sessions (.revline)
├─ packages/serial_ffi   pure Dart (dart:ffi): Windows COM, Linux tty, macOS cu.* ports + listing
├─ packages/tune_core    (v0.2) msEnvelope, INI, MSQ, MLG
└─ app/                  Flutter, MVVM per official guide (provider + ChangeNotifier)
   lib/data/services     transports (ble, classic, wifi, usb_otg, desktop serial, demo), link server/client, storage
   lib/data/repositories vehicle_repository (connection + polling + recording), drive_library, care, settings
   lib/ui/core           tokens/presets, gauges, cards, shell (nav rail)
   lib/ui/features       connect, live, codes, vehicle, care, drives (library + viewer), terminal, link, settings
```

Packages: `universal_ble` (BSD-3; `flutter_blue_plus` is now paid for commercial use), `flutter_classic_bluetooth` (MIT), `provider`, `shared_preferences`, `path_provider`, `share_plus`, `qr_flutter`, `mobile_scanner`, `file_selector`, `desktop_drop` (Apache-2.0). Gauges and drive charts are drawn with `CustomPainter` (Syncfusion gauges are commercial). Allowed licences for dependencies: MIT, BSD and Apache-2.0, credited under Settings → Licences.

Licensing: clean-room. OpenOBD (GPLv3), OBDGauge (GPLv2), FoxTune (GPLv3) and LibreTune (GPLv2) are used for ideas and UX only. Formulas come from SAE J1979 and the ELM327 datasheet. DTC descriptions are our own text.

## 8. Success metrics

- Leading: share of connect attempts reaching Live in under 10 s (target 90 %); crash-free sessions (99 %); Care items recorded per active car (≥ 2 in week 1).
- Lagging: 30-day retention of users who set up Care vs those who don't; Link sessions per desktop install.

## 9. Open questions

- (eng) Which real adapters to certify first? Proposed: OBDLink CX (BLE, iOS), vLinker MC+ (BLE + Classic), generic v1.5 clone (Classic), generic Wi-Fi.
- (legal) App-store distribution of a closed-source app that imports MIT/BSD packages: fine; keep the NOTICE file.
- (design) Should Garage or Glass be the default preset? Shipping with **Garage** as default.
- (eng, v0.2) Speeduino first or rusEFI first for the tuner?

## 10. Phasing

- **v0.1 (this build):** P0 list. Android APK built here; iOS/macOS builds need a Mac or CI (`flutter build ipa`).
- **v0.1.x:** P1 reconnect, mDNS, alarms, notifications, USB.
- **v0.1.4 (done):** data packs (per-make, VIN-matched, install from file/source), read-only VW module scan.
- **v0.1.5 (done):** Service screen — oil/inspection reset, EPB retract/close, battery registration, throttle adaptation; gated runner; pack `service`/`guides`/`specs`; install from link.
- **v0.1.6 (done):** manufacturer maintenance schedule from packs into Care; VAG pack filled from the owner's VW CC manuals (guides, specs, MY 2014 USA schedule).
- **v0.1.7 (done):** capture importer (candump, PCAN .trc, Android btsnoop for ELM over BLE/SPP, ELM transcripts) → unverified draft procedures in packs; read-only check of a draft's reads against the car; drive-cycle guide under Readiness; CC model code AN.
- **v0.1.8 (done):** USB on Android (OTG) and desktop, Bluetooth Classic on desktop (OS serial ports), line-speed detection remembered per adapter, Wi-Fi Find + Android Wi-Fi pinning, CI builds for Windows / Linux / macOS / Android.
- **v0.1.9 (merged 2026-11-27; first APK signed with the permanent release key):** `.revline` drive file (live data + identity, codes, freeze frame, readiness, module scan), Drives library per car with import (Open… / drag-and-drop / own folder), stacked-strip viewer with cursor, zoom, link-drop shading, compare overlay with time shift, CSV export. Transfer phone → desktop by share/copy for now; LAN sync comes with the phone↔desktop link.
- **v0.1.11-garage (test build, merged into main 2026-11-29):** the Vehicle tab is a garage of stored cars, readable without an adapter: each car keeps its own Care (odometer, schedule, history) and the last data read from it (identity, codes, freeze frame, readiness, module scan, adapter, battery). Panels minimise to name / model / odometer / most urgent service / codes and open to Overview · Service · Codes · Details; 1–2 cars start open, 3+ minimised. Cars are added by VIN on connect or by hand; *Load* makes Care, offline Codes and the data packs follow a car. Pre-garage Care moves into the last connected car.
- **v0.1.12-glass (test build, merged into main 2026-11-29):** see-through header and bottom bar with an edge-fading blur; pages scroll under them; Settings switch to turn it off.
- **v0.1.13-header (test build, merged into main 2026-11-29):** tap the top bar for every connection detail (protocol, CAN ID size, bus speed, adapter link, chip, serial line speed, refresh, sensors, VIN, ECU); labelled REC pill with a running time and a slow red glow while recording.
- **v0.1.17 (2026-12-01):** from the first 0.1.16 run on the A5: the diagnostics text tells the whole story (last-session block, every event), every disconnect and link loss says why, typed terminal commands are in the Basic log, the console's *Show polling* hides poll replies too; a forgotten recording stops on its own after 5 minutes with the engine off or the car not answering (demo car: 10 minutes off screen), with a setting to turn it off; on Android, Revline's own folders are marked as deleted with the app, and a phone on one is offered the move to Documents once.
- **v0.1.20-recording (PROD-040.47, branch):** one record pill with a quick menu on every preset; per-value quality marks (fresh / stale / timeout / no data) in CSV and drive file format 2; low-quality pop-up, event rows and drive badges (green from 90 %); System data recordings with adapter traffic and link stats; read-only adapter benchmark saved per adapter; Settings → Data logging & diagnostics replacing the Debug log page.
- **Next:** first read-only real-car test (adapters, live data, codes, module scan); capture-and-verify loop for service procedures (Android HCI snoop for ELM-style apps, PCAN-USB listen-only on a splitter for OBDeleven/VCDS → import as draft → read-only replay → supervised run → mark verified); TP2.0 transport (STN/PCAN) for pre-MQB modules; decode CarApp LdsLib/Gfs*. Checkable roadmap: "Revline Roadmap" sheet (https://claude.ai/artifact/2zHJjyP5ANWKnaRxVQftAX); spec sheet: https://claude.ai/artifact/BDRbxW1G7QHXSNAfPmV2oF.
- **v0.2:** `tune_core` + desktop tuner for Speeduino/rusEFI (TunerStudio-compatible INI/MSQ/MLG).
