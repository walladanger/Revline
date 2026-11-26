# OpenOBD: a code-level study for a Flutter (Android + iOS) OBD-II app

**Subject:** <https://github.com/Foadsf/OpenOBD>, cloned to `/home/claude/research/src/openobd`. The clone was only read. Gradle and the repo's scripts were never run.
**Snapshot:** HEAD `a269071` (2026-11-01). The repo has 4 commits in all, the first on 2026-10-31. Version 0.3.0 (versionCode 3).
**Size:** about 5,300 lines in total, about 4,500 of them main-source Kotlin, in 23 main source files plus 3 test files (316 lines).
**Activity:** 12 stars, 1 fork, 0 issues and 0 PRs. The GitHub issues API returned `[]`.
**Companion file:** `/home/claude/research/openobd_pids.md` lists every PID with its formula.

All paths below are relative to `app/src/main/java/io/github/foadsf/openobd/` unless they start with `app/`, `docs/` or similar. Line numbers refer to commit a269071. Short excerpts are quoted for study under fair use and are attributed: *OpenOBD © Foad S. Farimani, GPL-3.0*.

---

## 0. Executive summary

- **What it is.** A deliberately minimal (about 1.6 MB APK), offline, single-activity app.
  - Built with Kotlin, Jetpack Compose and Material 3. Its only dependencies are AndroidX core, activity-compose, the Compose BOM and kotlinx-coroutines.
  - It talks to ELM327 adapters over **Bluetooth LE (GATT)** or **Bluetooth Classic (SPP/RFCOMM)**.
  - There is **no Wi-Fi/TCP and no USB transport**, and **no INTERNET permission**. CI fails the build if INTERNET appears.
- **Five tabs:** Live, Codes, Vehicle, Care, Terminal. The Connect screen takes the place of Live while the app is disconnected.
- **Demo mode** is a full simulated ELM327 "v1.5 clone" that does ISO-TP framing. It is the same transport the unit tests run against.
- **Main engineering ideas worth copying:**
  - Exactly one command in flight, read until `>`.
  - Headers on (`ATH1 ATS1`), with the app reassembling ISO-TP frames per ECU itself.
  - BLE characteristics are discovered at runtime, from a list of known layouts with a heuristic fallback.
  - A timed-out command is interrupted with a CR so the next command is not swallowed.
  - Adapter settings changed in the terminal are restored automatically.
  - Clone detection uses `ATQQ` and a per-firmware-version command matrix.
  - "Try each protocol" uses `ATTPn`, which writes nothing to EEPROM.
- **Main weaknesses:**
  - One PID per request, with no multi-PID batching.
  - No automatic reconnection.
  - The Care screen is km-only and ignores the imperial switch. It sends no notifications.
  - The CSV log silently stops writing rows if the watched PID set changes.
  - Fixed gauge ranges.
  - Screenshots in the repo are from an older build than the code.

---

## 1. License and what it means for us

- **License:** `LICENSE` is the verbatim **GNU General Public License, Version 3, 29 June 2007** (35,149 bytes).
  - `README.md` and the app's own footer (VehicleScreen.kt:137) say "GPL-3.0".
  - `CONTRIBUTING.md:17` says: "By contributing, you agree that your work is licensed under the GPL-3.0."
  - No source file has a license header or SPDX tag, and nowhere does the project say "or any later version". In practice treat it as **GPL-3.0(-only)**.
- **Third-party material inside:** `ui/Icons.kt:9` inlines Material icon SVG paths, noted as "Material icon paths (Apache-2.0)". The colour hexes are standard Tailwind values (see §11). Colours are not copyrightable in any case.
- **If we port code** (translate the Kotlin to Dart, or copy the structure, comments and tables closely), our app becomes a derivative work. The consequences:
  - The whole Flutter app must be released under **GPL-3.0**, with complete corresponding source offered to every recipient of the binary.
  - No extra restrictions may be added.
  - **Apple App Store distribution is a known problem area for GPL code.** The App Store terms add usage restrictions, which the FSF considers incompatible with GPL; VLC was pulled from the iOS App Store in 2011 over this. A GPL-derived iOS build means that risk, or a relicensing grant from the author.
  - Copying the 208-entry `DTC_TEXT` table (Dtc.kt:59-268) verbatim would copy GPL'd expression. The author also notes the wording is "SAE J2012 wording, abbreviated", so it sits on top of SAE's own text.
- **If we only learn from it** (read it, take the ideas, then write our own code from the public specs: ELM327 datasheet, SAE J1979/J2012, Bluetooth SIG UUIDs):
  - Facts, protocols, formulas, command sequences and UUIDs are not copyrightable.
  - Algorithms such as "read until `>`", "send CR on timeout" or "km-or-months-whichever-first" can be reimplemented freely.
  - Keep a clean-room separation: write from this study and the specs, not from the Kotlin open in another window. Source our own DTC descriptions.
  - *This is not legal advice.* If we want to reuse actual code, the simplest route is to ask the author for a dual licence. The commits are by a single author.
- **Provenance note.** The project was seeded from a Gemini conversation that was reviewed against the Veepeak manual (`docs/REVIEW.md`). The commits carry `Co-Authored-By: Claude Opus 5.5`. It is a 2-day-old, AI-assisted project, verified mainly against its own simulator. REVIEW.md:53-57 lists "Still to verify with the real adapter".

---

## 2. Architecture

### 2.1 Packages and files

| Package / file | Lines | Role |
|---|---|---|
| `OpenObdApp.kt` | 16 | `Application` that owns the single `Session` and restores `Units.imperial` from prefs. |
| `MainActivity.kt` | 41 | Edge-to-edge dark system bars. `FLAG_KEEP_SCREEN_ON` while `Conn.Ready`. `disconnect()` on `isFinishing`. |
| `Session.kt` | 381 | The process-wide controller. Holds the connection state machine, polling loop, terminal log, CSV recording, `Prefs` (SharedPreferences) and `Recording`. |
| `Maintenance.kt` | 111 | The Care model: `CareItem`, `status()` algorithm, defaults, JSON (de)serialisation. |
| `elm/Transport.kt` | 30 | `Transport` interface (byte pipe) and `BaseTransport` (unlimited Channel inbox). |
| `elm/BluetoothTransports.kt` | 266 | `BleTransport` (GATT) and `ClassicTransport` (RFCOMM). |
| `elm/Elm327.kt` | 172 | Command/response link (mutex, `>` prompt), error strings, line filtering, frame parsers (CAN11/CAN29/legacy/header-less), ECU ordering. |
| `elm/DemoTransport.kt` | 258 | Simulated ELM327 v1.5 on CAN 11/500 with ECUs 7E8 and 7E9. |
| `obd/Obd.kt` | 295 | SAE J1979 services: init, probe, protocol scan, supported-PID discovery, $01/$02/$03/$04/$06/$07/$09/$0A, adapter check. |
| `obd/Pids.kt` | 229 | PID table (101 decoders), unit conversion. |
| `obd/Dtc.kt` | 268 | DTC byte decode, area classification, 208 descriptions. |
| `obd/Monitors.kt` | 157 | Readiness decode, Mode $06 record parsing, MID/TID names, UAS scaling table. |
| `obd/AdapterCheck.kt` | 105 | AT command matrix per ELM firmware version; clone verdict. |
| `ui/*.kt` | ~2,000 | Compose screens: App (shell), Live, Codes, Vehicle, Care, Terminal, Connect, Components, Theme, Icons. |
| `app/src/test/...` | 316 | 3 JUnit files (21 `@Test` methods) run against `DemoTransport` and the parsers. |

### 2.2 UI framework and navigation

- **Jetpack Compose with Material 3** (`compose.material3`). There are no XML layouts; the theme XML only sets the window background (`app/src/main/res/values/themes.xml`).
- **No navigation library.** `enum class Tab { LIVE, CODES, VEHICLE, CARE, TERMINAL }` (ui/App.kt:63-69) is held in `rememberSaveable`, and a `when (tab)` picks the screen (App.kt:110-118).
- **Adaptive shell** (App.kt:120-174), driven by `BoxWithConstraints`:
  - `maxWidth >= 600.dp` gives a `NavigationRail` on the left. This covers landscape phones, tablets and head units.
  - Otherwise a bottom `NavigationBar` is used.
  - Both use indicator `surfaceHigh` and selected icon and text in `sky`.
  - Window insets are handled per side with `WindowInsets.safeDrawing.only(...)`.
- **ConnectionBar** sits above every screen (App.kt:179-228). It is one line with:
  - a status dot;
  - the device name and the protocol (or the current step);
  - a voltage pill;
  - Disconnect, Cancel or Retry, depending on state.
- **Live tab when disconnected:** `LiveScreen` shows `ConnectScreen` unless the state is `Conn.Ready` (LiveScreen.kt:56-62). The other tabs show an `EmptyState` with a "Connect" button that jumps to Live.
- **Rotation:** the manifest declares `configChanges="orientation|screenSize|…|uiMode"` (AndroidManifest.xml:30), so the activity is never recreated on rotation. The `Session` lives in the `Application` regardless.

### 2.3 State management

- **`Session`** is a plain class owned by the Application (OpenObdApp.kt:7-15). It uses a `CoroutineScope(SupervisorJob() + Dispatchers.Default)` and exposes `StateFlow`s (Session.kt:67-88, 316-317):
  - `conn: Conn`, a sealed type: `Idle | Busy(target, step) | Ready(AdapterInfo) | Failed(target?, message)` (Session.kt:49-54);
  - `supported: List<Int>`, `readings: Map<Int, Reading>`, `voltage: String?`;
  - `protocolScan`, `terminal: List<TermLine>`, `recording`, `finishedLog`.
