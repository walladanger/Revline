# Debug log + Revline data folder — design

Date: 2026-11-27 · Owner: Warwick · Status: **draft, waiting for Warwick's approval**
Base: branch `feature/debug-log`, cut from `feature/session-viewer` (`67c7d5e`, 0.1.9, not merged) because this work changes the Drives library, which exists only on that branch. Target version: **0.1.10**.

## 1. Why

Revline has no debug log. Nothing in the app or the packages writes a log line (no logging package, not even `debugPrint`). The only traces are the Terminal, the status text while connecting, and the link-lost / reconnected markers in drive files. The first real-car and real-adapter sessions are coming next, and when a connect stalls, a BLE clone drops, or the app dies, there is nothing to look at afterwards.

The log is mainly for Warwick's own debugging, with an option to redact personal details before a log leaves the device.

The second problem: files are scattered and, on Android, invisible. Drives go to `<app documents>/Revline/drives`, recording CSVs to `<app documents>/Revline/logs`, and packs to the hidden app-support folder. On Android, "app documents" is private app storage that you can't see in a file manager or over USB. Warwick wants one Revline folder that is created on first launch, which the user can move, and from which everything can be exported.

## 2. Goals

1. A debug log that starts on the first line of `main()` and records startup, every connection step, live polling, recording, packs, Link, service runs and every error, including crashes.
2. Three levels: **Basic**, **Detailed** and **Verbose**. Verbose includes every adapter command and reply.
3. A **Settings → Debug log** page with the level, an in-app viewer, the list of log files, export, redaction options, a size limit and *Clear*.
4. An option to redact personal details (VIN, adapter IDs, network details, folder paths) from exported logs.
5. One **Revline data folder** with a default that is created on first launch. A first-launch screen asks where to keep files (default pre-selected), and the folder can be changed later in **Settings → Storage**.
6. **Export everything**: one zip with every drive, CSV, debug log and pack, plus a backup of settings and Care.

## 3. Non-goals (this version)

| Out | Why |
| --- | --- |
| Any-folder choice on Android via the system folder picker (Storage Access Framework) | Warwick chose option 3 (§5): only folders reachable with normal file paths |
| Folder choice on iPhone | iOS gives an app its own Documents folder; it shows in the Files app, which is enough |
| Restoring a backup / importing settings | Export only for now; restore is a later follow-up |
| Cloud upload, crash-reporting services, telemetry | Local-first; nothing leaves the device unless the user exports it |
| Catching native (Kotlin/Swift) crashes that kill the process | Out of reach from Dart; the next launch logs "previous run ended unexpectedly" instead |
| Opening debug logs in the desktop drive viewer | Plain text opens in any editor; may come later |

## 4. Anti-goals (failure even if it "works")

- **Logging slows or breaks live data.** Verbose on a fast CAN car must not lower the poll rate (Hz) noticeably or ever throw into the poll loop.
- **A recording is lost because logging or the folder failed.** Disk-full, a pulled SD card or a write error in the log never stops recording or connecting.
- **A redacted export leaks the VIN**, for example as hex bytes in a raw `0902` reply.
- **The log contains secrets in plain sight on export.** The Link pairing token is always removed, whatever the ticks say.
- **The user can't find their files.** The Storage page always shows the real path and what is in it.

## 5. Approaches considered (storage on Android)

