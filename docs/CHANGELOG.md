# Revline changelog

## 0.1.9 — 2026-11-27
**Recorded drives on the desktop: a drive file, a history per car, and a viewer to find problems and compare runs. First Android build signed with the permanent release key.**
- **Fix: installing a data pack crashed 0.1.8 on the phone** (`ClassNotFoundException: Landroid/content/Context;`). The 0.1.8 build had picked up `jni` 1.2.0, which broke `path_provider_android` 2.3.1, so every app-folder lookup failed: pack install, the CSV log and the drives folder. `jni` 1.2.0 was retracted upstream; the lock now has 1.2.1, which puts back the class-name handling (`L…;` descriptors are stripped before the lookup).
- **Pack content follows the car:** CC manual notes (Service cards, the drive cycle under Readiness) now show only on cars with VIN model code `AN`, like the maintenance schedule already did, so nothing from the CC manuals shows on another VW group car. Guides carry an optional `models` list (schema 1, older apps ignore it). **Specs are no longer listed** in the reference browser: they stay in the pack and in `DataPack.search`, but Revline is a companion to the workshop tools, not a torque-spec lookup. Model rows may carry a brand in a 4th column, shown in the reference browser.
- **VAG pack 2026.11.27.2148 (private, not in the repo):** 39 Audi model codes from Audi's own VIN decoders filed with NHTSA (US codes 2010–2026 such as `FR` = A5 / S5 (8T), `FY` Q5, `F4` A4, `GE` e-tron, plus the rest-of-world codes those decoders list, e.g. `8T`, `8K`, `4G`), so an Audi now shows its model on the Vehicle screen. The 114 CarApp model rows are tagged Volkswagen. Fault-code texts, adaptations, output tests and coding names were already VW-group-wide.
- **Permanent release signing (Android):** one key signs every APK, so updates install over the previous version and keep packs, drives, Care history and settings. `tools/make-signing-key.cmd` (PowerShell, run once on the PC) makes the key in `%USERPROFILE%\Revline-signing` (never overwrites it), writes `key.properties`, copies the folder to a backup location and checks the copy, sets the five repo secrets (`gh`, or a clipboard walk-through) and can start the build and download the APK. The *Builds* workflow decodes the key from secrets, refuses to build without it (`REVLINE_REQUIRE_RELEASE_KEY`), checks the APK's signing certificate against `REVLINE_CERT_SHA256` with apksigner, deletes the key file and names the file `Revline-<version>.apk`. Local builds use `app/android/key.properties` and fall back to the debug key with a warning. 0.1.8 and earlier were signed with a throwaway debug key, so moving to 0.1.9 needs one uninstall; every later version updates in place.
- **Drive file (`.revline`):** *Record* now writes a session file next to the CSV. It holds the live data in metric as the car reported it, link-lost / reconnected markers, the adapter, and everything read during the drive: VIN, ECU name and calibration ID, codes, freeze frame, readiness and the VW module scan, each with the time it was read. It is written line by line (JSON Lines), so a drive cut short by a crash or a flat phone still opens up to the cut. Format: `docs/session-format.md`.
- **Drives** (new section; More → Drives on phones): every drive in `Documents/Revline/drives`, grouped by car (VIN), newest first. Old 0.1.x CSV logs open too (live data only). Drives that were cut short are marked. On the desktop: *Open…* or drag `.revline` / `.csv` files onto the window to copy them in (identical files are not copied twice; the original is left alone); *Use another folder…* points the library at any folder, e.g. a NAS share.
- **Viewer:** stacked strips on one time axis with one cursor that reads every channel at that moment (value and clock time), min / avg / max for the part on screen, mouse wheel to zoom around the pointer, drag to pan, double-click or `0` to see the whole drive, ← → to step sample by sample, pinch on touch screens, an overview bar to jump around, link drops shaded red, and markers where codes and module scans were read. Long drives stay fast: zoomed out, each pixel shows the min and max of its samples, so a one-sample spike is never lost. Tabs for *Codes*, *Freeze frame*, *Readiness*, *Modules* and *Info* (VIN, adapter, protocol, sample rate, link drops). Units follow Settings (stored metric, shown metric or imperial).
- **Compare:** overlay a second drive, dashed, on the same strips (same car listed first) and shift it in time (±0.1 / 1 / 10 s) to line up the same stretch of road; each strip shows both values at the cursor.
- **Export CSV** from any drive, in the display units (desktop: save dialog; phone: share sheet). After *Stop*, the phone offers *Share drive* and *CSV*; the desktop offers *Open*.
- Fix: the CSV writer flushed without waiting, so a row written during a flush threw "StreamSink is bound to a stream" out of the polling loop (seen in the new tests; a slow phone could have stopped live data mid-drive). Both files now go through a buffered writer that writes every 25 lines or every second.
- Fix: a double tap on *Record* could start two logs.
- Settings → About showed "Revline 0.1.4"; it now shows the real version (from `lib/version.dart`, also written into every drive).
- New dependency: `desktop_drop` (Apache-2.0, credited under Settings → Licences) for drag-and-drop on Windows, macOS and Linux.
- Tests: obd_core 80 (+16: session write/read, cut-off files, module snapshot, summaries, CSV import/export, lookups), app 31 behavioural (+16 drives: library grouping, import and duplicates, folder choice, summary cache, gap and spike drawing, compare shift, viewer tabs, hover cursor, wheel zoom, channel picker, units, phone layout; recording test now checks the session file matches the CSV row for row), 4 new screenshot tests (6 images: `test/shots/drives_*.png`). Linux release build launched under Xvfb.