- **Screens** read these with `collectAsState()`.
- **Per-connection results** are a `Results` holder of Compose `mutableStateOf` fields (App.kt:72-84), remembered in `AppRoot`. It is reset in a `LaunchedEffect(readyTarget)` (App.kt:94-105). Contents: codes, readiness, freeze frame, vehicle info, status, Mode 06 tests, adapter report.
- **Global unit preference:** `object Units { var imperial by mutableStateOf(false) }` (Pids.kt:206-208). Snapshot state means every value re-renders when the switch flips.
- **Not used:** ViewModel, DI, Room, DataStore.
- **Threading:** one-off requests from screens run in `rememberCoroutineScope()`, on the Main dispatcher. Thread safety comes from the `Elm327` mutex and Channels.
- **Request wrapper** `Session.request { obd -> … }` (Session.kt:217-227). It turns `LinkLostException` into the Failed state and returns an `ElmTimeoutException` as a `Result.failure` without dropping the link.

### 2.4 Persistence

- **SharedPreferences `"openobd"`** (`Prefs`, Session.kt:333-361). Keys:
  - `kind`, `address`, `name`: the last target (BLE / CLASSIC / DEMO);
  - `protocol` (Int, 0 = auto);
  - `dashboard`, a comma-separated list of PID ints (default `0C,0D,05,04`);
  - `imperial` (Boolean);
  - `maintenance`, a JSON string (see §8).
- **CSV logs** are written to `cacheDir/openobd-yyyyMMdd-HHmmss.csv`. On stop they are handed to the Storage Access Framework (`CreateDocument("text/csv")`) and the cache file is deleted afterwards (App.kt:232-247, Session.kt:308-329).
- `android:allowBackup="true"` is set, so the prefs (including the service schedule) go into Android auto-backup.
- REVIEW.md:42 states the choice explicitly: "Room + DataStore — Not adopted: plain SharedPreferences/JSON keep the release APK at 1.6 MB".

### 2.5 Demo mode ("Demo car")

- **Entry point:** ConnectScreen offers "No adapter? Try the demo", which calls `connect(Target(LinkKind.DEMO, "demo", "Demo car"))` (ConnectScreen.kt:226-230).
- **`DemoTransport`** (elm/DemoTransport.kt) is a byte-level ELM327 emulator, so the whole stack is exercised.
  - **AT state:** keeps echo, headers, spaces, linefeeds and the protocol. `ATZ` and `ATD` reset them. Answers `ATI` and `ATWS` with "ELM327 v1.5". `AT@1` gives "OpenOBD demo adapter". `ATRV` gives 13.9 ± 0.2 V on a 7 s sine. `ATDPN` gives "A6", `ATDP` gives "AUTO, ISO 15765-4 (CAN 11/500)" (lines 66-97).
  - **Clone imitation:** behaves like a typical v1.5 clone. It returns `?` for everything from v1.4b onward (`CLONE_LACKS`, lines 101-104), for `CRA…X`, `AMT` and `CER`, and for the fake `QQ`.
  - **Output framing:** echoes, applies the CR or CRLF line ending, and appends a blank line plus `>`. Output arrives in **20-byte chunks** "as from a real adapter" (lines 38-49).
  - **ISO-TP:** single frames are padded to 8 bytes with 00. Multi-frame uses FF `1L LL` plus CFs `2n`. The header-less multi-frame form is supported too (`014`, `0:`, `1:` …) (lines 236-257).
- **Simulated signals** (lines 126-172), with t = seconds since open:
  - rpm = 820 + 1900·(0.5 + 0.5·sin(2πt/14)) + 300·sin(2πt/3);
  - speed = (rpm − 800)/28;
  - coolant = min(20 + 0.6t, 91) + sin(2πt/30);
  - load = 25 + 20·(0.5 + 0.5·sin(2πt/14)) %;
  - MAP, throttle and MAF follow the same 14 s wave;
  - O₂ B1S1 swings fast on a 1.3 s period;
  - fuel level 62 %;
  - odometer `00 1D 4C 9A` = 192 015.4 km.
- **Simulated faults and data:**
  - **DTCs:** stored P0171 and P0420; pending P0300; permanent P0420.
  - **Readiness:** `82 07 65 04`, meaning MIL on with 2 codes and the evap monitor incomplete.
  - **Freeze frame** (for P0171): load 36 %, coolant 88 °C, 3000 rpm, 63 km/h, TPS 19 %.
  - **Mode 09:** VIN `DEMO0PENOBD000001`, CALID `OPENOBD-DEMO-CAL`, CVN `1A2B3C4D`, names "ECM\0-EngineControl" and "TCM\0-TransmissionCtl".
  - **Mode 06:** MID 01 has two passing tests. MID 21 (catalyst) **fails**: 160 > max 128.
  - **Mode $04** sets `cleared = true`, which zeroes the DTCs, freeze frame and distance/time counters and changes readiness to `00 07 65 65`.
- **Second ECU:** transmission ECU 7E9 answers `0100`, `03` and `090A` (lines 228-233). This tests the multi-ECU paths.
- **Alternate demo cars:** `DemoCar.SEARCH_MISSES` answers only on protocol 6. `NO_OBD` returns "UNABLE TO CONNECT" on every protocol (lines 14-22, 55-59). These are used by tests and are not exposed in the UI.

---

## 3. Transport layer

### 3.1 Interface

```kotlin
// elm/Transport.kt:7-14 (OpenOBD, GPL-3.0)
interface Transport {
    val input: ReceiveChannel<ByteArray>   // closed with LinkLostException when the link drops
    suspend fun open()
    suspend fun write(data: ByteArray)
    fun close()
}
```

`BaseTransport` feeds an `Channel.UNLIMITED` inbox through `deliver(bytes)`. `lost(reason)` closes the inbox with a `LinkLostException` (Transport.kt:19-30).

### 3.2 Bluetooth LE (BleTransport, BluetoothTransports.kt:54-195)

- **UUID helper:** `uuid16(x)` = `0000xxxx-0000-1000-8000-00805f9b34fb`. CCCD = 0x2902.
- **Known (service, notify/rx, write/tx) layouts**, tried in order (lines 35-44):

  | Service | Notify (rx) | Write (tx) | Typical devices |
  |---|---|---|---|
  | `FFF0` | `FFF1` | `FFF2` | Many ELM327 BLE clones and Veepeak-style adapters |
  | `FFE0` | `FFE1` | `FFE1` (same char) | HM-10/CC254x-based clones |
  | `18F0` | `2AF0` | `2AF1` | Some Vgate/vLinker-style adapters |
  | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | `6E400003-…` | `6E400002-…` | Nordic UART Service |

  The "typical devices" column is general industry knowledge, not something stated in the code.
- **Fallback** (lines 133-138): the first service that is not one of the generic services 1800/1801/180A/180F and that has *any* notify/indicate characteristic and *any* write/write-without-response characteristic.
- **Shown to the user:** the chosen layout appears as "GATT service" on Vehicle › Adapter, e.g. `FFF0 · rx FFF1 · tx FFF2` (line 85). REVIEW.md admits the real Veepeak UUIDs were not confirmed.
- **Connection lifecycle:**
  1. `open()` calls `device.connectGatt(ctx, autoConnect=false, cb, TRANSPORT_LE)`.
  2. It waits up to **15 s** for `ready`, which means connected, then services discovered, then the CCCD written.
  3. It makes **two attempts**, with 600 ms between them: "Android's GATT stack often fails the first attempt with status 133; one retry fixes most" (lines 142-155).
- **Readiness steps:**
  - `onConnectionStateChange(CONNECTED, GATT_SUCCESS)` calls `discoverServices()`.
  - Any disconnect or non-success status completes `ready` exceptionally, closes the inbox and closes the gatt (lines 66-75).
  - `onServicesDiscovered` picks the characteristics and calls `setCharacteristicNotification`, then writes the CCCD with ENABLE_NOTIFICATION, or ENABLE_INDICATION for indicate-only characteristics.
  - On API 33+ it uses the new `writeDescriptor(desc, value)` signature. If no CCCD exists, it treats the link as ready immediately ("some adapters notify without a CCCD").
- **Receive:** both the old and new (API 33+) `onCharacteristicChanged` overloads call `deliver(value)`.
- **Write** (lines 157-185):
  - Data is chunked into **20-byte pieces** (default ATT MTU 23). There is **no MTU request**; REVIEW.md:30 says MTU 512 is unnecessary and avoids bugs on cheap adapters.
  - Write type is DEFAULT if the characteristic has PROPERTY_WRITE, else NO_RESPONSE.
  - Each chunk is enqueued with up to 5 retries 20 ms apart (the stack is busy), then the code waits **2 s** for `onCharacteristicWrite` through a conflated channel. Failure throws `LinkLostException`.
- **No pairing or bonding** is needed for BLE.

### 3.3 Bluetooth Classic SPP (ClassicTransport, lines 197-261)

- **Prerequisite:** the adapter must already be paired in Android settings. The Veepeak PIN is 1234, per the README.
- **`open()`** runs on Dispatchers.IO. It calls `cancelDiscovery()`, then tries three socket factories in order:
  1. `createRfcommSocketToServiceRecord(SPP 00001101-…)`;
  2. `createInsecureRfcommSocketToServiceRecord(SPP)`;
  3. the reflection call `createRfcommSocket(1)`: "Many ELM327 clones only answer on channel 1 without an SDP record".
- **Reader:** a daemon thread `obd-rfcomm-reader` with a 512-byte buffer calls `deliver(buffer.copyOf(n))`. EOF or IOException triggers `lost("Bluetooth serial link closed")`.
- **Write:** `outputStream.write` then `flush`, on IO.

### 3.4 Wi-Fi TCP and USB

**Neither is implemented.** The only `LinkKind` values are `BLE`, `CLASSIC` and `DEMO` (Session.kt:35). There is also no INTERNET permission, which Android needs even for local TCP sockets, so Wi-Fi adapters are structurally excluded. (General knowledge, not from this repo: Wi-Fi ELM327 clones usually listen on `192.168.0.10:35000`, sometimes `192.168.0.10:23` or `192.168.4.1`.)

### 3.5 Device discovery (ConnectScreen.kt)

