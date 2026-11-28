# Debug log + Revline data folder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Revline a debug log that starts at launch (three levels, viewer, redacted export) and one Revline data folder (default created on first launch, changeable, everything exportable).

**Architecture:** A pure-Dart log core (`RevLog` + `Redactor`) lives in `obd_core` so the protocol and serial packages log directly through `package:logging`. The app adds `DebugLog` (buffered file writer, ring, rollover, size cap, crash hooks), `DataFolder` (root, subfolders, choices per platform, move from 0.1.9, fallback), `Exporter` (zips), and three screens (first launch, Storage, Debug log). Every existing file writer gets its folder from `DataFolder`.

**Tech Stack:** Flutter 3.50.1 / Dart 3.14, `package:logging` (BSD-3), `package:archive` (MIT), `provider` + `ChangeNotifier` (MVVM as in the rest of the app), Kotlin method channel on Android, Swift on iOS.

**Spec:** `docs/superpowers/specs/2026-11-27-debug-log-and-data-folder-design.md` (also the EFI2000 project doc `claude/Revline-DEBUG-LOG-DESIGN.md`).

## Global Constraints

- Branch `feature/debug-log`, cut from `feature/session-viewer` (`67c7d5e`). Target version **0.1.10**. Merge to `main` only when Warwick says.
- Dependencies: MIT / BSD / Apache-2.0 only, each shown under Settings → Licences. New: `logging` (BSD-3) in `obd_core`, `serial_ffi`, `app`; `archive` (MIT) in `app`.
- `obd_core` and `serial_ffi` stay pure Dart. The web build keeps compiling (stubs: memory-only log, no folder).
- Levels: Basic = `Level.INFO`, Detailed = `Level.FINE`, Verbose = `Level.ALL`. Default **Basic**; there is no Off. Poll cycles at `FINER`, adapter traffic and raw transport bytes at `FINEST`. Messages that are costly to build use closures (`log.finest(() => …)`).
- Logger names: `revline.<area>`; areas exactly `app storage settings ui connect elm ble classic wifi usb serial link packs drives record care alarms service codes modules`.
- Line format: `yyyy-MM-dd HH:mm:ss.SSS␠␠L␠␠<area padded to 8>␠<message>` (local time; the prefix is 37 characters). Letters: E (SEVERE/SHOUT), W (WARNING), I (INFO/CONFIG), D (FINE), V (FINER/FINEST). Continuation and stack lines are indented two spaces.
- Files: `debug/revline-YYYYMMDD-HHMMSS.log`, a new file each launch, rolling over to `…-2.log`, `…-3.log` at **20 MB**. Size limit choices **25 / 50 / 100 / 250 MB**, default **100 MB**; always keep the current and previous runs. End marker line `— session end —`.
- Writer: flush every **250 ms** or **200 lines**; WARNING and above flushed at once; it never throws into the caller. Ring of the last **5 000** records.
- Data folder layout: `Revline/{drives,csv,debug,exports,packs}`. Prefs keys `dataRoot`, `dataRootChosen`, `dataMigratedFrom`; log settings `debugLevel`, `debugCapMb`, `redactKinds`.
- Android default `/storage/emulated/0/Documents/Revline`; `WRITE_EXTERNAL_STORAGE` with `maxSdkVersion="28"`; `android:requestLegacyExternalStorage="true"`. iOS: `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` = true.
- Export zips `exports/revline-debug-YYYYMMDD-HHMM.zip` and `exports/revline-all-YYYYMMDD-HHMM.zip`; keep the last **5**. *Export all data* is not redacted. The Link pairing code is never written to the log and is always scrubbed on export.
- Redaction tokens: `<VIN-n>`, `<MAC-n>`, `<DEV-n>`, `<SERIAL-n>`, `<IP-n>`, `<SSID-n>`, `<HOME>`, `<USER>`, `<SECRET>`.
- Performance: demo car at full poll rate, Hz at Verbose within **5 %** of Basic.
- Safety rules unchanged: logging is read-only and never gates anything.
- Working style: whole files, tests with every change, analyzer clean. Each commit ends with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_011a2h249Jeebwo8g7kzKaaJ
  ```

## Review Focus

1. **Clone adapters send NUL, control and garbage bytes, sometimes in long bursts.** Each record must stay one record in the file: control characters escaped as `\xNN`, and a message capped at 4 000 characters with `… (+N chars)`. Test in Task 1.
2. **Disk full or write error on the debug file.** The app keeps running, the caller never sees an exception, one warning goes to the ring, `writeError` is set (banner), and the ring keeps every line. Test in Task 4.
3. **One Verbose run is bigger than the size limit on its own** (cap 25 MB, run writes 60 MB). The oldest parts of the current run are deleted, the active part and the previous run are kept. Test in Task 4.
4. **The data folder can't be reached at launch** (NAS offline, SD card removed, Android 9 permission denied). The app opens on the fallback folder within the normal time (writable check times out after 3 s), shows the banner, and never hangs. Test in Task 6.
5. **Export while Verbose traffic is being written.** The zip has every line up to the moment of export and no half lines, and the live file keeps growing untouched. Test in Task 7.

---

## Before Task 1: workspace

- [ ] Install Flutter 3.50.1 and the Android SDK as in the passover sheet ("Fresh cloud workspace gotchas"): Flutter from `storage.googleapis.com` (releases_linux.json), cmdline-tools 9862592, `platforms;android-37.0`, `build-tools;37.0.0`, `ndk;28.2.13676358`, `~/.gradle/gradle.properties` memory settings.
- [ ] Baseline: `cd packages/obd_core && dart test` → 80 pass; `cd ../serial_ffi && dart test` → 12 pass; in `app`: `flutter test test/app_smoke_test.dart test/vehicle_repository_test.dart test/pack_repository_test.dart test/reminders_test.dart test/real_pack_test.dart test/transports_test.dart test/drives_test.dart` → 31 pass, 1 skipped. Stop and report if any fail.

---

### Task 1: Log core in obd_core (`RevLog`, `DebugLevel`, line format)

**Files:**
- Modify: `packages/obd_core/pubspec.yaml` (add `logging: ^1.3.0`)
- Create: `packages/obd_core/lib/src/log/rev_log.dart`
- Modify: `packages/obd_core/lib/obd_core.dart` (export `src/log/rev_log.dart`, and also re-export `package:logging/logging.dart` show `Level, Logger, LogRecord`)
- Test: `packages/obd_core/test/log_test.dart`

**Interfaces:**
- Produces:
  - `enum DebugLevel { basic, detailed, verbose }` with extension `DebugLevelX`: `Level get level` (INFO / FINE / ALL), `String get label` ('Basic' / 'Detailed' / 'Verbose').
  - `abstract final class RevLog`:
    - `static const List<String> areas` (the 20 areas from Global Constraints)
    - `static Logger of(String area)`: returns `Logger('revline.$area')`; asserts `areas.contains(area)`
    - `static void setLevel(DebugLevel l)`: sets `Logger.root.level = l.level`
    - `static String areaOf(LogRecord r)`: the logger name after `revline.` (or the full name for foreign loggers)
    - `static String letter(Level l)`
    - `static String format(LogRecord r)`: the full record, possibly several lines joined by `\n`
    - `static const int prefixLength = 37`, `static const int maxMessage = 4000`

- [ ] **Step 1: Write the failing tests**

```dart
test('levels map to logging levels', () {
  expect(DebugLevel.basic.level, Level.INFO);
  expect(DebugLevel.detailed.level, Level.FINE);
  expect(DebugLevel.verbose.level, Level.ALL);
});
test('letters', () {
  expect([Level.SHOUT, Level.SEVERE, Level.WARNING, Level.INFO, Level.CONFIG, Level.FINE, Level.FINER, Level.FINEST].map(RevLog.letter).join(), 'EEWIIDVV');
});
test('fixed columns', () {
  final line = RevLog.format(LogRecord(Level.INFO, 'Connected to OBDII (Bluetooth) in 3.42 s', 'revline.connect'));
  expect(line, matches(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  I  connect  Connected to OBDII \(Bluetooth\) in 3\.42 s$')));
  expect(line.indexOf('Connected'), RevLog.prefixLength);
  expect(RevLog.format(LogRecord(Level.FINEST, 'TX 010C', 'revline.elm')).substring(23), '  V  elm      TX 010C');
});
test('multi-line message and \\r become indented continuation lines', () {
  final lines = RevLog.format(LogRecord(Level.FINEST, 'RX 0902 (40 ms)\r014\r\n0: 49 02 01', 'revline.elm')).split('\n');
  expect(lines.sublist(1), ['  014', '  0: 49 02 01']);
});
test('error and stack trace are appended indented', () {
  final lines = RevLog.format(LogRecord(Level.SEVERE, 'Notify failed', 'revline.ble', StateError('gone'), StackTrace.fromString('#0 a\n#1 b'))).split('\n');
  expect(lines.sublist(1), ['  error: Bad state: gone', '  #0 a', '  #1 b']);
});
test('control bytes escaped, tab kept, long message capped', () {   // Review Focus 1
  expect(RevLog.format(LogRecord(Level.FINEST, 'RX \x00\x01AB\x7F\tok', 'revline.usb')), endsWith(r'RX \x00\x01AB\x7F' '\tok'));
  final long = RevLog.format(LogRecord(Level.FINEST, 'x' * 10000, 'revline.usb'));
  expect(long.split('\n'), hasLength(1));
  expect(long, endsWith('x… (+6000 chars)'));
  expect(long.length, RevLog.prefixLength + 4000 + '… (+6000 chars)'.length);
});
test('setLevel changes what is emitted', () {
  final got = <LogRecord>[];
  final sub = Logger.root.onRecord.listen(got.add);
  RevLog.setLevel(DebugLevel.basic);
  RevLog.of('elm').fine('hidden');
  RevLog.setLevel(DebugLevel.detailed);
  RevLog.of('elm').fine('shown');
  sub.cancel();
  expect(got.map((r) => r.message), ['shown']);
});
```

- [ ] **Step 2: Run to verify they fail**
Run: `cd packages/obd_core && dart pub get && dart test test/log_test.dart`
Expected: FAIL (`DebugLevel` / `RevLog` not defined).

- [ ] **Step 3: Implement `rev_log.dart`**
Normalise `\r\n` and lone `\r` to `\n` before splitting into continuation lines; escape `[\x00-\x08\x0B-\x1F\x7F]` as `\xNN` (uppercase hex); cap the message (all lines combined) at `maxMessage` characters before splitting. Time is `r.time` in local time. Error line text is `'error: ${r.error}'`; stack lines are `r.stackTrace.toString()` split on `\n`, empty lines dropped.

- [ ] **Step 4: Run tests**
Run: `dart test test/log_test.dart && dart test` → all pass (80 + 7).

- [ ] **Step 5: Commit**
`git add packages/obd_core && git commit -m "obd_core: RevLog log core (levels, areas, line format)"` (with trailers).

---

### Task 2: Redaction (`Redactor`) in obd_core

**Files:**
- Create: `packages/obd_core/lib/src/log/redact.dart`
- Modify: `packages/obd_core/lib/obd_core.dart` (export it)
- Test: `packages/obd_core/test/redact_test.dart`

**Interfaces:**
- Consumes: `RevLog.prefixLength` (Task 1).
- Produces:
  - `enum RedactKind { vin, adapterId, network, paths }` with `String get label` ('VIN', 'Adapter IDs', 'Network', 'Folder paths').
  - `class Redactor`:
    - `void note(RedactKind kind, String value, {String tag = ''})`: `tag` is the token stem; it defaults to `VIN` for vin, `DEV` for adapterId, and `IP` for network. Callers pass `MAC`, `SERIAL` or `SSID`. Empty or short values (< 4 characters) are ignored.
    - `void noteSecret(String value)`: always replaced with `<SECRET>`, whatever kinds are chosen
    - `void noteHome(String homeDir, {String? user})`
    - `RedactPass pass(Set<RedactKind> kinds)`
  - `class RedactPass`: `String line(String line)` (keeps state across lines, so call it in file order), `String text(String s)` (splits on `\n` and calls `line`), `Map<String, int> get counts` (token stem → number of distinct values replaced).

Rules (from spec §6.4): the first `RevLog.prefixLength` characters of a line that starts with a timestamp are never changed. Noted values are matched as plain text (case-insensitive) and, for VINs, also as ASCII hex with and without spaces (`57 56 57…`, `575657…`). Patterns:
- VIN: 17 uppercase characters of `[A-HJ-NPR-Z0-9]` between word boundaries, with at least 2 digits and at least one letter in `[G-HJ-NPR-Z]`, so pure hex never matches. Case-sensitive (noted VINs are matched case-insensitively).
- MAC: `([0-9A-F]{2}[:-]){5}[0-9A-F]{2}` → `<MAC-n>`.
- IPv4: four dotted groups each 0–255.
- IPv6: contains `::` or 7 colons with hex groups. Times like `12:34:56` must not match.
- Paths: `C:\Users\<name>`, `/Users/<name>`, `/home/<name>` → `<HOME>`.

UUIDs are matched only when noted (standard BLE service UUIDs stay visible).

**VIN block:** a record whose message starts with `TX 09 ?02` opens a block that lasts until the next record whose message starts with `TX `. Inside the block, records from `ble classic wifi usb serial` get the message `<hidden: VIN reply>`. The `elm` `RX` record keeps its first line, and in its continuation lines every standalone 2-hex-digit token becomes `**`. The same value always gets the same number within one pass.

- [ ] **Step 1: Write the failing tests**

```dart
const vin = 'WVWZZZ3CZEE512345';
const p = '2026-11-27 14:31:05.100  I  connect  ';           // 37-char prefix
test('noted VIN as text and hex; same VIN same token', () {
  final r = Redactor()..note(RedactKind.vin, vin);
  final pass = r.pass({RedactKind.vin});
  expect(pass.line('${p}VIN $vin'), '${p}VIN <VIN-1>');
  expect(pass.line('${p}raw 57 56 57 5A 5A 5A 33 43 5A 45 45 35 31 32 33 34 35'), '${p}raw <VIN-1>');
  expect(pass.line('${p}again ${vin.toLowerCase()}'), '${p}again <VIN-1>');
  expect(pass.counts['VIN'], 1);
});
test('VIN pattern catches un-noted VINs, not hex or words', () {
  final pass = Redactor().pass({RedactKind.vin});
  expect(pass.line('${p}from file 1HGCM82633A004352'), '${p}from file <VIN-1>');
  expect(pass.line('${p}cal ID 0123456789ABCDEF0'), '${p}cal ID 0123456789ABCDEF0');  // 17 hex characters: not a VIN
});
test('VIN block hides transport bytes and RX payload until the next TX', () {
  final pass = Redactor().pass({RedactKind.vin});
  final out = pass.text([
    '2026-11-27 14:31:05.100  V  elm      TX 0902',
    '2026-11-27 14:31:05.120  V  ble      rx 20 bytes 34 39 20 30 32 |49 02|',
    '2026-11-27 14:31:05.140  V  elm      RX 0902 (40 ms)',
    '  014',
    '  0: 49 02 01 57 56 57',
    '2026-11-27 14:31:05.200  V  elm      TX 010C',
    '2026-11-27 14:31:05.230  V  ble      rx 9 bytes 34 31 20 30 43',
  ].join('\n')).split('\n');
  expect(out[1], endsWith('ble      <hidden: VIN reply>'));
  expect(out[2], endsWith('RX 0902 (40 ms)'));
  expect(out.sublist(3, 5), ['  014', '  0: ** ** ** ** ** **']);
  expect(out[6], endsWith('rx 9 bytes 34 31 20 30 43'));
});
test('adapter IDs, network, paths; timestamp untouched', () {
  final r = Redactor()
    ..note(RedactKind.adapterId, 'A1B2C3D4-0000-4000-8000-ABCDEF012345')
    ..note(RedactKind.adapterId, 'FT5XK2QA', tag: 'SERIAL')
    ..note(RedactKind.network, 'WiFi_OBDII', tag: 'SSID')
    ..noteHome('C:\\Users\\Warwick', user: 'Warwick');
  final pass = r.pass(RedactKind.values.toSet());
  expect(pass.line('${p}BLE A1B2C3D4-0000-4000-8000-ABCDEF012345 svc 0000fff0-0000-1000-8000-00805f9b34fb'),
      '${p}BLE <DEV-1> svc 0000fff0-0000-1000-8000-00805f9b34fb');
  expect(pass.line('${p}paired 00:1D:A5:68:98:8B serial FT5XK2QA'), '${p}paired <MAC-1> serial <SERIAL-1>');
  expect(pass.line('${p}on WiFi_OBDII at 192.168.0.10:35000 and fe80::1c2b:3d4e:5f60:7a8b'), '${p}on <SSID-1> at <IP-1>:35000 and <IP-2>');
  expect(pass.line(r'2026-11-27 14:31:05.100  I  storage  folder C:\Users\Warwick\Documents\Revline (Warwick)'),
      r'2026-11-27 14:31:05.100  I  storage  folder <HOME>\Documents\Revline (<USER>)');
  expect(pass.line('${p}reply at 12:34:56, AT SP 6, ISO 15765-4'), '${p}reply at 12:34:56, AT SP 6, ISO 15765-4');
});
test('unticked kinds stay; secret always goes', () {
  final r = Redactor()..note(RedactKind.vin, vin)..noteSecret('483921');
  final pass = r.pass({});
  expect(pass.line('${p}VIN $vin code 483921'), '${p}VIN $vin code <SECRET>');
});
```

- [ ] **Step 2: Run to verify they fail**
Run: `dart test test/redact_test.dart` → FAIL (`Redactor` not defined).

- [ ] **Step 3: Implement `redact.dart`** per the rules above.

- [ ] **Step 4: Run tests**
`dart test` → all pass.

- [ ] **Step 5: Commit** — "obd_core: Redactor for log exports (VIN, adapter IDs, network, paths, secret)".

---

### Task 3: Log from obd_core and serial_ffi

**Files:**
- Modify: `packages/obd_core/lib/src/elm/elm_session.dart`, `packages/obd_core/lib/src/obd_client.dart`, `packages/obd_core/lib/src/serial/serial_link.dart`, `packages/obd_core/lib/src/uds/module_scan.dart`, `packages/obd_core/lib/src/uds/service_function.dart`
- Modify: `packages/serial_ffi/pubspec.yaml` (add `logging: ^1.3.0`), `packages/serial_ffi/lib/src/*.dart` (open / close / list / errors)
- Test: `packages/obd_core/test/log_instrumentation_test.dart`, `packages/serial_ffi/test/serial_ffi_test.dart` (one new test)

**Interfaces:**
- Consumes: `RevLog.of`, `RevLog.setLevel` (Task 1).
- Produces: these exact message shapes, which `Redactor`'s VIN block (Task 2) and the Task 10 tests rely on:
  - `elm` FINEST at send: `TX <cmd>`. FINEST on reply: `RX <cmd> (<ms> ms)` with the raw reply (trimmed, `\r` kept) as continuation.
  - `elm` FINE on timeout: `timeout after <ms> ms on <cmd>`. WARNING on write failure: `write failed on <cmd>: <error>`.
  - `elm` FINE in `initialize`: one line per step, `<cmd> → <first reply line>`. FINE at the end: `adapter <ATI reply>, <@1 reply or "no @1">, <voltage> V, protocol <DPN>/<DP>, clone: <bool>`.
  - `elm` FINE in `discoverSupportedPids` (obd_client): one line per ECU and range, `ECU <hdr> PIDs <range>: <count> supported`, then `supported PIDs: <union count>`.
  - `serial` FINE: `try <baud> baud: answered|no answer`, `using <baud> baud`; WARNING on open errors.
  - `modules` FINE per module: `<addr> <name>: found|no answer`.
  - `service` INFO: `run <slot> on <module>`, `gate <name>: <value> <ok|FAIL>`, `step <n> <ok|stopped: reason>`, `end <state>`; FINE `step <n> request <hex> expected <hex> got <hex>`.
  - `serial` (serial_ffi) FINE: `list: <n> ports`, `open <port> @ <baud>`, `close <port>`; WARNING `open <port> failed: <error/code>`.

- [ ] **Step 1: Write the failing tests**

```dart
test('demo session logs init, discovery and traffic at ALL', () async {
  final got = <LogRecord>[];
  final sub = Logger.root.onRecord.listen(got.add);
  RevLog.setLevel(DebugLevel.verbose);
  final c = ObdClient(DemoTransport(latency: Duration.zero));
  await c.transport.connect();
  await c.session.initialize();
  c.supportedPids = await c.discoverSupportedPids();
  await c.readPids(pidTable.where((p) => p.pid == 0x0C).toList());
  await sub.cancel();
  final elm = got.where((r) => r.loggerName == 'revline.elm').map((r) => r.message).toList();
  expect(elm, contains('TX ATZ'));
  expect(elm.any((m) => m.startsWith('RX 010C (')), isTrue);
  expect(elm.any((m) => m.startsWith('adapter ')), isTrue);
  expect(elm.any((m) => m.startsWith('supported PIDs: ')), isTrue);
});
test('INFO emits nothing from elm and builds no traffic strings', () async { /* same flow at basic: no revline.elm records */ });
test('results are identical at Basic and Verbose', () async { /* readPids map at both levels equal */ });
```

serial_ffi (pty test, Linux): `speed detection logs each try` expects FINE records `try 38400 baud: no answer` … `using 115200 baud` in order, using the existing pty fake at 115200.

- [ ] **Step 2: Run** `dart test test/log_instrumentation_test.dart` → FAIL.
- [ ] **Step 3: Add the log calls** listed above, each with a `static final _log = RevLog.of('<area>')` per file. TX/RX and hex use closures. ms come from a `Stopwatch` started in `_exec`.
- [ ] **Step 4: Run** `dart test` in both packages → all pass (obd_core 80 + 7 + 5 + 3, serial_ffi 13).
- [ ] **Step 5: Commit** — "obd_core, serial_ffi: debug logging for init, discovery, traffic, serial, module scan, service runs".

---

### Task 4: App log engine (`DebugLog`, crash hooks)

**Files:**
- Modify: `app/pubspec.yaml` (add `logging: ^1.3.0`)
- Create: `app/lib/data/services/log/debug_log.dart`
- Create: `app/lib/data/services/log/log_store.dart` (conditional export), `log_store_io.dart`, `log_store_stub.dart`, the same split as `drive_io*.dart`
- Create: `app/lib/data/services/log/error_hooks.dart`
- Test: `app/test/debug_log_test.dart`

**Interfaces:**
- Consumes: `RevLog`, `DebugLevel`, `Redactor` (Tasks 1–2).
- Produces:
  - `class LogLine { final DateTime time; final Level level; final String area; final String text; /* formatted, may be multi-line */ }`
  - `class LogFileInfo { final String path, name; final int bytes; final DateTime modified; final bool closedCleanly; final bool current; final String run; /* yyyyMMdd-HHmmss */ }`
  - `abstract class LogStore { Future<void> open(String path); int get length; void append(String text) /* sync, throws on IO error */; Future<void> close(); Future<List<(String path, int bytes, DateTime modified)>> list(String dir); Future<String> tail(String path, int bytes); Future<void> delete(String path); Future<void> move(String from, String to); }` with `LogStore createLogStore()`
  - `class DebugLog extends ChangeNotifier`:
    - `DebugLog({DateTime Function()? now, LogStore? store, int rolloverBytes = 20 * 1024 * 1024})`, `static final DebugLog instance`
    - `static const ringSize = 5000, flushLines = 200; static const flushEvery = Duration(milliseconds: 250); static const capChoicesMb = [25, 50, 100, 250]; static const endMarker = '— session end —';`
    - `final Redactor redactor`
    - `void start({DebugLevel level = DebugLevel.basic})`: listens to `Logger.root.onRecord`; buffers until `attach`
    - `Future<void> attach(String debugDir, {required List<String> header, int capBytes = 100 * 1024 * 1024})`
    - `Future<void> moveTo(String newDebugDir)`
    - `DebugLevel get level; void setLevel(DebugLevel l)` (logs `INFO app log level → <label>`)
    - `void setCap(int bytes)`
    - `List<LogLine> get recent`
    - `String? get currentPath`
    - `bool? get previousRunClean`
    - `Object? get writeError`
    - `Future<void> flush()`
    - `Future<List<LogFileInfo>> files()` (newest first)
    - `Future<void> clear()` (deletes everything except the current file)
    - `Future<void> markEnded()`
  - `void installErrorHooks(DebugLog log)` (`FlutterError.onError`, `PlatformDispatcher.instance.onError`, `Isolate.current.addErrorListener`) and `void onZoneError(Object e, StackTrace st)`, both in `error_hooks.dart`

Header: the caller's `header` lines, each written as `# <line>`. After them, `DebugLog` adds `# previous run: closed cleanly` or `# previous run: ended without closing (last paused <time>)` or `# previous run: none`. It finds this by reading the last 64 KB of the previous run's last part, looking for `endMarker` and the last `app` record whose message is `paused`. When the previous run didn't close, it also logs `WARNING app previous run ended without closing (crash, or the system closed the app)`. A name clash within the same second appends `a`, `b`… to the stamp. Cap enforcement at `attach` and on each rollover deletes the oldest files first, never the current or previous run. If the current run alone is still over the cap, it deletes that run's oldest non-active parts.