## 0.1.8 — 2026-11-27
**Every connection type on phone and desktop: Bluetooth, USB and Wi-Fi.**
- **USB on Android (OTG):** plug an adapter into the phone or tablet with an OTG cable. FTDI (OBDLink SX/EX, KKL 409.1), CH340/CH341/CH9102, CP210x, PL2303 and USB CDC adapters, through usb-serial-for-android (MIT, credited under Settings → Licences). Android asks for access the first time; plugging in a known adapter offers to open Revline and shows a one-tap *Connect*. Replugging is handled: the adapter is found again by vendor, product and serial number.
- **USB on desktop:** Windows COM ports, Linux /dev/ttyUSB*·ttyACM*, macOS /dev/cu.usbserial-…/cu.wchusbserial… The list shows the chip, VID:PID and serial number, puts likely OBD adapters first, and refreshes every 2 s so plugging in just works. New pure-Dart package `packages/serial_ffi` (dart:ffi on kernel32/SetupAPI and libc termios): no native build step on any OS.
- **Bluetooth Classic on desktop:** a paired adapter's serial port is listed under *Bluetooth* (Windows "Standard Serial over Bluetooth link" with the paired name, e.g. "OBDII (COM6)"; macOS cu.<name>; Linux /dev/rfcommN). Windows' unusable incoming port is hidden. Opening runs off the UI thread because Windows connects the Bluetooth link inside CreateFile.
- **Line speed detection:** USB and serial adapters try 38400, 115200, 9600, 230400, 500000, 57600 and 19200 baud with an `ATI` check, show "Finding adapter speed…" while doing it, and remember the speed per adapter, so the next connect and every reconnect go straight to it. A fixed speed can be set under *Setup & adapter options*.
- **Wi-Fi:** *Find* probes the usual adapter addresses (the phone's gateway first, then 192.168.0.10/.11, 192.168.4.1, WiCAN 192.168.80.1:3333, 10.10.100.254:8899 …) and lists those that answer like an ELM327. On Android, Revline pins its traffic to the adapter's Wi-Fi while connected, so a hotspot with no internet is no longer bypassed for mobile data. Plain-words errors when nothing answers or the phone is not on Wi-Fi.
- **Desktop builds:** GitHub Actions workflow *Builds* produces Windows (zip), Linux (tar.gz), macOS (zip, on request) and Android (APK) from the one codebase, and runs the tests first. macOS entitlements gain serial-device and user-selected-file access.
- Fix (core): pulling the cable while a command was being sent left a reply waiter that later failed with nobody listening; it is now reported as a dead link and the reconnect loop takes over.
- Tests: obd_core 64 (+14: baud probe, serial transport), serial_ffi 12 (real Linux pty: speed detection 38400 → 115200, full session with VIN, cable pull; fake sysfs and /dev listings; Windows id parsing), app +9 (Wi-Fi finder against a local fake adapter, serial connect through the repository with remembered speed, OTG bridge with the native side mocked). Windows COM code also run under Wine against a pty-backed fake adapter: listing, errors, speed detection, a full session, 20 polls in 68 ms.

## 0.1.7 — 2026-11-27
**Capture → draft → check, step 1 of the verify loop.**
- Pack procedures may now be *drafts* imported from a recorded session (`tools/capture_to_procedure.py` in the private decode repo). Service cards show their state: *Draft — not verified* or *Needs security access* (a capture that used SecurityAccess 0x27 is blocked; Revline never replays another tool's login). Drafts never run on a real car.
- **Check reads against car:** sends only a draft's read steps (0x22 / 0x19 / 0x1A / 0x21, checked by service id, whatever the step is labelled), in the default session, and compares each answer with the recording: same / different / refused / no answer. Nothing is written, so no battery or engine gates apply.
- **Readiness → manual drive cycle:** the OBD II drive-cycle procedure from the pack (verbatim, with source) under Vehicle → Readiness.
- VAG pack: US CC model code `AN` (2014 VIN decoder, CC Body QSB p.16), so the Vehicle screen shows the model for 2014 CCs.
- Fix: every preset now builds button labels as complete text styles, so switching presets no longer trips Flutter's "cannot interpolate TextStyles with different inherit values" assertion mid-animation.

## 0.1.6 — 2026-11-26
**Manufacturer maintenance schedule in Care.** Data packs can now carry a `maintenance` table (schema 1, optional key). When the active pack has a schedule for this car (VIN model code), Care offers it ("Use it" → review dialog listing every item and interval with its source). Applying merges it: matching items keep their service history, the owner's own extra items stay, intervals and names come from the manual. Item sheets show the manual note and source.
- The VAG pack now carries content from the owner's VW CC manuals (private pack, not in the repo): 10 manual guides shown as *Manual notes* on every Service card (EPB pad change with the tester, EPB basic setting, service interval display reset with and without a tester for MY 2014, battery/J367 adaptation, battery types, throttle body cleaning + adaptation, OBD II drive cycle), 18 specs (brake and wheel torques, oil/coolant/DSG/brake-fluid/R134a capacities for CBFA/CCTA), and the MY 2014 USA maintenance schedule (11 items). Every quote is verbatim with file, section and page; a checker compares each line against the PDFs' text.
- Builder (`tools/build_revline_pack.py`, private decode repo): `packs-extra/<make>/*.json` with `service`, `guides`, `specs`, `maintenance`, validated at build time.
- Pack builder still emits no `service` procedures: none are verified for a real car yet.
- Safety checks (ignition, engine off, stationary, battery ≥ 12.0 V) are scoped to processes that write to the car — service functions now; coding, adaptations and ECU flashing later. Reading is never blocked: live data, fault codes and the module scan work at any battery voltage (test: 11.4 V reads pass, the write is refused before anything is sent). Service screen wording updated to say so.

## 0.1.5 — 2026-11-26
**Service functions** (new Service screen; More → Service functions on phones): oil service reset, inspection reset, electronic parking brake *retract for pad change* and *close — normal operation*, battery registration, throttle body adaptation.
- Procedures are data: real cars run only procedures that the active data pack lists **and marks verified**; the demo car runs a built-in demo set against simulated modules (cluster 17, EPB 53, gateway 19, engine 01). Nothing is guessed.
- Safety gates enforced in the core runner, not just the UI: ignition on, engine off (RPM < 50), car stationary, battery ≥ 12.0 V (configurable per procedure), optional STN-adapter requirement. Fresh readings are taken right before every run; unknown values fail safe.
- Confirm dialog lists the warning and every step with its exact request; a tick-box is required.
- Each step states the expected answer; any other answer stops the run (negative responses named, "response pending" handled). The module is always returned to the default session and OBD addressing restored.
- Live run log per card; "Manual notes" per card when the pack carries workshop-manual guides for that function.
- Demo car: switch the simulated engine off/on from the Service screen.

**Pack format additions** (schema 1, optional keys — older apps ignore them): `service` (scripted procedures), `guides` (manual instructions + cautions + source page), `specs` (`[topic, item, value, source]`, searchable in the reference browser).

**Install from link**: Settings → Data packs → *Add source or link* accepts a direct link to a `.pack` (web server, NAS, Google Drive / Dropbox / GitHub share links are converted to direct downloads); refuses HTML sign-in pages.

## 0.1.4 — 2026-11-26
**Data packs** — per-make databases installed into the base app (VW now; Honda, Toyota … later) and picked automatically from the car's VIN.
- Pack store (Settings → Data packs): add a source (any URL serving a Revline `index.json` — your desktop, NAS or private server), download with progress, SHA-256 verify, install, update detection, remove; or install a downloaded `.pack` file. When a connected car's VIN matches a pack you don't have, Revline offers it.
- Fault codes use the pack's make-specific wording first, then its generic table, then the built-in texts.
- VIN → model name from the pack (VW model code in VIN chars 7–8).
- Reference browser: search fault codes, adaptation channels, output tests, coding names, models and formulas.
- Pack format: gzip JSON (`revline-pack`, schema 1). Packs are data only and never ship in the repo or the APK. Builder lives in the private decode repo (`tools/build_revline_pack.py`, plus `serve-packs.bat` for serving packs over Wi-Fi from the desktop).

**VW-group module scan** (Codes → Control modules, read-only): 13 common UDS addresses; per module part number, software, hardware, system name, long coding (0x0600) and fault memory (0x19) with failure type and status. Restores normal OBD addressing afterwards. Modules on the older TP2.0 protocol are listed as not answering.

Android: cleartext HTTP allowed for LAN pack sources; iOS/macOS: NSAllowsLocalNetworking.

## 0.1.3 — 2026-11-19
Hardened auto-reconnect (back-off up to 3 min, dimmed last-known gauges, one CSV per drive with `link lost` / `reconnected` markers); trip computer (distance, fuel, economy, idle) with MAF-based fuel rate; 0–60 mph / 0–100 km/h timer; calculated gauges (fuel rate, economy, boost, AFR); threshold alarms with banner, vibration and sound; mirrored HUD mode; adapter self-test with A–D grade; on-device maintenance notifications. Android compileSdk 37.

## 0.1.2 — 2026-11-19
Studio preset recoloured to efi2000 base shades (greys; blue only for selection/links; red only for real alarms).

## 0.1.1 — 2026-11-19
Studio preset rebuilt from efi2000 scanner screenshots (labelled sidebar, Record split pill, pill segmented controls, DM Sans). Fixed narrow-card overflows.

## 0.1.0 — 2026-11-19
First build: Demo / BLE / Classic BT / Wi-Fi transports, Live gauges (4 styles), all-sensors list, codes + freeze frame + readiness, VIN decode, Care service schedule, terminal, CSV logging, 5 dash skins, phone↔desktop Link, 5 style presets.