- **Permissions** (lines 60-66, AndroidManifest.xml:6-14):
  - API 31+: `BLUETOOTH_SCAN` (`neverForLocation`) and `BLUETOOTH_CONNECT`.
  - API ≤30: `ACCESS_FINE_LOCATION`, plus legacy BLUETOOTH and BLUETOOTH_ADMIN.
  - On API ≤30 the app detects Location switched off and links to the Location settings (lines 69-74, 196-200).
- **BLE scan** (lines 118-137):
  - `startScan(null filters, SCAN_MODE_LOW_LATENCY)` for **15 s**.
  - It keeps only devices with a name (from the scanRecord or `device.name`). Results are keyed by address and keep RSSI.
  - Restarts on the refresh icon, on Bluetooth state change (a `BroadcastReceiver` on `ACTION_STATE_CHANGED`), on permission grant, or when a connection attempt ends.
- **Classic list:** `bondedDevices` (lines 139-144).
- **"Looks like OBD" heuristic** (line 76): the name, uppercased, contains one of `VEEPEAK, OBD, ELM, VLINK, V-LINK, VGATE, ICAR, KONNWEI, OBDLINK`.
  - Likely devices sort first, then by RSSI. They get a bold name, a sky Bluetooth icon and an emerald "OBD" pill.
- **Quick reconnect:** a full-width "Connect to <last name>" button reconnects the persisted `lastTarget` (lines 175-182).

### 3.6 Reading until `>`: the ELM327 link (elm/Elm327.kt:13-61)

- **One command in flight.** A `Mutex` keeps exactly one command outstanding. The comment explains: "Half-duplex … no fixed inter-command delay is needed". REVIEW.md:32 explicitly rejects "25–50 ms between queries".
- **`send(command, timeoutMs = 4000)`:**
  1. **Drain** stale bytes left by a previous timeout (`tryReceive` loop).
  2. Write `command + "\r"` as US-ASCII.
  3. Read inbox chunks byte by byte. Stop at `'>'`, drop `0x00` (NUL), append everything else to a StringBuilder. Line endings are kept because the parsers split on CR/LF.
  4. **On timeout** (no `>` yet), the adapter may still be busy, for example in SEARCHING…. The code writes a single `"\r"` (any character makes the ELM print `STOPPED` then `>`). It then waits up to 2 s for a `>` and discards what arrives, "so the next command is not swallowed as the interrupt". This was added in v0.3.0 and is tested in `ElmLinkTest`.
  5. It throws `ElmTimeoutException` only if nothing at all came back. A partial response is returned and logged to the terminal with "(no prompt after N ms)".
  6. A closed channel is rethrown as `LinkLostException`.
- **Traffic hook:** `onTraffic(sent, received)` mirrors every exchange to the Terminal when "Show polling traffic" is on.
- **Line filtering** (`responseLines`, lines 72-78). It splits on CR/LF, trims and drops blanks, then removes:
  - lines starting `SEARCHING`;
  - `BUS INIT…OK` lines;
  - **the echo**: any line equal to the command, ignoring spaces and case. Echo removal therefore still works if `ATE0` was ignored.
- **Error strings** (`ELM_ERRORS`, lines 66-69): `NO DATA, UNABLE TO CONNECT, BUS INIT, BUS BUSY, BUS ERROR, CAN ERROR, DATA ERROR, FB ERROR, BUFFER FULL, RX ERROR, STOPPED, ERR, ?, LV RESET, ACT ALERT`.
  - `firstError()` returns the first line that starts with one of them.
- **How each condition is handled:**

  | Response | Handling |
  |---|---|
  | `SEARCHING...` | Filtered out. The probe uses a 15 s timeout so the search can finish. |
  | `NO DATA` | `readPid` → null. The poller skips it and does **not** count it as a failure. `readDtcs` treats it as "no codes", not an error (Obd.kt:223). |
  | `STOPPED` | Produced by the CR interrupt. Swallowed by the interrupt wait. If seen in data it counts as an error. |
  | `CAN ERROR`, `BUS INIT: ...ERROR`, `UNABLE TO CONNECT` | Become `Probe.error` and are shown in amber mono, e.g. "Adapter says: CAN ERROR". |
  | `BUFFER FULL` | Only listed as an error. No special recovery. REVIEW.md says it comes from monitor modes (AT MA), which the app never uses. |
  | `?` | An error. In the adapter check it means "not supported". |
  | Echo | `ATE0` plus the echo-line filter. |

### 3.7 Connection lifecycle, timeouts, reconnection

**Connect** (`Session.connect`, Session.kt:104-146):
1. `disconnect()` any previous link and persist `lastTarget`.
2. `Busy("Opening Bluetooth LE link")`, then `transport.open()`.
3. `Busy("Setting up the adapter")`, then `resetAdapter()`, `AT@1` and `ATRV` (§4).
4. `Busy("Talking to the car")`, then `probe()`. If the car is online, `supported(1)` runs, filtered to live PIDs.
5. `Ready(AdapterInfo(target, version=ATI, description=AT@1, protocol=ATDP text, carOnline, carError, BLE layout))`, then `startPolling()`.
6. Any exception closes the link and sets `Failed(target, message)`.

**Two different "ready" states:**
- Ready with `carOnline=false`: the ConnectionBar shows an **amber** dot and "Adapter ready · car not answering". Live shows the `CarSilent` panel with ignition, port and OBD-compliance tips, plus "Try again" (`retryCar()`, which re-probes) and "Try each protocol" (§4.3).
- Ready with `carOnline=true`: an **emerald** dot and the protocol text.

**Timeouts**

| Item | Value | Where |
|---|---|---|
| BLE connect, discover and CCCD | 15 s × 2 attempts, 600 ms gap | BluetoothTransports.kt:144-153 |
| BLE per-chunk write ack | 2 s; enqueue retry 5 × 20 ms | :169-183 |
| Default OBD command | 4 s | Elm327.kt:20 |
| `at()` AT commands | 2 s | Obd.kt:55 |
| `ATZ` | 5 s (timeout ignored) | Obd.kt:63-68 |
| Probe `0100` | 15 s | Obd.kt:80 |
| Per-protocol `0100` in scan | 12 s | Obd.kt:103 |
| `03` / `07` / `0A` | 8 s | Obd.kt:213 |
| `04` (clear) | 10 s | Obd.kt:229 |
| `09xx` | 6 s | Obd.kt:258 |
| Terminal raw command | 10 s | Obd.kt:177 |
| Post-timeout interrupt wait | 2 s | Elm327.kt:48 |
| Voltage refresh | every 5 s | Session.kt:268-272 |
| Idle poll tick | 300 ms | Session.kt:246 |
| BLE scan | 15 s | ConnectScreen.kt:132 |

**Link loss and reconnection:**
- A transport closing (GATT disconnect or RFCOMM EOF) surfaces as `LinkLostException` on the next read, which calls `linkLost()`. That stops polling, stops recording (and offers the CSV) and sets `Failed(target, "Connection lost: …")` (Session.kt:229-235).
- The poller also gives up after **3 consecutive failed requests** (timeouts): `linkLost("the adapter stopped answering")` (Session.kt:252-258).
- There is **no automatic reconnection.** The user taps "Retry" in the ConnectionBar (it runs the full `connect(t)` again) or "Connect to <last>".
- Leaving the app with Back/finish disconnects so the adapter is free (MainActivity.kt:36-40). Going to the background does not.

---

## 4. ELM327 init sequence, protocol detection, voltage

### 4.1 Exact sequence (Obd.kt:55-89)

```
ATZ          (5 s; silence tolerated: "Some clones stay silent after a reset")
ATE0         echo off
ATL0         linefeeds off
ATS1         spaces ON   (deliberate, unlike the common ATS0)
ATH1         headers ON  (deliberate, unlike the common ATH0)
ATAT1        adaptive timing auto 1
ATSP0        if protocol pref = 0 (automatic)
  or ATTPh   if the user picked protocol h (hex): "try protocol", nothing saved to EEPROM
ATI          version string -> AdapterInfo.version ("Chip"), e.g. "ELM327 v1.5"
AT@1         device description (dropped if "?" or blank)
ATRV         battery voltage at OBD pin 16
0100         probe, 15 s timeout (lets SEARCHING... finish)
ATDPN        protocol number; last hex char -> 1..C (e.g. "A6" -> 6)
ATDP         protocol description, "AUTO, " prefix removed
0100, 0120, 0140, ...   supported-PID bitmaps (see §5.1)
```

- **Not sent:** `ATST` (fixed timeout), `ATSH` (header), `ATCRA`/`ATCF` (receive filters), `ATCAF` (left at its default of on), `ATCFC` (default on, so the adapter sends ISO-TP flow control) and `ATMA` (monitor). Requests go to the functional broadcast address (7DF on CAN), so every emissions ECU answers.
- **Why headers stay on** (REVIEW.md:31): "With headers off (ATH0) answers from several ECUs and multi-frame answers cannot be told apart. OpenOBD uses ATE0, ATL0, ATS1, ATH1, ATAT1, ATSP0 and reassembles ISO-TP frames per ECU itself."

### 4.2 Protocol display

- **The string shown is the adapter's own `ATDP` text**, minus `AUTO, `. For example `ISO 15765-4 (CAN 11/500)`, as in the ConnectionBar subtitle and the Vehicle › Adapter "Protocol" row.
- **`ATDPN`** gives the number used to choose a frame parser (`familyOf`, Elm327.kt:89-93):
  - 6, 8, 11 → **CAN11** (header is 3 hex digits);
  - 7, 9, 10, 12 → **CAN29** (4 header bytes);
  - everything else → **LEGACY** (J1850/ISO 9141/KWP: 3 header bytes plus a trailing checksum).