- [ ] **Step 1: Write the failing tests** (`now` and `rolloverBytes` injected; temp dirs)

```dart
test('lines logged before attach reach the file', ...);            // start(); log INFO 'early'; attach → file contains 'early' after the header
test('header lines and previous-run line', ...);                    // '# app: 0.1.10' present; '# previous run: none' on first run
test('previous run without end marker is reported', ...);           // write run A without markEnded; new DebugLog attach → previousRunClean false, WARNING in ring, header says 'ended without closing (last paused 2026-11-27 09:12:44)'
test('markEnded writes the end marker', ...);
test('WARNING flushes at once; INFO waits for 250 ms or 200 lines', ...);   // fake store records append calls
test('rollover at rolloverBytes continues in -2', ...);             // rolloverBytes 4096 → names revline-20261127-143102.log, -2.log
test('cap keeps current and previous runs', ...);                   // 4 old runs + 2 → oldest deleted until under cap
test('one run over the cap loses its oldest parts only', ...);      // Review Focus 3: cap 25 kB, rollover 4 kB, write 60 kB → active part + previous run kept, oldest parts gone, total ≤ cap
test('write error: no throw, one warning, ring keeps lines', ...);  // Review Focus 2: store.append throws FileSystemException('No space left on device') → writeError set, exactly one WARNING storage line, later INFO lines still in recent
test('same-second launch gets a suffix', ...);                      // revline-20261127-143102a.log
test('ring keeps the last 5000 records', ...);
test('level change is live and logged', ...);
test('FlutterError and zone errors land with stack traces', ...);   // installErrorHooks; FlutterError.reportError(FlutterErrorDetails(exception: StateError('x'), stack: StackTrace.current)); runZonedGuarded(() => Future(() => throw 'boom'), onZoneError) → SEVERE lines with '  #0'
test('moveTo moves the current file and keeps writing', ...);
```