1. **One storage layer writing straight into any folder the user picks** (Storage Access Framework through a Kotlin bridge, falling back to the default folder if the chosen one disappears). Files really live where chosen and there's one copy, but every reader and writer has to change and it is the most work.
2. **Always work in Documents/Revline and copy to the chosen folder afterwards.** Recording code is untouched, but there are two copies, the chosen folder lags behind and deleting is confusing.
3. **Offer only folders reachable with normal file paths** (Documents, Download, Revline's own app folder on internal storage or SD card). Least work, but not "any folder".

**Picked: 3** (Warwick, 2026-11-27), on condition that everything can be exported, which goal 6 covers. Every platform keeps using plain `dart:io` paths, so no storage bridge is needed.

## 6. Design

### 6.1 Data folder

**Layout** (created on first launch, missing subfolders recreated on demand):

```
Revline/
  drives/    .revline drive files                       (was <app docs>/Revline/drives)
  csv/       the CSV written alongside each recording   (was <app docs>/Revline/logs)
  debug/     debug logs                                  (new)
  exports/   CSV exports and zips made by Export         (new)
  packs/     downloaded data packs                       (was <app support>/packs)
```

CSVs get their own `csv/` folder, not `drives/`, because the Drives library lists every `.csv` in its folder as an old 0.1.x drive. A CSV next to its `.revline` would show every drive twice.

**Default location and choices per platform:**

| Platform | Default | Other choices | Notes |
| --- | --- | --- | --- |
| Android | `/storage/emulated/0/Documents/Revline` | `Download/Revline`; Revline's own folder on internal storage (`Android/data/<pkg>/files/Revline`); Revline's own folder on the SD card, when one is present | API ≤ 28: ask for `WRITE_EXTERNAL_STORAGE` (manifest `maxSdkVersion="28"`) on first launch. API 29: `android:requestLegacyExternalStorage="true"`. API 30+: no permission (an app may create and read its own files in Documents/Download). If the default can't be written, fall back to Revline's own internal folder and say so |
| iOS | app `Documents/Revline` | none | Add `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` to Info.plist so it shows in Files → On My iPhone → Revline. The first-launch screen only tells you where files go |
| Windows / macOS / Linux | `~/Documents/Revline` (`getApplicationDocumentsDirectory()`) | any folder (directory picker), e.g. a NAS share | macOS: the existing user-selected-file entitlement; same restart caveat as the 0.1.9 Drives folder (no security-scoped bookmark yet) |

Each choice in the list shows its full path and free space. Choices that can't be written are shown greyed out with the reason.

**First launch:** before the shell, if the prefs key `dataRootChosen` is unset, show "Where should Revline keep its files?" with the platform's choices, the default selected, and *Continue*. Existing installs updating to 0.1.10 see it once too, followed by the move described next.

**Move from older versions** (runs once, after the first-launch choice):
- `<app docs>/Revline/drives/*` → `drives/`, `<app docs>/Revline/logs/*.csv` → `csv/`, `<app support>/packs/*` → `packs/`.
- Rename when on the same volume; otherwise copy, check the size, then delete the original. A file whose move fails stays where it was and is listed in the log and in a one-time notice. Safe to run again; already-moved files are skipped.
- Desktop: a custom Drives folder (prefs `drivesDir`, e.g. a NAS) is kept as an override for `drives/` only, and the Drives *Use another folder…* menu stays on desktop. On Android and iOS that menu is removed, because the folder choice lives in Settings → Storage.

**Settings → Storage:**
- The current folder path (copy button; desktop: *Show folder*), free space, and the size and file count of each subfolder.
- *Change folder…* opens the same choices. If the folder holds files: **Move files** (default) / **Start empty** / Cancel. A move shows progress, and the old folder is left in place if anything fails.
- *Export all data…* (§6.4).

**Service:** `DataFolder` (`app/lib/data/services/storage/`) resolves the root, gives subfolder paths (`dir(DataKind.drives)`…), creates them, reports free space and sizes, runs the move from older versions and changes the root. It replaces `defaultDrivesDir()` (`drive_io_io.dart`), the CSV sink's path (`io_bits_io.dart`) and `packsDir()` (`pack_io_io.dart`). Prefs: `dataRoot`, `dataRootChosen`, `dataMigratedFrom`.

**Write failures mid-session** (SD card pulled, disk full): writers that open new files (recording, log rotation, export) fall back to Revline's own internal folder, log a warning, and the Storage page shows a banner until the folder is back or changed. The existing `LineFile` behaviour stays: a write error mid-recording drops lines instead of throwing into the poll loop.

### 6.2 Debug log — engine

- **Library:** `package:logging` (BSD-3, by the Dart team), added to `obd_core`, `serial_ffi` and the app, and credited under Settings → Licences. Hierarchical named loggers per area: `app`, `storage`, `settings`, `ui`, `connect`, `elm`, `ble`, `classic`, `wifi`, `usb`, `serial`, `link`, `packs`, `drives`, `record`, `care`, `alarms`, `service`, `codes`, `modules`.
- **Levels → `logging` levels:** Basic = `INFO` (with `WARNING` and `SEVERE`), Detailed = `FINE`, Verbose = `ALL` (poll cycles at `FINER`, adapter traffic and raw transport bytes at `FINEST`). The default is **Basic**, and it's the lowest choice (there is no Off). A level change takes effect immediately and is logged.
- **Messages are built lazily** (`log.finest(() => …)`), so Verbose-only formatting such as hex dumps costs nothing at Basic.
- **Starts first:** `main()` becomes `runZonedGuarded(() async { RevLog.start(); WidgetsFlutterBinding.ensureInitialized(); … })`. `RevLog.start()` hooks `FlutterError.onError`, `PlatformDispatcher.instance.onError`, the zone's error handler and `Isolate.current.addErrorListener`, and logs each with its stack trace at `SEVERE`. Until `DataFolder` has resolved, lines go to an in-memory buffer. They're written to the file as soon as it opens, so nothing from startup is lost.
- **Writer:** a buffered line writer like `LineFile`. Lines are written every 250 ms or every 200 lines; `WARNING` and above are written at once, so the context before a crash survives. The writer never awaits in the caller's path.
- **In-memory ring:** the last 5 000 lines, for the live viewer.
- **Files:** `debug/revline-YYYYMMDD-HHMMSS.log`, a new file each launch. A file that grows past 20 MB continues in `…-2.log` and so on. **Size limit** (setting: 25 / 50 / **100** / 250 MB) for the whole `debug/` folder: the oldest files are deleted at launch and on each rollover, always keeping the current and previous runs. The folder is never put back by a move or restore.
- **Clean-end marker:** `— session end —` is written on `AppLifecycleListener.onExitRequested` / `detached` and on `exit`. At launch, if the previous file has no end line, log `WARNING previous run ended without closing (crash, or the system closed the app)`. Phones often kill backgrounded apps, so the wording doesn't claim a crash. The last `paused` time is included.
- **Web build:** memory only, export as a download.

### 6.3 Debug log — what gets logged

| Area | Basic | + Detailed | + Verbose |
| --- | --- | --- | --- |
| Startup | Header (below), "previous run ended without closing" | Each init step with ms (prefs, settings, care, drives, packs init, reminders, permissions asked and answers), time to first frame | — |
| App lifecycle | resumed / paused / detached / exit requested | Screen changes (shell destination, pushed routes) | — |
| Settings | — | Each change: key, old → new (Link token never) | — |
| Storage | Folder chosen / changed, move results, fallbacks, write errors, free space under 200 MB | Files created / deleted / rotated | — |
| Connect | Attempt: transport, adapter name, protocol override; result with total time; protocol; failure reason in plain words + exception | Every status step with ms: open transport; BLE scan (devices seen, chosen service/characteristics, MTU); Classic pairing state; Wi-Fi Find probes and answers, Android network pinning; USB permission / attach / detach, chip VID:PID; line-speed tries; each ELM init command and its short reply; ATI / @1 / RV / DP / DPN; supported-PID discovery per ECU and the union | Raw bytes in and out of the transport (hex + ASCII), BLE notify chunk sizes |
| Reconnect | Link lost (reason), each attempt and back-off, reconnected after N s, gave up | — | — |
| Live polling | Polling started / stopped, PIDs watched | Every 10 s: Hz, cycles, timeouts, slowest PID | Every poll cycle: PIDs and ms |
| Adapter traffic | — | — | Every `ElmSession` command and reply (the existing `traffic` stream): TX, RX, ms, timeouts, errors |
| Recording | Start / stop, file paths, rows written, errors | Buffered-write flushes that took > 50 ms | — |
| Codes / readiness / VIN / module scan | Each read: result count or error | Each request and decoded answer | (traffic covers raw) |
| Service functions | Run start, gate checks with values, each step's result, end state | Each request / expected / actual | — |
| Link | Server start (port), client connect / disconnect, token rejected | Frame rate every 10 s | Each frame |
| Packs | Install / update / remove / verify result, source added | Download progress steps, index fetches | — |
| Alarms / Care / reminders | Alarm fired, reminder posted | Rule changes, Care item recorded | — |
| Errors | Every uncaught error with stack trace, every caught error that changes what the user sees | — | — |

**File header** (first lines of every file): app version and build, platform, OS version, device model (Android `Build.MANUFACTURER/MODEL/SDK_INT` through the existing method channel; iOS `utsname.machine`; desktop hostname omitted), locale, time zone and UTC offset, data folder, log level, launch time, and whether the previous run closed cleanly.

**Line format:**

```
2026-11-27 14:31:05.123  I  connect  Connected to OBDII (Bluetooth) in 3.42 s, ISO 15765-4 (CAN 11/500)
2026-11-27 14:31:05.140  V  elm      TX 010C0D05 | RX 7E8 06 41 0C 1A F8 0D 32 | 38 ms
2026-11-27 14:31:09.002  E  ble      Notify stream error: PlatformException(…)
  #0 …stack trace lines indented two spaces…
```

Letters: E error, W warning, I info, D detailed, V verbose. Local time, with the offset in the header.

### 6.4 Export and redaction

**Export debug logs** (Settings → Debug log → *Export…*): pick files (current and previous run ticked by default), then the redaction ticks are shown in the sheet, then a zip `revline-debug-YYYYMMDD-HHMM.zip` with the chosen `.log` files and a `README.txt` saying which redactions were applied. Phone: share sheet. Desktop: save dialog. Zips are written in `exports/`, and only the last 5 are kept.

**Redaction**, applied only to the exported copy (the files on the device stay complete). The ticks are saved in prefs and all are on by default:

| Tick | What is replaced | How |
| --- | --- | --- |
| VIN | Every VIN seen this run or in the file, as text **and** as hex bytes; plus the data bytes of every reply to a `0902` request, so a VIN split across ISO-TP frames is caught too | Values noted when read (`Redact.note`), plus the 17-character VIN pattern; replaced with `<VIN-1>`, `<VIN-2>`… (the same VIN gets the same token throughout) |
| Adapter IDs | Bluetooth MAC addresses, BLE device IDs (iOS UUIDs), USB serial numbers | Noted values + MAC pattern → `<MAC-1>`, `<DEV-1>`, `<SERIAL-1>` |
| Network | IPv4/IPv6 addresses, Wi-Fi network names | Noted values + IP patterns → `<IP-1>`, `<SSID-1>` |
| Folder paths | The user's home folder and user name inside paths | Replaced with `<HOME>`, `<USER>` |
| *(always)* | The Link pairing token | Never written in the first place; scrubbed again on export |

Adapter names (e.g. "vLinker MC+") and ECU names stay visible: they're needed for debugging and aren't personal.

**Export all data** (Settings → Storage → *Export all data…*): a zip `revline-all-YYYYMMDD-HHMM.zip` containing `drives/`, `csv/`, `debug/`, `packs/` (each can be unticked; sizes shown), plus `backup.json` with every Revline SharedPreferences key (settings, Care schedule, history and odometer, alarm rules, pack sources, data-folder info, minus the Link token) and a `README.txt`. This is a personal backup, so it is **not redacted**, and the sheet says so. The zip is streamed to `exports/` (no whole-file memory spike), then shared or saved as above, with progress and a *Cancel* button.

The existing per-drive *Share drive* / *CSV* exports stay as they are.

New dependency: `archive` (MIT) for zip writing, credited under Licences.

### 6.5 Settings → Debug log page

```
Settings › Debug log
  Level            [ Basic | Detailed | Verbose ]
  Live view                                   ›   (filter by level and area, search, pause, copy line)
  Log files        12 files · 38 MB           ›   (date, size, closed cleanly / ended early; tap to view)
  Export…                                     ›
  Redact on export
    ☑ VIN   ☑ Adapter IDs   ☑ Network   ☑ Folder paths
  Keep up to       [ 100 MB ▾ ]
  Clear logs                                      (confirm; keeps the current file)
```

It follows the active style preset's tokens like every other screen. On phones the page lives under Settings; on desktop it's a section of the Settings page.

## 7. Constraints

- Licences: MIT / BSD / Apache-2.0 only, each credited under Settings → Licences. New: `logging` (BSD-3) and `archive` (MIT).
- Flutter 3.50.1 / Dart 3.14; one codebase for Android, iOS, Windows, macOS and Linux (web stubs stay compiling).
- `obd_core` and `serial_ffi` stay pure Dart.
- Working style: whole files, tests with every change, feature branch, merge only when Warwick says. Commits carry the Co-Authored-By and Claude-Session trailers.
- Safety rules unchanged: logging is read-only and never gates anything.

## 8. Tests and checks

- **obd_core / serial_ffi:** log lines are emitted at the right levels for init, discovery, reconnect and traffic; behaviour is unchanged with logging at ALL vs INFO (the existing 80 + 12 tests pass at both).
- **App, logging:** buffer before the folder resolves → flushed to the file; rollover at 20 MB; size cap keeps current and previous runs; clean-end marker and "ended without closing" detection; level change takes effect live; an uncaught async error and a `FlutterError` land in the file with stack traces.
- **App, redaction:** VIN as text, as hex, and split across a multi-frame `0902` reply; MAC, iOS device UUID, USB serial, IPv4/IPv6, SSID, home path; the Link token always; the same value gets the same token; the device copy is unchanged.
- **App, storage:** default and choices per platform (path_provider mocked); first-launch screen shows once; move from 0.1.9 layout (rename and copy paths, a failing file stays put, safe to re-run); change folder with Move / Start empty; fallback when the folder can't be written; Drives no longer lists recording CSVs twice.
- **App, export:** zip contents and README for both exports; `backup.json` has every Revline key except the Link token.
- **Performance:** the demo car at full poll rate for 60 s at Verbose vs Basic, with Hz within 5 %.
- **Screenshots:** first-launch screen (phone and desktop), Storage page, Debug log page and live view, in Studio and Garage.
- Analyzer clean; Linux release build launches under Xvfb; APK from CI.

## 9. Release

0.1.10: bump `app/pubspec.yaml` and `app/lib/version.dart`, a `docs/CHANGELOG.md` entry, a `docs/SPEC.md` phase line (and the requirement rows for the log and storage), then refresh the EFI2000 project docs, spec sheet and roadmap.

## 10. Decided by Warwick (2026-11-27)

- The log is mainly for his own use, with an option in the log settings to redact certain information.
- A default data folder is created at first launch, with a prompt and the option to store files elsewhere.
- Storage option 3 on Android, on condition that everything can be exported.
- Accepted Claude's proposals: three levels (Basic / Detailed / Verbose), plain-text log, redaction applied on export, one file per launch with a size limit, Documents/Revline as the Android default.

## 11. Claude's calls (check while reading)

- CSVs move to their own `csv/` folder (not `drives/`), so Drives doesn't list each drive twice.
- Packs move into the visible `packs/` folder.
- There is no Off level: Basic is always on.
- *Export all data* is a personal backup and is **not redacted**. Redaction ticks apply to debug-log exports.
- No restore of `backup.json` in this version.
- On desktop, the Drives folder override (e.g. NAS) stays; on phones it moves into Settings → Storage.
- Default size limit 100 MB, with rollover at 20 MB per file.

## 12. Left to the builder

Exact regexes; ring and buffer sizes within the limits above; viewer widget details; device-info plumbing per platform; how the move reports progress; wording of notices.

## 13. Known limits

- **Android reinstall:** after Revline is uninstalled and reinstalled, Android no longer lets it read the files it made earlier in Documents or Download. Drives come back with *Open…*, packs by adding them again, or pick Revline's own folder (which uninstalling deletes instead). Files copied into the folder from a PC aren't seen for the same reason; use *Open…*.
- **No any-folder choice on Android or iPhone** (by choice, §5).
- **Native crashes** that kill the process are seen only as "previous run ended without closing".