- **The picker list** in Settings is a separate static table, `PROTOCOLS` (Obd.kt:15-26). It is also the fallback name if the probe returned no text. Entries:
  - 0 Automatic
  - 1 SAE J1850 PWM (41.6 kbaud)
  - 2 SAE J1850 VPW (10.4 kbaud)
  - 3 ISO 9141-2 (5 baud init)
  - 4 ISO 14230-4 KWP (5 baud init)
  - 5 ISO 14230-4 KWP (fast init)
  - 6 ISO 15765-4 CAN (11 bit, 500 kbaud)
  - 7 ISO 15765-4 CAN (29 bit, 500 kbaud)
  - 8 ISO 15765-4 CAN (11 bit, 250 kbaud)
  - 9 ISO 15765-4 CAN (29 bit, 250 kbaud)
- A protocol choice "applies on the next connection" (VehicleScreen.kt:349).

### 4.3 "Try each protocol" (Obd.kt:96-119, Session.kt:168-193)

1. `restoreIfDirty()`.
2. For n = 1..9: send `ATTPn`, then `0100` with a 12 s timeout. Set the family from n. "Online" means some message has `data[0]==0x41 && data[1]==0x00`.
3. Stop at the first protocol that answers. Set `protocolChoice = n`, which the Session persists to prefs, and re-read the supported PIDs.
4. If none answers, run `baseline()` to go back to automatic.
5. Each protocol's answer (`ProtocolTry(n, name, error)`) is listed in a "Each protocol on its own" panel with a "Copy" button (LiveScreen.kt:98-115). Progress shows as "Trying protocol n of 9".
6. **Background:** this was added after an r/OBD2 report (commit `a269071`). A Vlinker MC+ got "unable to connect" on a 2003 Peugeot 307 2.0 HDi, although the same adapter worked on a 2005 Octavia TDI. The car most likely predates diesel EOBD.

### 4.4 Battery voltage

- **`ATRV`** returns e.g. `13.7V` and is reformatted to `"13.7 V"` (Obd.kt:76: keep only if it contains a digit, strip the trailing `V`, append " V").
- It is read once at connect and then **every 5 s** inside the poll loop (Session.kt:268-272), even when no PIDs are watched.
- **Display:** a sky **Pill** in the ConnectionBar (App.kt:211), and the "Battery (at OBD port)" row on the Adapter card.
- **Two separate voltages:** REVIEW.md:34 points out that ATRV is the adapter measuring pin 16, while PID 42 "Control module voltage" is the ECU's own reading. Both are shown.

### 4.5 Restoring adapter settings after the Terminal (Obd.kt:52-53, 132-138, 174-178)

- `raw()` sets `dirty = true` when a command starts with `AT` (ELM) or `ST` (STN/OBDLink).
- The app's next own `query()` calls `restoreIfDirty()`, which sends `ATD` (set defaults), `baseline()` and `probe()`.
- The adapter check (§7) also sets `dirty` and runs `ATD` plus `baseline()` at its end.

---

## 5. PID engine

### 5.1 Supported-PID discovery (Obd.kt:181-200)

```kotlin
// Obd.kt:181-200 (OpenOBD, GPL-3.0), abridged
var block = 0
while (block <= 0xE0) {
    val cmd = if (service == 2) "02${hex2(block)}00" else "${hex2(service)}${hex2(block)}"
    val maps = query(cmd).messages.filter { it.data.size >= skip + 4 && it.data[0] == 0x40 + service && it.data[1] == block }
    if (maps.isEmpty()) break
    for (m in maps) for (i in 0 until 32) if (m.data[skip + i/8] and (0x80 shr (i % 8)) != 0) found += block + i + 1
    if (block + 0x20 !in found) break      // "next block supported" bit
    block += 0x20
}
```

- **Applies to:** service 01 (PIDs), 02 (freeze frame, request `02 xx 00`, skip 3 bytes) and 06 (MIDs).
- **ECUs:** the result is the **union over every ECU that answered**.
- **Live list:** `isLivePid` removes the META set (00, 01, 02, 20, 40, 41, 60, 80, A0, C0, E0).
- **Order:** the list keeps PID order (`sortedSetOf`).
- **Minor waste:** `0100` is sent twice at connect, once by the probe and once here.

### 5.2 PID table

- 101 decoders in total; see `openobd_pids.md` for the full list with formulas.
- **Model** (Pids.kt:16-25): `class Pid(id, name, unit, min, max, decode: (IntArray) -> Reading)`. `Reading(value: Double?, text: String)` carries a numeric value for gauges and CSV, and display text for people.
  - `gaugeable = max > min`.
  - Text-only PIDs have `value = null`.
- **Helpers** (Pids.kt:27-42): `u(i)` reads a byte (0 if missing), `w(i)` = 256·u(i) + u(i+1), `sw(i)` = signed 16-bit, `pct` = A·100/255, `temp` = A − 40, `trim` = (A − 128)·100/128.
- **Unknown PIDs** fall back to `"PID xx"` showing raw hex, "so every supported PID is still visible" (Pids.kt:199-201).

### 5.3 Multi-PID requests

**Not used.** Every value is a separate `01xx` request (`readPid`, Obd.kt:203-207). SAE J1979 allows up to 6 PIDs in one Service $01 request on CAN (for example `010C0D0504`), which would roughly triple the refresh rate on the Gauges view. This is an easy improvement for our app.

### 5.4 Polling scheduler (Session.kt:237-275)

- **Who decides what is polled:** the visible screen calls `session.watch(pids)`. The Live dashboard does this in a `DisposableEffect`, passing either the 4 gauge slots or *all* supported PIDs, and `onDispose` calls `watch(emptyList())`.
  - So polling **pauses** whenever Live is not on screen. Only `ATRV` continues, every 5 s.
- **The loop**, on Dispatchers.Default:
  - If nothing is watched or the car is offline, `delay(300)`.
  - Otherwise, for each PID in order, it sends `readPid(pid)` one after another, decodes the reply and updates the `readings` map right away.
  - It aborts the sweep early if the watched list object changes (`watched !== pids`, an identity check).
  - After a full sweep it appends a CSV row if recording.
- **No fixed rate or priority.** The rate is whatever the adapter round trip allows, typically tens of ms on CAN, more over BLE. Four gauges therefore refresh several times a second. "All sensors" with 36+ PIDs refreshes each value only about once every 1–3 s; that figure is an estimate and was not measured.
- **Failures:** 3 consecutive failures drop the link. `NO DATA` is not a failure.

### 5.5 ISO-TP and frame parsing (Elm327.kt:102-163)

- **Input** is header-on output, e.g. `7E8 06 41 00 BE 3F A8 13 00`. Tokens that are not hex cause the line to be ignored.
- **Header handling by family:**
  - **CAN11:** token[0] is the 3-char ECU id. The rest are data bytes, starting with the PCI byte.
  - **CAN29:** the first 4 tokens are joined as the ECU id (`18DAF110`).
  - **LEGACY:** the ECU is token[2] (the source address). Data is tokens[3 ..< last], dropping the checksum. Each frame is its own message.
- **CAN reassembly, per ECU, keyed by header:**
  - PCI high nibble 0 (single frame): len = PCI & 0x0F, take `data[1..len]`. This strips the PCI and the padding.
  - Nibble 1 (first frame): total = ((PCI & 0x0F) << 8) | data[1], start a buffer with `data[2..]`.
  - Nibble 2 (consecutive frame): append `data[1..]` to that ECU's buffer.
  - At the end, each buffer is truncated to the declared total. Interleaved frames from different ECUs work (tested with 7E8 and 7E9 interleaved).
- **Header-less fallback** for adapters that ignore `ATH1` (`parseHeaderless`): strip a `n:` prefix of 1–2 characters, keep lines made only of 2-char hex tokens, and concatenate everything into one message attributed to `"ECU"`. The `014` length line has a 3-char token and is skipped by that rule.
- **Chosen when:** `parse()` uses framed parsing first and falls back to header-less if framed parsing produced nothing (Obd.kt:121-124).
- **Multiple ECUs:** `primaryFirst` sorts the engine ECU first: `7E8`, anything ending `F110` (29-bit), or legacy `10` (Elm327.kt:166-172).
  - `readPid` takes the **first** ECU message that matches `41 pid`.
  - DTCs are collected from all ECUs and labelled with the ECU id.
  - Mode 09 is grouped per ECU.

---

## 6. DTCs, freeze frame, readiness, Mode 09, Mode 06

### 6.1 Reading codes (Obd.kt:212-225)

- `DtcKind` (Dtc.kt:11-15) gives **STORED `03`**, **PENDING `07`**, **PERMANENT `0A`**, each with a plain-language note.
- **Parsing:** for every message whose `data[0] == service + 0x40`:
  - The body is `data.drop(2)` on CAN (service id plus the DTC **count byte**) or `data.drop(1)` on legacy (no count byte).
  - It is chunked into byte pairs. `00 00` pairs (padding) are skipped. Results are deduplicated in a `linkedSetOf`.
- **Byte to code** (Dtc.kt:4-9): letter `"PCBU"[A >> 6]`, then digit `(A >> 4) & 3`, then hex `A & 0xF`, then `hex2(B)`. For example `01 71` gives `P0171`.
- **Errors:** an error is reported only if no messages came back *and* the error is not `NO DATA`.

### 6.2 Clearing (Mode 04, Obd.kt:228-238; UI CodesScreen.kt:140-187)

- **Success** is a `44` positive response. REVIEW.md:35 corrects the Gemini spec, which expected "OK".
- **Negative responses** (`7F 04 xx`):
  - `22`: "The car refused: conditions not correct. Switch the engine off, leave the ignition on, and try again."
  - `31`: out of range.
  - anything else: the code is shown.
- **Guard dialog:** "Clear trouble codes?". It explains that clearing:
  - erases stored and pending codes and the freeze frame;
  - fixes nothing;
  - resets the readiness monitors (possible emissions-test fail);
  - cannot remove permanent codes;
  - should be done with ignition ON, engine OFF.
- **After clearing,** the app rescans and shows a snackbar: "Codes cleared. N remain."

### 6.3 Descriptions database (Dtc.kt:47-268)