Write each with explicit `expect`s on file names and contents, in the style above.

- [ ] **Step 2: Run** `cd app && flutter pub get && flutter test test/debug_log_test.dart` → FAIL.
- [ ] **Step 3: Implement** `debug_log.dart`, the store files and `error_hooks.dart`. The writer appends synchronously inside a `try`. On the first failure it sets `writeError`, sends one WARNING to the ring only, calls `notifyListeners`, then drops file writes until `attach` or `moveTo` succeeds. `FlutterError.onError` keeps calling `FlutterError.presentError` in debug mode.
- [ ] **Step 4: Run** the test file, then the full app suite → all pass.
- [ ] **Step 5: Commit** — "app: DebugLog engine (buffer, file per launch, rollover, size cap, end marker, crash hooks)".

---

### Task 5: Platform storage and device info (Android, iOS, desktop free space)

**Files:**
- Create: `app/android/app/src/main/kotlin/com/revline/revline/StorageBridge.kt`
- Modify: `app/android/app/src/main/kotlin/com/revline/revline/MainActivity.kt` (register the bridge; forward `onRequestPermissionsResult`)
- Modify: `app/android/app/src/main/AndroidManifest.xml` (permission with `maxSdkVersion="28"`; `requestLegacyExternalStorage="true"`)
- Modify: `app/ios/Runner/Info.plist` (two keys), `app/ios/Runner/AppDelegate.swift` (channel `revline/storage`: `machine`, `free`)
- Create: `app/lib/data/services/storage/platform_storage.dart`, `free_space.dart` (conditional), `free_space_io.dart`, `free_space_stub.dart`
- Modify: `app/pubspec.yaml` (`ffi` as a direct dependency; it's already in the lock file via serial_ffi)
- Test: `app/test/platform_storage_test.dart`

**Interfaces:**
- Produces:
  - `class AndroidStorageInfo { final int sdk; final String manufacturer, model, documents, download; final String? appExternal; final List<String> sdCards; }`
  - `class PlatformStorage { static const channel = MethodChannel('revline/storage'); Future<AndroidStorageInfo?> androidInfo(); Future<bool> ensureWritePermission(); Future<String> deviceDescription(); }`. `ensureWritePermission()` returns true immediately on API ≥ 29 and asks on ≤ 28. `deviceDescription()` gives 'Google Pixel 7, Android SDK 34', 'iPhone15,2, iOS 17.1' or 'Linux 6.8 (x86_64)'.
  - `Future<int?> freeBytes(String path)`: Android/iOS through the channel (`free`), Windows `GetDiskFreeSpaceExW` via `dart:ffi`, Linux/macOS `df -Pk <path>`; null when unknown.
  - `int? parseDfAvailableKb(String output)`
- Kotlin `info` returns `{sdk, manufacturer, model, documents: Environment.getExternalStoragePublicDirectory(DIRECTORY_DOCUMENTS), download: …(DIRECTORY_DOWNLOADS), appExternal: getExternalFilesDir(null), sdCards: getExternalFilesDirs(null) entries where Environment.isExternalStorageRemovable(f)}`. `free(path)` uses `StatFs(path).availableBytes`, walking up to the nearest existing parent.

- [ ] **Step 1: Failing tests**: the mocked channel `info` map parses into `AndroidStorageInfo`, including a null `appExternal` and two SD cards; `parseDfAvailableKb('Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda1 100 40 52341 44% /\n') == 52341`; `deviceDescription()` on Android uses the mocked values; `ensureWritePermission()` with sdk 34 returns true without calling `requestWritePermission`.
- [ ] **Step 2: Run** `flutter test test/platform_storage_test.dart` → FAIL.
- [ ] **Step 3: Implement** the Dart side, Kotlin, Swift and manifest/plist changes.
- [ ] **Step 4: Run** the tests; then `flutter build apk --debug` (or CI) to check the Kotlin compiles. On this machine, if Maven Central refuses (429), note it and rely on CI.
- [ ] **Step 5: Commit** — "app: storage bridge (Android folders, write permission ≤ API 28, device info, free space)".

---

### Task 6: `DataFolder` service and moving every writer onto it

**Files:**
- Create: `app/lib/data/services/storage/data_folder.dart`, `storage_ops.dart` (conditional), `storage_ops_io.dart`, `storage_ops_stub.dart`
- Modify: `app/lib/data/repositories/drive_library.dart`. The constructor gets `{Future<String> Function()? defaultDir}`; with null it keeps the old `defaultDrivesDir()`, so existing tests still pass. On Android and iOS, `customDir` is ignored.
- Modify: `app/lib/data/services/platform/io_api.dart` + `io_bits_io.dart` + `io_bits_stub.dart`: `LogSink.open(String fileName, List<String> header, {String? dir})`; with `dir` null it uses the old path.
- Modify: `app/lib/data/repositories/vehicle_repository.dart`: add `Future<String> Function()? csvDir`, passed to `LogSink.open`.
- Modify: `app/lib/data/services/packs/pack_io*.dart`: `listPackFiles([String? dir])`, `packsDir()` unchanged as the legacy default.
- Modify: `app/lib/data/repositories/pack_repository.dart`: `PackRepository(prefs, {Future<String> Function()? dir})`.
- Test: `app/test/data_folder_test.dart`, plus one new test in `app/test/vehicle_repository_test.dart`

**Interfaces:**
- Consumes: `PlatformStorage`, `freeBytes` (Task 5); `RevLog.of('storage')` (Task 1).
- Produces:
  - `enum DataKind { drives, csv, debug, exports, packs }` with `String get folder` (same as the name)
  - `class FolderChoice { final String path, label; final bool isDefault, writable; final int? freeBytes; final String? whyNot; }`
  - `class MigrationReport { final int moved, skipped; final List<String> failed; }`
  - `abstract class StorageOps { Future<bool> writable(String dir, {Duration timeout = const Duration(seconds: 3)}); Future<void> move(String from, String to) /* rename, else copy + size check + delete */; Future<List<String>> files(String dir); Future<(int bytes, int files)> usage(String dir); Future<void> ensureDir(String dir); }`
  - `class DataFolder extends ChangeNotifier`:
    - `DataFolder(SharedPreferences prefs, {PlatformStorage? platform, StorageOps? ops})`
    - `static const prefRoot = 'dataRoot', prefChosen = 'dataRootChosen', prefMigrated = 'dataMigratedFrom'`
    - `Future<void> init()`
    - `String get root; bool get chosen; String? get fallbackReason`
    - `String dir(DataKind k)`, `Future<String> ensure(DataKind k)`
    - `Future<List<FolderChoice>> choices()`
    - `String rootFor(String picked)`: `<picked>/Revline` unless the picked folder is already named `Revline`
    - `Future<void> choose(String root)`: sets `prefChosen`, creates the subfolders, runs `migrateLegacy`
    - `Future<MigrationReport> migrateLegacy()`
    - `Future<MigrationReport> changeRoot(String newRoot, {required bool moveFiles, Set<String> skip = const {}, void Function(int done, int total)? onProgress})`
    - `Future<Map<DataKind, (int bytes, int files)>> usage()`
    - `Future<int?> freeBytes()`
    - `void reportWriteFailure(DataKind k, Object error)`

Behaviour:
- **Choices and defaults per platform:** spec §6.1 table. Android labels: 'Documents', 'Download', 'Revline's own folder', 'Revline's own folder on SD card'. Desktop: 'Documents' plus 'Choose a folder…', which the UI handles.
- **Fallback root:** Android `appExternal/Revline`; otherwise `getApplicationSupportDirectory()/Revline`.
- **`init`:** when the chosen root isn't writable within 3 s, use the fallback, set `fallbackReason`, log WARNING.
- **`migrateLegacy`** (skipped when `prefMigrated` is set):
  - `<app docs>/Revline/drives/*` → `drives/`, `<app docs>/Revline/logs/*.csv` → `csv/`, `<app support>/packs/*.pack` → `packs/`.
  - It skips a source that is the same path as its target, and skips a target that exists with the same size. A target that exists with a different size gets ` (2)` added before the extension.
  - Files that fail stay put and go in `failed`. Empty legacy folders are removed.
  - Afterwards it writes `prefMigrated = '0.1.10'`, and on Android and iOS removes `drivesDir`.
- **`changeRoot`:** with `moveFiles`, moves every file of each subfolder except those in `skip`, and leaves the old root in place on any failure. `prefRoot` is written only when it finishes.
- **Logging (`storage`):** INFO root chosen / changed with the move report, fallbacks, write failures, and WARNING when free space is under 200 MB at `init`. FINE for each file moved, created or deleted by `StorageOps`.

- [ ] **Step 1: Failing tests** (mocked `path_provider`, mocked `revline/storage`, `debugDefaultTargetPlatformOverride`, fake `StorageOps` for faults):

```dart
test('android default and choices', ...);     // root == '/sd/Documents/Revline'; labels == ['Documents','Download',"Revline's own folder","Revline's own folder on SD card"]
test('iOS: one choice; linux: Documents + picker', ...);
test('chosen root persists across init', ...);
test('unreachable root at launch → fallback within 3 s, banner reason, warning logged', ...);   // Review Focus 4: ops.writable never completes → init finishes < 4 s, root == fallback, fallbackReason != null
test('android 9, permission denied → Documents greyed with reason, default = own folder', ...);
test('migrateLegacy moves drives, csv, packs; same-path no-op; failing file stays; second run no-op', ...);
test('migrateLegacy on android clears drivesDir', ...);
test('changeRoot move / start empty / skip set / progress', ...);
test('usage counts bytes and files per kind', ...);
test('rootFor appends Revline unless already named Revline', ...);
```

`vehicle_repository_test.dart`: **`recording writes the CSV into csv/ and Drives lists the drive once`**. Demo connect, `startLog`, 2 s, `stopLog`. Check `csv/` has 1 `.csv`, `drives/` has 1 `.revline`, and `DriveLibrary(defaultDir: …).entries.length == 1`.

- [ ] **Step 2: Run** `flutter test test/data_folder_test.dart` → FAIL.
- [ ] **Step 3: Implement** `DataFolder`, the ops and the writer changes above. Every new file open failure in recording, rollover or export calls `reportWriteFailure` and uses `dir` under the fallback root.
- [ ] **Step 4: Run** the full app suite → all pass (existing drives tests unchanged).
- [ ] **Step 5: Commit** — "app: Revline data folder (default per platform, choices, move from 0.1.9, fallback); writers use it".

---

### Task 7: `Exporter` (debug-log zip with redaction, export-all zip with backup)

**Files:**
- Modify: `app/pubspec.yaml` (add `archive: ^4.0.0`)
- Create: `app/lib/data/services/export/exporter.dart` (conditional), `exporter_io.dart`, `exporter_stub.dart`
- Test: `app/test/exporter_test.dart`

**Interfaces:**
- Consumes: `DataFolder.dir/ensure` (Task 6), `DebugLog.flush/files/redactor` (Task 4), `RedactKind`, `RedactPass` (Task 2), `appVersion` (`lib/version.dart`).
- Produces:
  - `class ExportResult { final String path; final int bytes, files; }`
  - `class ExportCancel { bool cancelled = false; }`
  - `class Exporter`:
    - `Exporter({required DataFolder folder, required DebugLog log, required SharedPreferences prefs, DateTime Function()? now})`
    - `static const keepZips = 5`
    - `Future<ExportResult> exportDebugLogs(List<String> logPaths, Set<RedactKind> redact, {ExportCancel? cancel, void Function(double)? progress})`
    - `Future<ExportResult> exportAll({required Set<DataKind> include, ExportCancel? cancel, void Function(double)? progress})`, where `include` is a subset of drives / csv / debug / packs
    - `Map<String, Object?> backupJson()`
    - `Future<void> prune()`

Contents:
- **Debug zip:** each chosen `.log` (read line by line with `LineSplitter`, every line through one shared `RedactPass`) plus `README.txt`. The README holds app version, export time, file list, and `Redacted: VIN, Adapter IDs …` or `Redacted: nothing (the Link code is always removed)`.
- **All zip:** the chosen folders under the same names, `backup.json` = `{"format":"revline-backup","version":1,"app":appVersion,"exported":<ISO-8601>,"prefs":{every key: value}}` with keys matching `/token|secret/i` left out, and a `README.txt` that starts `Personal backup — not redacted.`
- Both are written with `ZipFileEncoder` straight to `exports/`. `prune()` runs after each export. A cancel deletes the partial zip and throws `StateError('cancelled')`.
- Web stub: both methods throw `UnsupportedError`, and the export buttons are hidden on web (the web build is only the browser preview). This replaces the spec's "export as a download" on web.

- [ ] **Step 1: Failing tests**

```dart
test('debug zip: chosen logs + README; VIN redacted in zip, source unchanged', ...);
test('export during active writing has every line, no half lines', ...);   // Review Focus 5: Timer logs FINEST every 1 ms; export; last line of the zipped file == a complete line that was logged before export returned; source file still growing after
test('all zip: drives/ csv/ debug/ packs/ + backup.json + README', ...);
test('unticked packs are left out', ...);
test('backup.json has every prefs key except token/secret ones', ...);     // mock prefs {units:'imperial', careItems:'[...]', linkToken:'x'} → prefs keys == {units, careItems}
test('prune keeps the newest 5 zips', ...);
test('cancel removes the partial zip', ...);
```

- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Call `log.flush()` before reading, and read each file only up to the length it had at that moment, so no half lines end up in the zip.
- [ ] **Step 4: Run** → pass; full suite → pass.
- [ ] **Step 5: Commit** — "app: exports (debug logs with redaction, all data with backup.json)".

---

### Task 8: First-launch screen, Settings → Storage, Drives folder menu

**Files:**
- Create: `app/lib/ui/features/storage/first_launch_view.dart`, `storage_view.dart`, `folder_choices.dart`, `deliver.dart`
- Modify: `app/lib/main.dart`: create `DataFolder` and provide it; `home` is `FirstLaunchView` until `folder.chosen`
- Modify: `app/lib/ui/features/settings/settings_view.dart`: new section `Data` with rows *Storage* and *Debug log*, which push their pages. *Debug log* opens Task 9's page; until then it's a placeholder route.
- Modify: `app/lib/ui/features/drives/drives_view.dart`: on Android and iOS, `_FolderMenu` shows only *Storage settings…* (pushes `StorageView`); desktop menu unchanged
- Test: `app/test/storage_view_test.dart`, `app/test/storage_shots_test.dart` (tag `shots`)

**Interfaces:**
- Consumes: `DataFolder` (Task 6), `Exporter` (Task 7).
- Produces:
  - `FirstLaunchView({required DataFolder folder, required VoidCallback onDone})`
  - `StorageView()` (reads `DataFolder` and `Exporter` from Provider)
  - `FolderChoiceList({required List<FolderChoice> choices, required String? selected, required ValueChanged<String> onSelect})`
  - `Future<void> deliverExport(BuildContext context, ExportResult r)`: `share_plus` on phones, `getSaveLocation` + copy on desktop

Screens:
- **First launch:** title "Where should Revline keep its files?" and one line saying what goes there (drives, CSVs, debug logs, exports, packs). `FolderChoiceList` shows path, free space and a greyed `whyNot`. *Continue* calls `choose`, shows the migration result notice if anything failed, then `onDone`. Desktop adds *Choose a folder…* (`getDirectoryPath` → `rootFor`). iOS shows the one location and *Continue*.
- **Storage:** current path (copy button; desktop *Show folder* via the existing `openFolder`), free space, a row per `DataKind` with size and file count, the `fallbackReason` banner, *Change folder…* (dialog **Move files** / **Start empty** / Cancel, then a progress dialog; skips `DebugLog.instance.currentPath`, then calls `DebugLog.instance.moveTo`), and *Export all data…*. The export sheet has ticks for Drives / CSV / Debug logs / Packs with sizes, the "not redacted" note, progress and *Cancel*, then `deliverExport`.

- [ ] **Step 1: Failing widget tests**: first launch shows when `dataRootChosen` is unset, *Continue* sets it and shows `Shell`, and a relaunch goes straight to `Shell`; a greyed choice shows its reason and can't be selected; *Change folder…* → *Start empty* calls `changeRoot(moveFiles: false)` (fake `DataFolder`); the export sheet passes unticked kinds; on Android the Drives menu has only *Storage settings…*.
- [ ] **Step 2: Run** `flutter test test/storage_view_test.dart` → FAIL.
- [ ] **Step 3: Implement**, using `context.rev` tokens and the existing `RevCard` / `SectionLabel` widgets.
- [ ] **Step 4: Run** → pass. Shots: `flutter test --update-goldens --tags shots test/storage_shots_test.dart`, which produces `test/shots/storage_first_launch_phone.png`, `storage_first_launch_desktop.png`, `storage_page_studio.png` and `storage_page_garage.png`. Look at each image.
- [ ] **Step 5: Commit** — "app: first-launch folder screen, Settings → Storage, export all data".

---

### Task 9: Settings → Debug log (level, live view, files, export, redaction, size, clear)

**Files:**
- Modify: `app/lib/data/repositories/settings_repository.dart`: `DebugLevel debugLevel` (pref `debugLevel`, default basic), `int debugCapMb` (pref `debugCapMb`, default 100), `Set<RedactKind> redactKinds` (pref `redactKinds`, default all), with `setDebugLevel`, `setDebugCapMb`, `setRedactKinds`. Setters call `DebugLog.instance.setLevel` / `setCap`.
- Create: `app/lib/ui/features/debuglog/debug_log_view.dart`, `log_live_view.dart`, `log_file_view.dart`, `debug_export_sheet.dart`
- Modify: `app/lib/ui/features/settings/settings_view.dart` (the *Debug log* row opens `DebugLogView`)
- Test: `app/test/debug_log_view_test.dart`, shots added to `app/test/storage_shots_test.dart`

**Interfaces:**
- Consumes: `DebugLog` (Task 4), `Exporter.exportDebugLogs`, `deliverExport` (Tasks 7–8), `RedactKind` (Task 2).
- Produces: `DebugLogView()`, `LogLiveView()`, `LogFileView({required String path})`, `DebugExportSheet({required List<LogFileInfo> files})`

The layout follows the spec §6.5 sketch:
- **Live view:** `DebugLog.recent`, level filter chips (E W I D V), area dropdown, search box, pause/resume auto-scroll, long-press to copy a record. It updates on `DebugLog` notifications, throttled to 4 per second.
- **File list:** name, date, size, badge *ended early* when `!closedCleanly && !current`, and *current*.
- **File viewer:** the last 5 000 lines of a file, with search.
- **Export sheet:** current and previous runs ticked, redaction ticks from `settings.redactKinds`.
- **Clear logs:** confirm dialog; keeps the current file.

- [ ] **Step 1: Failing tests**: changing the level updates `SettingsRepository.debugLevel`, `Logger.root.level` and the prefs; the live view filters by level and area and searches; an *ended early* badge shows for an unclean previous file; *Clear* confirms and keeps the current file; the export sheet hands `{vin, paths}` to the exporter when the other two ticks are off; level and cap survive a restart (prefs).
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → pass. Shots `debuglog_page_phone.png`, `debuglog_page_desktop.png`, `debuglog_live_studio.png`; look at them.
- [ ] **Step 5: Commit** — "app: Settings → Debug log (level, live view, files, export with redaction, size limit, clear)".

---

### Task 10: Start at launch and log the app (connect, live, record, transports, Link, packs, settings)

**Files:**
- Modify: `app/lib/main.dart`:
  - `main()` = `runZonedGuarded(() async { DebugLog.instance.start(); installErrorHooks(DebugLog.instance); WidgetsFlutterBinding.ensureInitialized(); … }, onZoneError)`. Start at Basic, then call `DebugLog.instance.setLevel(settings.debugLevel)` once prefs load.
  - Log INFO `start` with ms per init step (FINE).
  - After `DataFolder.init`, call `attach(folder.dir(DataKind.debug), header: [...], capBytes: settings.debugCapMb * 1024 * 1024)` and `redactor.noteHome(<user home>, user: <user name>)`. Header lines, in order: `app: <appVersion>`, `platform: <PlatformStorage.deviceDescription()>`, `locale: <locale> · time zone: <name> (UTC±hh:mm)`, `data folder: <folder.root>`, `level: <label>`, `launched: <yyyy-MM-dd HH:mm:ss>`.
  - `AppLifecycleListener` → INFO `resumed` / `paused` / `detached` / `exit requested`; `markEnded()` on detached and exit.
  - FINE `first frame after <ms> ms` via `addPostFrameCallback`.
- Modify: `app/lib/ui/shell.dart` (FINE `ui` destination changes), plus a `LogRouteObserver` in `app/lib/ui/core/log_route_observer.dart` added to `MaterialApp.navigatorObservers` (FINE pushed and popped route names).
- Modify: `app/lib/data/repositories/vehicle_repository.dart`, with loggers `_conn` (`connect`), `_rec` (`record`), `_codes` (`codes`), `_mods` (`modules`), `_svc` (`service`). The existing `_log` LogSink field keeps its name.
  - **INFO:** `connect: <transport kind> "<adapter>"<, forced protocol P>`; `connected to <adapter> (<kind>) in <s> s, <protocol>`; `failed after <s> s: <friendly> (<exception>)`; `link lost`; `reconnect attempt <n> in <s> s`; `reconnected after <s> s (attempt <n>)`; `gave up reconnecting after <min> min`; `polling <n> PIDs`; `stopped polling`; recording `start <csv path> + <revline path>` / `stop, <rows> rows`. Recording FINE: a buffered-write flush that took over 50 ms.
  - **FINE:** each status step via `_step(String text)` (sets `status`, logs `<text> (+<ms> ms)`); `reportProgress` text likewise; every 10 s `<hz> Hz, <cycles> cycles, <timeouts> timeouts, slowest <PID name> <ms> ms`.
  - **FINER:** each cycle `cycle <n>: <count> PIDs in <ms> ms`.
  - **Codes, readiness, VIN, module scan:** INFO result counts / errors, FINE each decoded answer. When the VIN is read: `DebugLog.instance.redactor.note(RedactKind.vin, vin)`.
- Modify transports:
  - `app/lib/data/services/ble_transport.dart` (`ble`): FINE scan count, chosen service and characteristics, MTU; FINEST notify chunks as `rx <n> bytes <hex> |<ascii>|` and writes `tx …`; note the device ID as adapterId, tag `MAC` on Android and `DEV` on iOS.
  - `classic_transport.dart` (`classic`): FINE bonded and connect; note the MAC.
  - `platform/io_bits_io.dart` (`wifi`: FINE each Find probe and its answer, note IPs; `link`: INFO server start on port, client connect / disconnect, token rejected; FINE frame rate every 10 s; FINEST frames; `noteSecret(code)` when the host starts; **never log the code**).
  - `net_pin.dart` (`wifi`: FINE pin / unpin, note SSID tag `SSID`).
  - `usb_otg.dart` (`usb`: FINE permission asked / answered, attach / detach with chip VID:PID; note the serial number tag `SERIAL`).
  - `platform/serial_bits_ffi.dart` (`serial`: FINE desktop port list).
- Modify: `pack_repository.dart` (`packs` INFO install / update / remove / verify; FINE download steps), `drive_library.dart` (`drives` INFO import results, folder changes), `care_repository.dart` and `reminder_service.dart` (`care` INFO reminder posted, FINE item recorded), alarm callback in `main.dart` (`alarms` INFO fired), `settings_repository.dart` (`settings` FINE `<key>: <old> → <new>` in each setter).
- Test: `app/test/log_wiring_test.dart`; perf test `app/test/log_perf_test.dart` (tag `perf`)

**Interfaces:**
- Consumes: everything above. Produces: nothing new for later tasks.

- [ ] **Step 1: Failing tests**

```dart
testWidgets('demo connect at Detailed logs each step with ms and the result', ...);  // ring has 'connect: Demo', 'Initialising adapter… (+', 'Finding supported sensors… (+', RegExp(r'connected to .* \(Demo\) in \d+\.\d\d s, ')
test('failed connect logs friendly reason and exception', ...);   // fake transport whose connect throws → 'failed after'
test('link drop logs lost, attempts and reconnected', ...);       // demo transport closed → 'link lost', 'reconnect attempt 1 in 1 s', 'reconnected after'
test('Basic has no FINE lines from connect', ...);
test('Link code never appears in the ring; secret noted', ...);   // start LinkHost (io) → ring text contains no host.code; redactor pass({}) of 'code X' → '<SECRET>'
test('VIN read is noted for redaction', ...);
test('settings change logged at FINE', ...);                      // setUnits → 'units: imperial → metric'
```

Perf (`@Tags(['perf'])`): demo car with zero-latency `DemoTransport`, 8 watched PIDs, 60 s at Basic then 60 s at Verbose (file attached to a temp dir). Verbose `hz` ≥ 0.95 × Basic `hz`.

- [ ] **Step 2: Run** `flutter test test/log_wiring_test.dart` → FAIL.
- [ ] **Step 3: Implement** the wiring and log calls above. All FINER and FINEST messages use closures.
- [ ] **Step 4: Run** the tests and the full suite → pass; then `flutter test --tags perf test/log_perf_test.dart` → pass. `flutter analyze` → clean.
- [ ] **Step 5: Commit** — "app: debug log from launch (startup, lifecycle, connect, polling, recording, transports, Link, packs, settings)".

---

### Task 11: Release 0.1.10

**Files:**
- Modify: `app/pubspec.yaml` (version `0.1.10+10`), `app/lib/version.dart` (`appVersion = '0.1.10'`), `docs/CHANGELOG.md` (0.1.10 entry), `docs/SPEC.md` (requirement rows P0-13 Debug log, P0-14 Data folder + export, and a phase line), `README.md` if it lists storage paths
- Test: everything

- [ ] **Step 1:** Run every suite: obd_core, serial_ffi, app behavioural (all test files, including the new ones), `flutter test --tags shots` (all shot files), `flutter test --tags perf`. Expected: all pass, analyzer clean.
- [ ] **Step 2:** `flutter build linux --release`, launch under Xvfb, and check that `~/Documents/Revline/debug/revline-*.log` exists and holds the header, `start`, `first frame` and `— session end —` after closing.
- [ ] **Step 3:** Check Settings → Licences in a widget test or screenshot shows `logging` and `archive`.
- [ ] **Step 4:** Commit — "Revline 0.1.10: debug log, Revline data folder, export everything". Ask Warwick before pushing `feature/debug-log`, then push with `-c push.negotiate=true`.
- [ ] **Step 5:** After Warwick merges, the APK and the Windows / macOS builds come from CI (Actions → Builds). Refresh the EFI2000 project docs (`Revline-CHANGELOG.md`, `Revline-SPEC.md`, `Revline-PASSOVER.md`); the spec sheet and roadmap are noted as "not updated" if not touched.