- **Built-in map:** 208 entries, 201 P-codes and 7 U-codes. There are no B or C codes. It is described as "Plain-language meanings of common generic codes (SAE J2012 wording, abbreviated)", with the same GPL-3.0 licence as the rest. No external DB, no download.
- **Pattern fallback:** `P0301–P0312` gives "Cylinder n misfire detected" and `P0201–P0212` gives "Cylinder n injector circuit malfunction". REVIEW.md:39 therefore claims "about 230".
- **Otherwise:** "No description in the built-in list. Look it up online or in the workshop manual."
- **`dtcArea()`** (Dtc.kt:23-45) classifies from the code's structure alone:
  - Generic vs manufacturer-specific: second char `0`, or `P2`, or `P34`–`P39`.
  - The P subsystem comes from the 3rd character: 0 fuel/air/emission, 1–2 metering, 3 ignition/misfire, 4 auxiliary emission, 5 speed/idle, 6 computer/outputs, 7–9 transmission, A hybrid.
  - C = chassis, B = body, U = network.
- **Code card:** tap to expand. It shows the area, "Reported by ECU 7E8" and a **"Look up P0171"** button that opens `https://duckduckgo.com/?q=P0171 OBD-II code causes` in the browser. This works without the INTERNET permission because the browser does the fetch (CodesScreen.kt:219-249).

### 6.4 Freeze frame (Mode 02, Obd.kt:240-254)

1. `020200` reads the DTC that stored the frame (`42 02 00 A B`). `P0000` means none.
2. `supported(2)` uses `020000` etc. and drops META PIDs.
3. Each supported PID is read with `02 pp 00` (frame 0 only) and decoded with the same Service 01 decoders (`data.drop(3)`).
4. The result is shown as "Conditions when P0171 was recorded" with key/value rows.

### 6.5 Readiness (PID 01 and PID 41, Monitors.kt:27-44)

- **Decoding** (full bit map in `openobd_pids.md`):
  - A: bit 7 = MIL, bits 0–6 = DTC count.
  - B: bit 3 = compression ignition. Bits 0–2 = misfire/fuel/components supported, bits 4–6 = their *incomplete* flags.
  - C / D: supported and incomplete bitmaps, with spark-ignition or diesel names. "Reserved" diesel bits are skipped.
- **Reads:** PID 41 ("this drive cycle") is read only if it appears in the supported list (CodesScreen.kt:53).
- **Readiness card** (CodesScreen.kt:252-286):
  - Header: "All supported monitors complete" or "N not complete yet", plus a "Since clear / This drive" toggle text button.
  - Subtitle: "Petrol/Diesel monitors · since codes were last cleared".
  - One row per monitor, supported first:
    - ✓ check_circle in emerald: "Complete";
    - clock icon in amber: "Incomplete";
    - dash in the outline colour: "Not used".
- **Codes summary card** (CodesScreen.kt:191-214) picks its state from:
  - MIL bit → crimson "Check-engine light on · N confirmed codes";
  - else active codes → amber "Light off, codes present";
  - else emerald "No active faults".
  - It also carries Share (text report through `ACTION_SEND`) and Refresh.

### 6.6 Mode 09 (Obd.kt:257-281)

- **`info(pid)`** requests `09pp` with a 6 s timeout. It keeps messages `49 pp …`, groups them per ECU, sorts each group by `data[2]`, and joins `data.drop(3)`.
  - On legacy buses `data[2]` is the frame sequence number, so multi-frame VINs reassemble in order.
  - On CAN it is the NODI count and is simply dropped.
- **VIN (`0902`):** the first ECU's bytes, ASCII 0x20–0x7E (others become NUL). Only letters and digits are kept, then `takeLast(17)`. This copes with padding.
- **CALID (`0904`):** per ECU, in 16-byte chunks, ASCII, trimmed. Shown as "Calibration ID".
- **CVN (`0906`):** per ECU, 4-byte chunks shown as 8 hex characters. Shown as "Calibration check (CVN)".
- **ECU name (`090A`):** ASCII. NUL becomes a space and `" - "` becomes `" – "`. For example "ECM – EngineControl".
- **ECU list:** the union of ECUs from 04, 06 and 0A, sorted by address. Each becomes a "Control units · N" card.

### 6.7 Mode 06 on-board monitor tests (Obd.kt:284-291, Monitors.kt:47-157)

- **CAN only.** On legacy buses it returns null and the UI says so, suggesting the Terminal with `06`.
- **MIDs** come from `supported(6)` (`0600`, `0620` …), with block markers removed. Each MID is read with `06mm`.
- **Records:** the body after `46` is chunked into **9-byte records**: MID, TID, UASID, value(2), min(2), max(2).
  - Values are signed if UAS ≥ 0x80.
  - Pass means min ≤ value ≤ max.
  - Scaling comes from a 66-entry UAS table (scale, offset, unit). Unknown UAS values are shown raw with "(UAS xx)". Decimals depend on the scale.
- **Names:**
  - `midName`: O₂ B?S? (01–10), Catalyst B1–4 (21–24), EGR (31–34), VVT (35–38), EVAP leak sizes (39–3C), Purge flow (3D), O₂ heater (41–50), Heated catalyst (61–64), Secondary air (71–74), Fuel system (81–84), Boost (85/86), NOx adsorber/catalyst (90/91/98/99), Misfire general/cylinder (A1–AD), DPF (B0/B1).
  - `tidName`: knows the O₂ TIDs 01–0A and the misfire TIDs 0B/0C; anything ≥ 0x80 is "Manufacturer test".
- **UI:** "All N tests within limits" in emerald or "x of N outside limits" in crimson. Results are grouped by MID. Each row shows the value with "(limits min … max)" and a Pass/Fail pill.

---

## 7. Vehicle screen

The screen (VehicleScreen.kt:58-144) is a LazyColumn with max width 720 dp. From top to bottom:

1. **VIN card:**
   - "VIN" label in labelMedium with 1.2 sp tracking.
   - The VIN in headlineSmall SemiBold, tabular numerals, 1 sp tracking, with a copy-to-clipboard button.
   - **There is no VIN decoding:** no WMI table, no model-year character decode, no manufacturer lookup.
2. **Status card:** reads `STATUS_PIDS = [1C, 51, A6, 31, 4E, 30, 21, 4D, 1F]` once, filtered to supported ones. That gives OBD standard, Fuel type, Odometer, Distance since codes cleared, Time since codes cleared, Warm-ups since cleared, Distance with MIL on, Time run with MIL on and Run time since start.
3. **Control units · N** cards (from Mode 09).
4. **On-board monitor tests** card (Mode 06), loaded on demand with "Read test results" or "Read again".
5. **Adapter card:**
   - Device, Link (Bluetooth LE / Classic / Demo), Address (mono; hidden for the demo).
   - Chip (`ATI`), Description (`AT@1`), GATT service layout.
   - Protocol, Battery (at OBD port).
   - The **Adapter check**.
6. **Settings card:** Protocol picker (radio dialog) and the "Imperial units — mph, °F, miles, psi" switch.
7. **Footer:** "OpenOBD 0.3.0 · free software under GPL-3.0 · reads standard OBD-II only".

**Adapter check** (obd/AdapterCheck.kt, Obd.kt:144-171, UI VehicleScreen.kt:236-303):
- **The matrix:** 38 harmless AT commands, tagged with the ELM327 firmware version that introduced them (1.0 … 2.2), from the datasheet's version history.
  - Excluded on purpose: EEPROM writes (PP SV, SD, CV, @3, SP), baud changes, sleep, reset, monitor and transmit.
- **Scoring:** each command is classed YES (some answer other than `?`), NO (`?`) or SILENT (timeout).
- **Lie detection:** `ATQQ` is a non-existent command. A real chip must answer `?`; an `OK` means "accepts anything".
- **Verdict:**
  - `claimed` = the version parsed from `ATI`.
  - `behavesLike` = the highest version whose commands, *and every earlier version's*, all work.
  - Claimed v1.5 or v1.4a are flagged as "a version Elm Electronics never made, so this is clone firmware".
  - `missingForApp` lists failing commands among those the app needs (`ATE0 ATL0 ATH1 ATS1 ATAT1 ATDP ATDPN ATRV`).
- **UI:** a per-version row with an "n of m" pill (emerald all, amber some, crimson none) and "Missing: …", plus "Copy report" and "Check again".

---

## 8. Care screen: the service schedule

### 8.1 Data model (Maintenance.kt)

```kotlin
// Maintenance.kt:9-32 (OpenOBD, GPL-3.0)
data class CareItem(val id: Long, val name: String, val everyKm: Int?, val everyMonths: Int?,
                    val lastKm: Int? = null, val lastMillis: Long? = null)
data class Garage(val odometerKm: Int?, val items: List<CareItem>)
val DEFAULT_CARE = listOf(
    CareItem(1, "Engine oil & filter", 10_000, 12),
    CareItem(2, "Engine air filter", 20_000, null),
    CareItem(3, "Cabin filter", 20_000, null),
    CareItem(4, "Spark plugs", 60_000, null),
    CareItem(5, "Brake fluid", null, 24),
    CareItem(6, "Coolant", 50_000, null),
)
```

Either interval may be null; "whichever comes first is due first". The defaults are labelled "generic starting points; the owner's manual is the authority" (in the UI footer, CareScreen.kt:141-148, and REVIEW.md:46).

### 8.2 The status algorithm, exactly (Maintenance.kt:34-75)

```
status(item, odometerKm, now):
  parts = []; fraction = null
  if everyKm, lastKm, odometerKm all set:
      left     = lastKm + everyKm - odometerKm               // integer km
      fraction = left / everyKm                             // 1 = just done, 0 = due, <0 = overdue
      parts   += left >= 0 ? "{grouped(left)} km left" : "{grouped(-left)} km overdue"
  if everyMonths, lastMillis set:
      due      = Calendar(lastMillis).add(MONTH, everyMonths)   // calendar months, local TZ
      daysLeft = round((due - now) / 86_400_000)
      f        = daysLeft / (everyMonths * 30.44)
      fraction = fraction == null ? f : min(fraction, f)        // the more urgent one wins
      parts   += daysLeft < 0 ? "{span(-daysLeft)} overdue"
               : daysLeft == 0 ? "due today"
               : "{span(daysLeft)} left"
  if parts empty:
      text = (everyKm && lastKm set && odometer == null) ? "Enter the odometer to track"
                                                         : "Tap to record the last service"
      return (null, text)
  return (fraction, parts.join(" · "))

span(days) = days >= 60 ? "{round(days/30.44)} months"
           : days >= 14 ? "{days/7 (integer)} weeks"
           : days == 1  ? "1 day" : "{days} days"
grouped(n) = "%,d".format(n).replace(',', ' ')     // "10 000"
```

**Presentation** (CareScreen.kt:58-63, 121-140):
- **Sort order:** items are sorted by `fraction` ascending, so the most urgent is on top. Items with null fraction go last (`Double.MAX_VALUE`).
- **Colour:**
  - null → muted;
  - ≤ 0 → **crimson** (due or overdue);
  - ≤ 0.2 → **amber**;
  - otherwise **emerald**.
- **Card contents:**
  - Name in titleMedium. Interval text on the right in bodySmall, muted: `"10 000 km / 1 yr"`. Months divisible by 12 show as "n yr", others as "n mo"; with no intervals it says "no interval".
  - A `LinearProgressIndicator`, 6 dp high, clipped with `shapes.small`, track in the outline colour, no stop indicator. Progress = `fraction.coerceIn(0, 1)`. The bar therefore **drains** as the item comes due: it is full right after service and empty when due or overdue.
  - The status text in the same colour, with tabular numerals.
- **Example** (screenshot `4-care.png`): oil done today at 192 015 km gives "10 000 km left · 12 months left" with a full emerald bar. Items never serviced show an empty bar and "Tap to record the last service".

### 8.3 Odometer: manual "Update" and "Read from car" (CareScreen.kt:88-111, 151-156)

- **The odometer panel** shows "Odometer" with `"192 015 km"` in headlineMedium, or "Not set".
- **Update** (FilledTonal) opens `NumberDialog("Odometer (km)")`. The field accepts digits only, at most 7.
- **Read from car** (Outlined):
  - **Shown only** when the car is online **and PID `A6` is in the supported list** (`canReadOdo`, line 73).
  - It sends `readPid(0xA6)` and decodes (A·2²⁴ + B·2¹⁶ + C·2⁸ + D)/10 km, rounded to an Int, then saves it.
  - Snackbar: "Odometer read from the car: 192 015 km", or "The car did not report its odometer".
  - **It does not use PID `31`** (distance since codes cleared) or any other fallback.
- **Odometer by integrating speed** was considered and rejected: "Accumulates error and misses every drive without the phone" (REVIEW.md:45).
- **Background note:** `01A6` was added to J1979 fairly late, so many cars from before about 2019 do not report it. On those cars the button never appears and the user must type the value in.

### 8.4 Editing (ItemDialog, CareScreen.kt:203-277)

- **"+ Add"** opens a new item: `CareItem(-1, "", null, 12)`, so it defaults to 12 months with no km. Ids are assigned as max + 1. An empty name becomes "Service item".
- **Fields:**
  - Name;
  - "Every km" and "Every months" side by side (digits only; ≤ 7 and ≤ 3 characters);
  - "Last done": "At km" plus a Material 3 `DatePicker` button that shows the date in `DateFormat.MEDIUM` or "Pick date".
- **"Done today at 192 015 km"** (FilledTonal) sets `lastKm` to the current odometer (or the typed At-km if no odometer is set) and `lastMillis = now`, then saves.
- **Buttons:** "Delete item" (crimson text) for existing items, plus Save and Cancel.

### 8.5 Units, storage, notifications

- **Units:** **km only.** `Units.imperial` is ignored on this screen. Labels, dialogs and math are hard-coded to km (an inconsistency with the rest of the app).
- **Storage:** SharedPreferences key `maintenance`, as JSON:
  ```json
  {"odometer":192015,"items":[{"id":1,"name":"Engine oil & filter","everyKm":10000,"everyMonths":12,"lastKm":192015,"lastMillis":1761930000000}, ...]}
  ```
  Nulls are written as JSON `null`. Any parse error silently falls back to `Garage(null, DEFAULT_CARE)`, so data is lost without warning (Maintenance.kt:93-111).
- **Notifications:** **none.** There is no POST_NOTIFICATIONS permission, no WorkManager or AlarmManager, and no badge. Status is computed only while the screen is open, and `now` is captured once per composition.
- **Vehicles:** one only. There are no per-VIN garages.

---

## 9. Terminal screen (TerminalScreen.kt, Session.kt:279-304)

- **Requirement:** `Conn.Ready`. Otherwise an EmptyState is shown.
- **Top row:** a "Show polling traffic" switch sets `session.logTraffic`. When on, *every* exchange, including polling and app requests, is mirrored into the log through `Elm327.onTraffic`. A trash icon clears the log.
- **Log:**
  - A Panel holding a LazyColumn in Mono 13/18 sp.
  - Sent lines show as `"> CMD"` in sky with 8 dp of space above. Responses are in the text colour, split on CR/LF, trimmed, blanks dropped.
  - The log is capped at **400 lines** (`takeLast(400)`) and auto-scrolls to the end.
  - Empty-state hint: "Settings you change with AT commands are restored automatically before the app's next own request."
- **Quick chips:** a horizontally scrolling row of AssistChips in Mono: `ATI ATRV ATDP AT@1 ATCS 0100 0101 03 07 0A 0902 0600`.
- **Input:**
  - An OutlinedTextField in Mono. Input is forced to uppercase, autocorrect is off, capitalisation is Characters.
  - Placeholder "e.g. ATSH7E0 or 22F190". The IME action and a sky Send icon both send.
  - The screen uses `imePadding()`, so the keyboard does not cover the input.
- **Execution:**
  - `Obd.raw(cmd)` sends the trimmed text with a **10 s** timeout and returns the raw text with **no parsing**. Headers stay on, so the ECU addresses are visible, as in the screenshot `7E8 10 14 49 02 01 …`.
  - An error shows its exception message instead.
  - `AT…` and `ST…` mark the adapter dirty (§4.5). Raw commands themselves do not trigger the restore, so `ATSH7E0` then `22F190` works as a sequence. Only the next *app* request restores the defaults.
  - Live polling is paused while Terminal is visible because Live is disposed. Only `ATRV` interleaves, every 5 s.

---

## 10. CSV logging ("Record a CSV log of what's on screen")

- **Button** (LiveScreen.kt:238-269), at the bottom of Live:
  - Idle: a FilledTonal button with a crimson record dot.
  - Recording: a crimson filled button reading "Stop recording · m:ss" with a seconds counter.
- **Start** (Session.kt:308-313): only if something is watched. The column set is frozen to the **currently watched PIDs**: the 4 gauges, or all sensors.
- **File format** (`Recording`, Session.kt:364-381):
  ```
  "time_s","Engine speed (rpm)","Vehicle speed (km/h)","Coolant temperature (°C)","Engine load (%)"
  0.47,2183.000,50.000,24.000,39.608
  ```
  - The header cells are quoted: `"time_s"`, then `"<name> (<unit>)"`, or just the name when the unit is empty.
  - Encoding is UTF-8, so names like `O₂` and `°C` appear as is.
  - **One row per complete poll sweep:**
    - `time_s` = seconds since the recording started, `%.2f`;
    - each value is `Reading.value` in **metric**, `%.3f` in `Locale.US`;
    - text-only PIDs and missing readings are left empty.
  - The data rows are not quoted, and LF is the line ending.
- **Stop:** when stopped by the user, by disconnect or by link loss, a log with at least one row is offered through the system "Save as" (SAF `CreateDocument("text/csv")`) with its default name `openobd-yyyyMMdd-HHmmss.csv`. The snackbar says "Log saved" or reports the error. The cache copy is deleted either way.
- **Gotcha:** `append()` silently ignores a sweep whose PID list is not *equal* to the frozen one (`if (polled != pids …) return`). Rows stop being written, with no indication, if the user:
  - switches Gauges ↔ All sensors;
  - reassigns a gauge;
  - leaves the Live tab (polling pauses).

---

## 11. UI and visual design

### 11.1 Colour palette (ui/Theme.kt:14-56, res/values/colors.xml, launcher icon)

The app is dark only: "Dark by design: readable at night in a car and kind to OLED screens."

| Token | Hex | Tailwind equivalent | Used for |
|---|---|---|---|
| `background` | `#0E1116` | (custom, ≈ gray-950) | Window, screen background, theme `windowBackground`, status/nav bar (themes.xml), icon background |
| `surface` | `#161A21` | (custom) | Panels/cards, NavigationBar/Rail, dialogs, chips, `navigationBarStyle` dark (MainActivity.kt:21) |
| `surfaceHigh` | `#1E232C` | (custom) | Nav indicator pill, active segmented button, EmptyState icon circle |
| `outline` | `#2A303B` | (custom) | Gauge track, dividers, progress track, "Not used" monitor icon, `inverseSurface` |
| `text` | `#E8ECF2` | (≈ slate-200) | Primary text |
| `muted` | `#8B95A5` | (≈ slate-400) | Secondary text, labels, idle dot, permanent DTCs |
| `sky` | `#38BDF8` | **sky-400** | Primary: gauge fill, selected nav, voltage pill, step pills, sent terminal lines, "All sensors" values, links/buttons, switch track |
| `emerald` | `#34D399` | **emerald-400** | Car online dot, "OBD" device pill, monitors complete, tests pass, Care OK (>20 %), honest adapter verdict |
| `amber` | `#FBBF24` | **amber-400** | Car silent dot, rpm ≥ 6000 gauge, pending DTCs, "codes present", Care ≤ 20 %, incomplete monitor, adapter error text |
| `crimson` | `#F87171` | **red-400** | Failed connection, coolant ≥ 110 °C gauge, stored DTCs, MIL on, recording, Clear-codes button, Care overdue, test fail |

**Material scheme extras:**
- `onPrimary #04131C`, `primaryContainer #0C3346`, `onPrimaryContainer #BEE9FC`;
- `onSecondary #03140D`, `secondaryContainer #1E2A35`;
- `onError #2A0707`, `errorContainer #3B1414`, `onErrorContainer #FFDADA`;
- `inverseSurface #2A303B`, `inversePrimary = sky`;
- M3 `surface` is set to `background`, `surfaceContainerLow` and `surfaceContainer` to `surface`, and `surfaceContainerHigh` and `surfaceContainerHighest` to `surfaceHigh`.

**Launcher icon** (res/drawable/ic_launcher_foreground.xml): a 240° gauge arc, path `M33,71 A26,26 0 1,1 75,71`, stroke 7 in `#38BDF8` with round caps. A needle `M54,54 L68,40`, stroke 6, and a hub of r = 6, both in `#F1F5F9` (slate-100). It sits on `#0E1116`, and the same drawable is used for the monochrome icon.

**Pill tint:** the background is the colour at **16 % alpha** (Components.kt:91). For example the voltage pill is sky text on sky@0.16.

### 11.2 Typography (Theme.kt:58-73, Components.kt)

- **Font and type scale:** Material 3 defaults (Roboto). SemiBold is applied to `headlineMedium` (28 sp), `titleLarge` (22 sp), `titleMedium` (16 sp) and `labelLarge` (14 sp).
- **`Numbers`:** `fontFeatureSettings = "tnum"`, tabular figures, "keep changing numbers from jittering sideways". It is merged into every numeric display: gauges, pills, key/values, odometer, VIN and DTC codes.
- **`Mono`:** monospace, 13 sp, line height 18 sp. Used for the terminal, addresses, CALID/CVN and adapter error text.
- **Section headers:** `labelMedium` (12 sp), uppercased, letter-spacing 1.2 sp, muted. Padding start 4, top 8, bottom 4 dp.
- **Text styles by element:**
  - Gauge value: `headlineMedium` + tnum + SemiBold. Unit: `labelMedium` muted. Name: `labelLarge` muted, centred, ellipsized.
  - DTC code: `titleLarge` + tnum + **Bold**, tinted by kind. VIN: `headlineSmall` (24 sp) + tnum + SemiBold + 1 sp tracking.

### 11.3 Shapes, spacing, components

- **Cards (`Panel`):** `RoundedCornerShape(20.dp)` in `surface`, with no elevation or border. Default padding is 16 dp; gauges use 12, device rows 14 and lists 0. A Panel is clickable when given `onClick`; the ripple is clipped to the shape (Components.kt:48-67).
- **Pill:** `CircleShape` (stadium), padding 10 dp horizontal and 3 dp vertical, `labelMedium` + tnum.
- **Dot:** a circle, 8 dp by default and 12 dp in the Codes summary.
- **KeyValue row:** key muted (weight 1) and value end-aligned (weight 1.3), vertical padding 6 dp, optionally Mono.
- **EmptyState:** a 72 dp `surfaceHigh` circle holding a 32 dp sky icon, `titleLarge` title, muted body at max 360 dp wide, and an optional Button.
- **Layout:** screen content padding 16 dp, item spacing 12 dp. Content is capped at **720 dp** wide (Codes, Vehicle, Care) or **640 dp** (Connect) and centred.
- **ConnectionBar padding:** start 20, end 8, vertical 8 dp.
- **Buttons:** stock M3 (pill-shaped) in these variants: `Button` (primary sky), `FilledTonalButton` (secondaryContainer `#1E2A35`), `OutlinedButton`, `TextButton`. Primary actions use 14–16 dp vertical content padding.
- **Dialogs:** M3 `AlertDialog` with `containerColor = surface`.
- **Icons:** 19 inlined Material icon paths, so the multi-MB icons-extended library is avoided (Icons.kt).

### 11.4 Gauge drawing (Components.kt:149-195)

```kotlin
// Components.kt:166-175 (OpenOBD, GPL-3.0)
val stroke = size.minDimension * 0.075f
val d = size.minDimension - stroke
val topLeft = Offset((size.width - d) / 2, (size.height - d) / 2 + d * 0.08f)
drawArc(Palette.outline, 150f, 240f, false, topLeft, Size(d, d), style = Stroke(stroke, cap = StrokeCap.Round))
if (fraction > 0f) drawArc(accent, 150f, 240f * fraction, false, topLeft, Size(d, d), style = Stroke(stroke, cap = StrokeCap.Round))
```

- **Geometry:**
  - A **240° sweep starting at 150°.** Compose angles have 0° at 3 o'clock and run clockwise, so the arc goes from about 8 o'clock over the top to about 4 o'clock, leaving a 120° gap at the bottom.
  - Stroke width = **7.5 % of the smaller canvas side**, with **round caps**.
  - The arc square is shifted **down by 8 % of its diameter**.
  - The canvas is inset 8 dp inside a Box with `aspectRatio(1.25f)` (width:height = 5:4). The Panel padding is 12 dp.
- **Fill:**
  - fraction = (value − min)/(max − min), clamped to 0..1, animated with `tween(450 ms)`. The number itself is never animated: "The arc animates; the number is exact".
  - Fill colour is sky, crimson for coolant ≥ 110, amber for rpm ≥ 6000. The track uses `outline`.
  - There are no ticks, needle, labels or min/max markers.
- **Centre text:** value and unit, padded 10 dp from the top. The PID name sits under the box. "—" is shown when there is no value.
- **Number formatting:** whole numbers for {rpm, km/h, mph, °C, °F, kPa, km, mi, s, min} or |v| ≥ 100, otherwise 1 decimal. Imperial conversion applies.

### 11.5 Live screen layout and interactions (LiveScreen.kt:117-235)

- **Toggle:** an M3 `SingleChoiceSegmentedButtonRow` with **"Gauges"** and **"All sensors (N)"**. N = the number of supported live PIDs. Active segment: `surfaceHigh` container with sky content. Inactive: `background`.
- **Gauge slots:** always **4** (`take(4)`).
  - The user's saved choices are kept if the car supports them and are gaugeable. Gaps are filled with other gaugeable supported PIDs in PID order (lines 128-132).
  - Grid: **4 columns if the content width is ≥ 560 dp**, else 2. Rows are made with `chunked(columns)` and `weight(1f)`, and empty cells are padded with Spacers. Landscape is one row of four; portrait is 2 × 2.
- **"Tap a gauge to choose what it shows."** Tapping opens an AlertDialog titled "Show on this gauge". It lists every gaugeable supported PID as "Name · unit"; the ones already on screen are tinted sky.
  - Picking a PID that is already on another slot **swaps** the two instead of duplicating.
  - The choice is saved to `prefs.dashboard`.
- **All sensors:**
  - One Panel with rows of at least 52 dp: name (bodyMedium) on the left, value in sky with tnum, end-aligned, using `Units.show`. Dividers in `outline`, inset 16 dp.
  - It polls **every** supported PID.
- **Landscape vs portrait:** the only differences are the 600 dp rail/bottom-bar switch and the 560 dp 2/4-column gauge switch. There are no separate landscape layouts. `docs/screenshots/landscape.png` shows the rail plus four gauges in a row.

### 11.6 Voltage pill and connection bar

- **Pill:** shown only when the state is `Conn.Ready` and the voltage is known. Format `"13.7 V"` (some screenshots show `13.8V`, which is an older build). Sky pill, refreshed every 5 s.
- **Dot colours:** idle muted, busy spinner (14 dp, 2 dp stroke), ready-and-online emerald, ready-but-silent amber, failed crimson.

---

## 12. Clever things and bugs worth knowing

### 12.1 Clever and worth adopting

1. **Headers on and the app does ISO-TP itself.** Multi-ECU and multi-frame answers are unambiguous, and the ECU id is kept for every DTC.
2. **The interrupt-on-timeout fix.** After a timeout, send one CR and wait for `>`, so a still-searching adapter does not swallow the next command.
3. **Echo filtering by content**, not only through `ATE0`. Clones that ignore ATE0 still parse.
4. **Discovering the BLE layout at runtime.** Four known layouts plus a generic fallback, with the chosen layout shown in the UI for bug reports.
5. **20-byte writes with no MTU negotiation, and one GATT retry** for status 133.
6. **Three-way RFCOMM fallback**, including the reflection call for channel 1.
7. **The adapter-check matrix plus the `ATQQ` honesty test.** This could become a "Is my adapter a fake?" feature.
8. **`ATTP` instead of `ATSP` for manual protocols**, so nothing is saved to the adapter's EEPROM. The per-protocol scan results can be copied for support.
9. **The `dirty` flag** restores adapter state after terminal tinkering.
10. **The DemoTransport is a protocol-accurate simulator** (echo, header and space settings, ISO-TP, the header-less multi-frame form, 20-byte delivery, clone `?` behaviour, Mode 04 side effects). It doubles as the test harness. **We should build the same thing in Dart.**
11. **Unknown PIDs are shown raw** instead of hidden.
12. **Polish:** keep-screen-on while connected, tabular numerals everywhere, an animated arc with an exact number, the "whichever comes first" Care fraction with min(), "Done today at <odo>", and the guarded Clear dialog with honest caveats.
13. **Supply-chain discipline:** pinned versions, CI wrapper validation and a CI check that the APK has no INTERNET permission.

### 12.2 Bugs, limitations and risks

1. **No multi-PID batching.** It loses about 3× potential refresh rate on CAN. "All sensors" polls 36+ PIDs one at a time.
2. **Silent CSV gaps.** The log stops writing rows when the watched set changes or Live is left, while the timer keeps counting. Values are always metric, even with imperial on.
3. **No automatic reconnect.** There is also no back-off, and no foreground service, so a long drive with the screen off is not supported.
4. **Care ignores the imperial setting.** There are no reminders or notifications, and a JSON parse failure silently resets to the defaults. `grouped()` uses `"%,d".format` with the *default locale* and then replaces only `,`. In de-DE that gives `10.000`, and in fr-FR a narrow no-break space, so the output is not the intended "10 000".
5. **Odometer only from `01A6`.** There is no fallback, and many pre-2019 cars do not support it.
6. **ISO-TP edge cases:**
   - Consecutive-frame sequence numbers are not checked.
   - A second first-frame from the same ECU within one response overwrites the first.
   - There is no handling for `BUFFER FULL` or for long multi-frame responses on slow adapters.
7. **Legacy (J1850/ISO/KWP)** parsing is unit-tested only, never on a car (REVIEW.md:57). Mode 06 is CAN-only.
8. **Fixed gauge ranges.** For example PID 23 and 59 at 0..655 350 kPa make the arc useless. Speed is capped at 220 km/h, rpm at 8000. Ranges are not adapted for imperial or diesel engines. Only two colour thresholds exist (coolant, rpm), and they are hard-coded.
9. **Freeze frame #0 only.** `dtcArea()` does not mark B3/C3/U3 codes as generic, a minor slip. The DTC database has no B or C codes and only 7 U codes.
10. **VIN is not decoded** (no WMI or model year). There are no multi-vehicle profiles.
11. **`0100` is sent twice** at connect. `0101` and the freeze-frame scan run sequentially at Codes-tab open, which is slow on legacy buses.
12. **Screenshots are stale relative to the code.** The selected nav label is emerald in the screenshots but `sky` in the code; "Check-engine light is on" vs "…light on"; the odometer status shows "192015.4 km" while the decoder prints 0 dp; "13.7V" lacks the space. Do not take pixel colours from the PNGs; use Theme.kt.
13. **Process-level state:** `Results` lives only in Compose memory (lost on process death). The global `Units` singleton is mutable from the UI.
14. **No Wi-Fi, USB or iOS paths at all,** and no INTERNET permission by policy.
15. **Name collision:** another app called "OpenOBD: OBD2 Car Scanner" exists on the iOS App Store from a different developer (Osman Cengeri). It has CarPlay, Wi-Fi/BLE and trip logging, is unrelated to this repo, and shows the name is crowded. Other unrelated GitHub repos and a SourceForge project also use "OpenOBD".

---

## 13. Reddit post: r/OBD2 "OpenOBD: a small free GPL Android app for ELM327 …"

**Retrieval failed.** Nothing from the thread could be read:
- `WebFetch` on www.reddit.com, on old.reddit.com and on the `.json` variant: **blocked** ("Access to this website has been blocked").
- `curl` on www.reddit.com and api.reddit.com: **HTTP 403** "You've been blocked by network security".
- `curl` on old.reddit.com, with and without `.json`: **302 redirect to login** (`/login/?reason=lor2`).
- Web searches returned no copy or snippet of the post or its comments.

**So the author's post text and the community comments could not be read or summarised.**

**Indirect evidence of community feedback in the repo itself:**
- **Commit `a269071` message (2026-11-01):** "A Vlinker MC+ user on r/OBD2 reported 'unable to connect' on a 2003 Peugeot 307 2.0 HDi while the same adapter worked on a 2005 Octavia TDI. That car most likely predates diesel EOBD…"
  - This report directly produced v0.3.0: "Try each protocol", the timeout-interrupt fix, and clearer pre-2004 diesel advice (`LiveScreen.kt:78-85`).
  - It is the only reddit comment whose content can be confirmed. It is a bug report (pre-EOBD diesel) and an adapter-compatibility note (vLinker MC+: OK on a 2005 Skoda Octavia TDI).
- **GitHub:** 0 issues and 0 PRs (API returned `[]`), 12 stars, 1 fork.
- **The author's own known gaps** (`docs/REVIEW.md:53-57`, "Still to verify with the real adapter"):
  - the Veepeak BLE GATT layout;
  - Classic Bluetooth after PIN-1234 pairing;
  - any pre-CAN car.
- **Adapter compatibility per the Veepeak manual,** as summarised in `docs/REVIEW.md:20-23`:
  - Not supported: J1939/heavy-duty, MS-CAN (Ford/Mazda), SW-CAN (GM), OBD-I, motorcycles, possibly WWH-OBD (2024+ Ford Maverick).
  - Out of scope for generic apps: ABS, SRS, BCM, TPMS, transmission temperature, DPF data, service resets and bi-directional tests.
  - iOS is BLE-only, with no system pairing.

**To finish this section:** open the thread in a logged-in browser and paste the text, or export it. The summary of praise, bugs, requests and adapter notes can then be completed.

---

## 14. Implications for our Flutter (Android + iOS) build

These are recommendations from this study, not things OpenOBD does.

- **Transport abstraction:** the same 4-method interface (`open`, `write`, `input` stream, `close`).
  - **BLE (both platforms):** e.g. `flutter_blue_plus`. Reuse the known-layout table (FFF0/FFF1/FFF2, FFE0/FFE1, 18F0/2AF0/2AF1, Nordic UART) plus the generic fallback. Keep 20-byte writes, the retry on Android status 133 and CCCD handling.
  - **Classic SPP:** **Android only**, through a plugin or a small platform channel. iOS apps cannot open SPP without MFi, so on iOS offer BLE and Wi-Fi only.
  - **Wi-Fi TCP:** `dart:io Socket`. Default `192.168.0.10:35000` (common clone default), user-editable. iOS needs the local-network permission string, and Android needs INTERNET.
- **ELM link:** a Dart `Mutex`-style single in-flight queue. Read until `>`, strip NUL, keep CR. Interrupt with CR on timeout and drain to `>`. Filter the echo by content. Use the same timeout table.
- **Init:** keep `ATZ, ATE0, ATL0, ATS1, ATH1, ATAT1, ATSP0|ATTPx`, then `ATI, AT@1, ATRV, 0100 (15 s), ATDPN, ATDP`.
  - Consider adding `ATCAF1` explicitly.
  - Consider `ATSH7E0` + `ATCRA7E8` (physical addressing) for a "fast mode" when only the engine ECU matters.
- **PID engine improvements:**
  - Batch up to 6 PIDs per request on CAN.
  - Add per-PID priority and rate (rpm and speed fast, temperatures slow).
  - Use adaptive or user-set gauge ranges and redline thresholds.
- **Care:**
  - Copy the algorithm (min of km fraction and time fraction, 30.44-day month, colour thresholds 0 and 0.2), but make it unit-aware.
  - Add local notifications (`flutter_local_notifications`) and per-vehicle (VIN-keyed) garages.
  - Add an odometer fallback: manual entry, or estimation from `0131` deltas since the last manual entry, clearly labelled as an estimate.
- **CSV:** write a row for every sweep with blanks for unpolled PIDs instead of dropping rows. Record units in the header and an absolute timestamp column.
- **Demo transport:** port the *idea* (a byte-level ELM simulator with ISO-TP and clone quirks) and write it from scratch. Use it for widget, integration and unit tests.
- **Design tokens to carry over** (facts, freely reusable):

  | Token | Value |
  |---|---|
  | `background` | `#0E1116` |
  | `surface` | `#161A21` |
  | `surfaceHigh` | `#1E232C` |
  | `outline` | `#2A303B` |
  | `text` | `#E8ECF2` |
  | `muted` | `#8B95A5` |
  | `sky` | `#38BDF8` |
  | `emerald` | `#34D399` |
  | `amber` | `#FBBF24` |
  | `crimson` | `#F87171` |

  - Card radius 20, pill = stadium, tint alpha 0.16.
  - Gauge: 240° sweep from 150°, stroke 7.5 % of the minimum dimension, round caps, 8 % downward offset, 450 ms tween, aspect ratio 1.25.
  - Breakpoints: 600 dp rail, 560 dp four-column grid. Content max width 720 / 640.
  - Spacing: 16 dp padding, 12 dp gaps.
  - Tabular figures (`FontFeature.tabularFigures()` in Flutter).

## Appendix A: file and line index

- Transport: `elm/Transport.kt:7-30`; `elm/BluetoothTransports.kt:25-45` (UUIDs), `:54-195` (BLE), `:197-261` (Classic).
- ELM link and parsing: `elm/Elm327.kt:13-61` (send), `:66-81` (errors, lines), `:89-93` (family), `:102-146` (frames), `:152-163` (header-less), `:166-172` (ECU order).
- Services: `obd/Obd.kt:15-26` (protocols), `:57-89` (init and probe), `:96-119` (scan), `:132-138` (restore), `:144-171` (adapter check), `:181-207` (supported, readPid), `:212-254` (DTCs, clear, freeze frame), `:257-291` (Mode 09 / 06).
- Tables: `obd/Pids.kt:86-189`; `obd/Dtc.kt:59-268`; `obd/Monitors.kt:17-44, 81-157`; `obd/AdapterCheck.kt:15-60`.
- Session, polling, CSV, prefs: `Session.kt:104-146, 237-275, 308-381, 333-361`.
- Care: `Maintenance.kt:9-111`; `ui/CareScreen.kt:58-277`.
- UI shell and theme: `ui/App.kt:63-247`; `ui/Theme.kt:14-73`; `ui/Components.kt:48-195`.
- Screens: `ui/LiveScreen.kt`, `ui/CodesScreen.kt`, `ui/VehicleScreen.kt`, `ui/ConnectScreen.kt`, `ui/TerminalScreen.kt`.
- Tests: `app/src/test/java/io/github/foadsf/openobd/{DemoCarTest,ElmLinkTest,ProtocolTest}.kt`.
- Docs: `docs/REVIEW.md` (spec-vs-reality review), `README.md`, `CONTRIBUTING.md`, `fastlane/metadata/android/en-US/*`.
