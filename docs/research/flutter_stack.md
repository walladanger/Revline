# EFI2000 - Flutter stack research (verified 2026-11-19)

Scope: one Flutter codebase for Android + iOS + Windows/macOS/Linux that talks to
ELM327-family OBD2 adapters (BLE, Bluetooth Classic SPP, WiFi), to standalone ECUs
(Speeduino / rusEFI) over USB serial, and pairs phone <-> desktop over the LAN
(local-first, no cloud).

Method: every version below was read from its pub.dev page (WebFetch) or from
official Flutter/Dart/Apple/Android docs during this session. pub.dev shows
"published N days ago" relative to when its page was rendered/cached; the cached
pages were roughly mid-October to mid-November 2026, so treat "N days ago" as
approximate. Re-run `flutter pub outdated` right after `flutter create` to pick up
patch releases.

---------------------------------------------------------------------------------

## 0. TL;DR recommendations

| Concern | Pick | Version | Why |
|---|---|---|---|
| Flutter / Dart | Flutter stable | 3.50.0 / Dart 3.14.0 (2026-11-11) | current stable |
| BLE (all 5 platforms) | `universal_ble` | 3.3.0 | BSD-3, verified publisher (navideck.com), Android/iOS/macOS/Windows/Linux/Web, active |
| BT Classic SPP (Android) | `flutter_classic_bluetooth` | 1.7.0 | MIT, verified (almasum.dev), 160 pts, AGP 9 ready; also Win/mac/Linux classic |
| WiFi ELM327 | `dart:io` `Socket` | SDK | no package needed |
| USB serial (desktop) | `libserialport_plus` (fallback `flutter_libserialport`) | 1.0.6 (0.6.0) | build-hooks native build, verified publisher; FLS is popular but stale |
| USB serial (Android) | `usb_serial_next` (fallback `usb_serial` + patch) | 0.2.1 (0.5.2) | `usb_serial`'s JitPack dependency is broken |
| Permissions | `permission_handler` | 13.0.2 | has Android 17 `accessLocalNetwork`, BT scan/connect |
| mDNS | `bonsoir` | 7.1.6 | only one with register+discover on all 5 platforms |
| WS server (desktop) | `shelf` + `shelf_router` + `shelf_web_socket` | 1.4.3 / 1.1.4 / 3.0.0 | official tools.dart.dev packages |
| WS client (phone) | `web_socket_channel` | 3.0.3 | official |
| QR show / scan | `qr_flutter` / `mobile_scanner` | 4.1.0 / 7.5.0 | scanner has no Windows/Linux - fine: desktop shows, phone scans |
| Architecture | Official MVVM: `ChangeNotifier` VMs + repositories + services, Command + Result, `provider` for DI | provider 6.1.5+1 | that is literally what docs.flutter.dev recommends |
| Navigation | `go_router` | 18.1.4 | "feature-complete", bug-fix-only - still the recommended choice |
| Gauges | custom `CustomPainter` | - | 60/120 fps, zero license risk |
| History charts | `fl_chart` | 1.3.0 | MIT, all platforms; set `duration: Duration.zero` |
| KV settings | `shared_preferences` | 2.5.6 | use `SharedPreferencesAsync` / `WithCache` |
| DB | `drift` + `drift_flutter` | 2.35.4 / 0.3.1 | all 6 platforms; sqflite has no Win/Linux |
| Files / export | `path_provider`, `csv`, `share_plus`, `file_selector` | 2.1.6 / 8.0.0 / 13.3.1 / 1.1.0 | |
| Reminders | `flutter_local_notifications` + `timezone` + `flutter_timezone` | 22.3.3 / 0.11.2 / 5.1.1 | |

---------------------------------------------------------------------------------

## 1. Flutter + Dart SDK (item 10)

### Current releases (from storage.googleapis.com/flutter_infra_release/releases/releases_linux.json)

| Version | Dart | Released |
|---|---|---|
| **3.50.0 (current stable)** | **3.14.0** | 2026-11-11 |
| 3.47.9 | 3.13.7 | 2026-10-29 |
| 3.47.8 | 3.13.7 | 2026-10-23 |
| 3.47.7 | 3.13.5 | 2026-10-08 |

Release history this year: 3.41 (Feb 2026), 3.44 (Google I/O, May 2026, Dart 3.12),
3.47 (Aug 2026), 3.50 (Nov 2026). Stable archive for Linux:
`stable/linux/flutter_linux_3.50.0-stable.tar.xz`.

### Supported deployment targets (docs.flutter.dev/reference/supported-platforms, Flutter 3.50)

| Platform | Supported | Unsupported |
|---|---|---|
| Android | API 24 - 37 (min = Android 7.0) | 23 and earlier |
| iOS | 15 - 27 | 14 and earlier |
| macOS | 12 Monterey - 27 | 11 and earlier; macOS 26 Tahoe is last for Intel, 27 needs Apple Silicon |
| Windows | 10, 11 (x64, Arm64) | 8 and earlier |
| Debian | 10 - 13 | |
| Ubuntu | 20.04 - 24.04 LTS | non-LTS |

Android Gradle defaults on the stable branch (`FlutterExtension.kt`):
`compileSdkVersion = 36`, `targetSdkVersion = 36`, `minSdkVersion = 24`,
`ndkVersion = "28.2.13676358"`.

### Changes in 3.50 / Dart 3.14 that matter for this project

- **Material/Cupertino split**: built-in `package:flutter/material.dart` is deprecated
  (not removed) in favour of `package:material_ui` (1.11.1, flutter.dev) and
  `package:cupertino_ui`. `flutter create` now generates `package:material_ui`
  imports. Migration: `dart fix --apply --code=migrate_design_widgets`. Third-party
  packages that still import `flutter/material.dart` can be bridged with
  `MaterialUiCompatibilityBridge` (apply via `MaterialApp.builder`). Syncfusion
  already depends on `material_ui ^1.7.0`.
- **CocoaPods stops accepting updates (deadline Dec 2026)**; Flutter 3.50 warns when
  Swift Package Manager is disabled. Plan on SwiftPM for iOS/macOS. Note
  `permission_handler` under SwiftPM enables iOS permissions by reading Info.plist
  keys rather than Podfile macros (clear DerivedData after changes).
- **Android**: release notes raise the minimum AGP to 9.1.1 (PR "Raise Minimum
  Version to AGP 9.1.1"; templates/engine at AGP 9.3.1, CI on Gradle 9.5.0 and JDK
  25). Plugins must use AGP built-in Kotlin; manually applying KGP fails on AGP 10.
  This is why older plugins (e.g. `flutter_bluetooth_serial`) break.
- **FFIgen (Apple) and JNIgen (Android) are now stable** - you can call Android
  `BluetoothSocket`/`UsbManager` straight from Dart if a plugin goes stale. Pigeon
  now uses them internally.
- **Build hooks ("native assets") stable since Flutter 3.38 / Dart 3.10** - used by
  `sqlite3` 3.x and `libserialport_plus` to compile/download native code at build
  time. Native-assets minimum iOS bumped from 13 to 15.
- Desktop multi-window API: `RegularWindow*` renamed `Window*`, `sizedToContent` ->
  `shrinkWrap` (still evolving; avoid depending on it for v1).
- Dart 3.14: `dart migrate` (upgrade language version), faster analysis server.

---------------------------------------------------------------------------------

## 2. BLE (item 1)

### Package comparison

| | universal_ble | flutter_blue_plus | flutter_reactive_ble |
|---|---|---|---|
| Latest | **3.3.0** (~8 days before page cache) | 2.3.15 (~13 days) | 5.6.0 (~56 days) |
| Publisher | navideck.com (verified) | jamcorder.com (verified) | meethue.com (verified) |
| License | **BSD-3-Clause** | **"FlutterBluePlus License" v1.6 - commercial use requires a paid license** | BSD-3-Clause |
| Android / iOS | yes / yes | yes / yes | yes / yes |
| macOS | yes | yes | no |
| Windows | yes (WinRT) | via endorsed `flutter_blue_plus_winrt` 0.0.20 (unverified uploader, community) | no |
| Linux | yes (BlueZ) | yes (`flutter_blue_plus_linux`) | no |
| Web | yes | yes | no |
| Likes / points | 164 / 160 | ~1.27k / 140 | 651 / 140 |

**flutter_blue_plus license gotcha**: pub.dev shows license "unknown". The license
text (v1.6, (c) 2026) says "Any use of FlutterBluePlus by or for a for-profit company
or corporation" needs a Commercial License, including "commercial use by
individuals" and even "development, testing, or evaluation by a for-profit
organization". Free for personal, registered non-profits and accredited education.
Tiers by employee count (Inventor/solo, Starter 0-9, ... Global 1000+), prices on
their portal. The project "originated under the BSD-3 license" and some portions
remain BSD-3. If EFI2000 might ever be sold, FBP is a liability.

**flutter_reactive_ble** is solid but mobile-only - disqualified by the desktop
requirement.

**Recommendation: `universal_ble: ^3.3.0`.**

### universal_ble facts that matter

- Write: `characteristic.write(bytes, withResponse: false)` (default is with response).
- Notify: `await characteristic.notifications.subscribe()` (also `.indications`).
- `requestMtu(n)` is best effort: Android <= 13 allows one request per connection up
  to 517; Android 14+ ignores later requests (system already negotiates 517);
  Windows: OS-controlled, query only; Linux: auto-negotiated by BlueZ, not
  controllable; iOS/macOS: automatic.
- `discoverServices()` caches; iOS/macOS fail discovery that exceeds 10 s; Android
  has a `clearGattCache` option (useful for cheap clones that change GATT tables).
- Command queue: `QueueType.auto` (default since 3.0) = per-device queue on
  Android/Web/Linux, parallel elsewhere. Don't use `QueueType.none`.
- 3.0 breaking changes: device IDs lowercase everywhere except web;
  `onConnectionChange`/`onValueChange` take single event objects.
- Pairing: Android/Windows/Linux can pair directly; Apple pairs implicitly on first
  encrypted characteristic access.
- Windows: no `autoConnect`, no `readRssi`. Linux: no `autoConnect`, `readRssi` WIP.
- Permissions: `requestPermissions(withAndroidFineLocation: false)`; `startScan()`
  requests automatically; throws `UniversalBleException` on denial.

Setup:
- Android manifest: `BLUETOOTH_SCAN` with `android:usesPermissionFlags="neverForLocation"`,
  `BLUETOOTH_CONNECT`, `ACCESS_FINE_LOCATION maxSdkVersion=30`,
  `ACCESS_COARSE_LOCATION maxSdkVersion=28`, `BLUETOOTH`/`BLUETOOTH_ADMIN maxSdkVersion=30`.
- iOS Info.plist: `NSBluetoothAlwaysUsageDescription`; for background add
  `UIBackgroundModes` -> `bluetooth-central` (state restoration on by default; set
  `UniversalBleCentralStateRestoration`=NO to disable restoration but keep the mode).
- macOS: `com.apple.security.device.bluetooth` = true in Debug + Release
  entitlements (else availability reports `unsupported`).
- Windows: declare `bluetooth` + `radios` capabilities when MSIX-packaging.
- Linux: BlueZ via D-Bus; snap needs the `bluez` plug.

### ELM327 BLE GATT layouts commonly seen

| Layout | Service | RX (notify) | TX (write) | Seen on |
|---|---|---|---|---|
| FFF0 split | `0000FFF0-0000-1000-8000-00805F9B34FB` | `FFF1` | `FFF2` (write + write-without-response) | **OBDLink CX (documented by OBDLink)**, most generic "BLE 4.0" ELM327 clones, many Vgate/Veepeak BLE units |
| FFE0 single-char (HM-10 / CC254x) | `0000FFE0-...` | `FFE1` | `FFE1` (same char, notify + write/wwr) | cheap clones |
| 18F0 | `000018F0-...` | `2AF0` | `2AF1` | vLinker MC+ (used in Home Assistant ESPHome BLE-ELM327 config) |
| Vgate 128-bit | `E7810A71-73AE-499D-8C15-FAA9AEF0C3F2` | `BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F` | same char (notify/indicate/read/write/wwr) | some Vgate firmware |

Additional services to ignore: `180A` Device Information (OBDLink CX puts STN
firmware in Firmware Revision string), `FEF5` (OBDLink internal use only).

**Correction to the brief**: OBDLink MX+ and LX are **not** BLE. OBDLink states the
CX "is the only device in the OBDLink product lineup to use Bluetooth Low Energy".
MX+ is Bluetooth Classic SPP and is MFi-certified (works on iOS via
ExternalAccessory); LX is Classic SPP (Android/Windows). vLinker FS / MS are the MFi
vLinkers; vLinker MC / MC+ are BLE.

**Robust adapter detection strategy** (also suggested in the SO thread on OBD BLE):
1. Try known UUID pairs in priority order: FFF0/FFF1/FFF2 -> FFE0/FFE1 -> 18F0/2AF0/2AF1 -> E7810A71/BEF8D6C9.
2. Fallback: walk all services, pick the first characteristic with NOTIFY (or INDICATE) as RX and the first with WRITE or WRITE_WITHOUT_RESPONSE as TX (may be the same char). Skip 1800/1801/180A/180F/FEF5.
3. Persist the chosen (service, rx, tx) per adapter ID so reconnects skip discovery.

**OBDLink CX specifics** (support article 43000746707):
- MTU up to 247; chunk writes to (MTU - overhead); adapter does **not** support queued (long) writes.
- Android default MTU 23; request 512 and read back in `onMtuChanged` (Android 14+ does 517 automatically).
- iOS negotiates automatically (article lists 135/158/185 for iOS 8/9/10; FBP docs say "typically 135 to 255"); use `maximumWriteValueLength(for: .withoutResponse)`; `maximumWriteValueLength(for: .withResponse)` can report 512 regardless.
- Push model: subscribe to FFF1 and buffer.
- **Bonding only allowed for the first 5 minutes after power-on**; legacy PIN 123456; link always encrypted; pairing is triggered by subscribing to FFF1 or writing FFF2.
- BLE 5.1, no Classic.

**ELM327 over BLE protocol notes** (independent of package):
- Commands are ASCII ending in CR (`\r`); always wait for the `>` prompt before sending the next command (any byte received mid-command aborts the ELM327's current operation).
- Responses arrive in notification chunks of up to (MTU - 3) bytes, often split mid-line - accumulate into a buffer and split on `>`.
- Init: `ATZ`, `ATE0` (echo off), `ATL0` (no LF), `ATS0` (no spaces), `ATH1` (headers, optional), `ATSP0` (auto protocol), `ATAT1`/`ATST` timing.
- ELM commands are < 20 bytes, so MTU rarely matters for TX; it matters for RX throughput (multi-frame / monitor modes).
- Prefer write-with-response when the char supports both (natural flow control); some FFE1 clones only expose write-without-response.

### iOS background BLE

- Requires `bluetooth-central` background mode. With it, notifications from a connected adapter keep delivering while the app is backgrounded; the app gets short execution windows per event.
- State restoration lets iOS relaunch a killed app for BLE events; woken apps get roughly 10 s to work (FBP docs). universal_ble supports restoration on iOS.
- Local-network access from the background is denied if the Local Network privilege is still undetermined (see section 4) - so ask in the foreground.
- App Review expects a justification for the background mode (live logging/trip recording qualifies).

Android background: BLE keeps working with a foreground service; on Android 14+ the
service needs `foregroundServiceType="connectedDevice"` plus
`FOREGROUND_SERVICE_CONNECTED_DEVICE`. (FBP docs point to `flutter_foreground_task`
or `workmanager`; versions not verified in this session.)

---------------------------------------------------------------------------------

## 3. Bluetooth Classic SPP on Android (item 2)

### Candidates (all checked on pub.dev)

| Package | Latest | Published | Platforms | Publisher | Pts / likes | Verdict |
|---|---|---|---|---|---|---|
| `flutter_bluetooth_serial` | 0.4.0 | Aug 17 2021 | Android | 3daysapp.com.br | 130 / 377 | **abandoned**, no AGP 8/9 namespace, don't use |
| **`flutter_classic_bluetooth`** | **1.7.0** | Oct 4 2026 (21 releases since Apr 2026) | Android, iOS(MFi), Win, mac, Linux | **almasum.dev (verified)** | **160** / 55 | **pick** |
| `bluetooth_serial_next` | 0.1.0 | ~weeks ago | Android only (API 21+) | unverified | 160 / 0 | promising "maintained successor" to flutter_bluetooth_serial, shares `serial_port_core` interface with `usb_serial_next`; too new |
| `flutter_spp_bluetooth_serial` | 0.1.7 | ~2 days | Android | unverified | 130 / 2 | republished fork |
| `flutter_bluetooth_serial_plus` | 0.5.7 | ~3 weeks | Android (+ Zebra printers on iOS) | unverified | 140 / 6 | printer-oriented fork |
| `flutter_bluetooth_classic_serial` | 1.3.2 | ~13 months | Android/iOS/desktop | unverified | 130 / 6 | stale |
| `bluetooth_classic` | 0.0.4 | Jun 12 2025 | Android | matteogassend.com | 145 / 27 | stale, minimal |
| `flutter_bluetooth_serial_ble` | 0.5.0 | ~3 years | Android | unverified | 130 / 21 | stale |

### flutter_classic_bluetooth 1.7.0 details

- Requires Flutter 3.44+ / Dart 3.12 (1.4.0 moved to AGP built-in Kotlin to fix AGP 9 builds). Older Flutter resolves to 1.3.0.
- Connect by MAC + service UUID (defaults to SPP `00001101-0000-1000-8000-00805F9B34FB`), secure/insecure, optional timeout, multiple simultaneous connections.
- Discovery, bonded devices, pair/unpair on Android/Windows/macOS/Linux; server mode (not iOS).
- `BtcReconnectingConnection` with `waitConnected({timeout})` (1.7.0); `lengthFrames()` splitter (1.5.0) - for ELM327 you'll write a `>`-delimited splitter yourself.
- Ships `checkPermissions` / `requestPermissions`; manifest declares `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_CONNECT`, `BLUETOOTH_ADVERTISE`.
- 1.3.0 desktop write fixes were "not tested on real hardware" per changelog - treat desktop classic as beta.
- iOS: only MFi accessories through ExternalAccessory; `uuid` is treated as the MFi protocol string; needs `UISupportedExternalAccessoryProtocols` in Info.plist.

Fallback plan if it goes stale: ~200 lines of Kotlin (`BluetoothAdapter`,
`createInsecureRfcommSocketToServiceRecord(SPP_UUID)`, input-stream reader thread)
via Pigeon, or call the Android APIs directly with JNIgen (stable in 3.50).

### Android 12+ permission matrix (Classic + BLE)

| Android | Needed |
|---|---|
| 12+ (API 31+) | `BLUETOOTH_CONNECT` (bonded list, connect) and `BLUETOOTH_SCAN` (discovery; add `neverForLocation` if you don't derive location) - runtime "Nearby devices" group |
| 6 - 11 | `BLUETOOTH`, `BLUETOOTH_ADMIN` (maxSdk 30) + `ACCESS_FINE_LOCATION` (maxSdk 30), location services toggle ON for discovery |
| 13+ | `POST_NOTIFICATIONS` for reminders (separate) |
| 17 (target 37+) | `ACCESS_LOCAL_NETWORK` for WiFi/LAN (same "Nearby devices" group - if BT was granted, user is not re-prompted) |

`permission_handler` 13.0.2 constants: `Permission.bluetoothScan`,
`Permission.bluetoothConnect`, `Permission.bluetoothAdvertise`, `Permission.bluetooth`,
`Permission.locationWhenInUse`, `Permission.notification`,
`Permission.scheduleExactAlarm`, `Permission.nearbyWifiDevices`,
`Permission.accessLocalNetwork` (added 13.0.0, which also bumped Android
compileSdk to 37). Platforms: Android, iOS, Windows, web only - guard calls on
macOS/Linux.

Tip: if the user has only ever *paired* the adapter in system settings, you only
need `BLUETOOTH_CONNECT` (list bonded devices, connect) - skip scanning entirely.

### iOS cannot use classic SPP ELM327 adapters - confirmed

- iOS exposes Bluetooth Classic only to MFi-certified accessories via ExternalAccessory (confirmed by flutter_classic_bluetooth docs: "iOS supports only MFi-certified accessories"; discovery/pairing unavailable).
- carscanner.info: "Classic Bluetooth ... works with Android only"; iOS supports BLE, WiFi and MFi (OBDLink MX+, vLinker FS named as MFi).
- MFi accessories additionally require the app's protocol strings to be declared and the accessory maker to register the app with Apple for App Store distribution.
- => iOS must use BLE (OBDLink CX, vLinker MC/MC+, iCar Pro BLE...) or WiFi adapters. MFi (MX+, vLinker FS) is possible later via flutter_classic_bluetooth's ExternalAccessory path.

### Desktop note

On desktop, a paired SPP adapter already appears as a serial device: Windows
"Standard Serial over Bluetooth link (COMx)", macOS `/dev/cu.<name>`, Linux
`/dev/rfcomm0` after `rfcomm bind`. So the desktop app can reach Classic ELM327s
through the same libserialport path used for USB ECUs, without a BT-classic plugin.

---------------------------------------------------------------------------------

## 4. WiFi ELM327 (item 3)

- Plain `dart:io`: `await Socket.connect('192.168.0.10', 35000, timeout: Duration(seconds: 5))`, `socket.setOption(SocketOption.tcpNoDelay, true)`, accumulate bytes until `>`. 192.168.0.10:35000 is the most common clone default; make host/port user-editable.
- No package needed on any platform.

### iOS / macOS - Local Network privacy (Apple TN3179, rev. 2026-10-06)

- Introduced iOS 14, **macOS 15**. Making an outgoing TCP connection to a local-network address (an address on a broadcast-capable interface: Wi-Fi/Ethernet) requires Local Network access - this applies to BSD sockets, i.e. Dart's `Socket`.
- Add `NSLocalNetworkUsageDescription` to Info.plist (iOS app and macOS app).
- Listening/accepting incoming TCP does NOT require access (relevant for the desktop WS server), but Bonjour register/browse/resolve DOES (all Bonjour ops), and resolving `.local` names does.
- List Bonjour types in `NSBonjourServices` (e.g. `_efi2000._tcp`).
- iOS multicast entitlement `com.apple.developer.networking.multicast` (Apple-approved request) is needed for raw UDP multicast/broadcast - NOT needed for normal Bonjour via the system APIs with listed service types (bonsoir), and never needed on macOS. So avoid `multicast_dns` (raw multicast) on iOS.
- When the alert is shown the first operation may be denied immediately before the user answers -> add retry logic around the first `Socket.connect`.
- If the app is backgrounded while the privilege is undetermined, iOS silently denies (no prompt, not recorded).
- No API to query/request the permission; best effort trigger = connect a UDP socket to a link-local address, or just do a Bonjour browse during onboarding.
- Simulator doesn't implement local network privacy - test on device.
- macOS identifies the app by code signature; ad-hoc/unsigned debug builds can confuse it - sign with an Apple identity. Reset via System Settings list "-" button (macOS 27.2+).
- macOS sandbox entitlements: `com.apple.security.network.client` (outgoing) and `com.apple.security.network.server` (desktop WS server).

### Android

- **Android 17 local network protection**: for apps targeting API 37+, outgoing AND incoming TCP, all UDP, and mDNS to local addresses require the runtime permission `ACCESS_LOCAL_NETWORK` (Nearby devices group). Blocked TCP connects typically time out; Dart throws `SocketException`. Flutter's official page (docs.flutter.dev/platform-integration/android/local-network-permission) says to call `Permission.accessLocalNetwork.request()` before opening a Dart socket. Flutter 3.50's default `targetSdkVersion` is still 36, so this only bites when you raise targetSdk to 37 - but Play will eventually require it, so build the permission flow now. Android 16's `RESTRICT_LOCAL_NETWORK`/`NEARBY_WIFI_DEVICES` opt-in is deprecated.
- **WiFi without internet**: when the phone joins the adapter's AP (no internet), Android may route sockets over mobile data. Fix = bind the process to the WiFi network (`ConnectivityManager.bindProcessToNetwork`). `wifi_iot` 0.4.0 (bhikadia.com, Sep 5 2026) exposes `WiFiForIoTPlugin.forceWifiUsage(true)` on Android; or write a 20-line platform method. iOS generally keeps traffic for the local subnet on WiFi.
- Manifest: `INTERNET` (and `ACCESS_NETWORK_STATE` if you check connectivity).

---------------------------------------------------------------------------------

## 5. USB serial - Speeduino / rusEFI (item 4)

### Desktop (Windows / macOS / Linux)

| Package | Latest | Published | Publisher | Pts / likes | Notes |
|---|---|---|---|---|---|
| `flutter_libserialport` | 0.6.0 | Aug 1 2025 | unverified (jpnurmi) | 150 / 207 | builds libserialport via CMake for Android/Linux/macOS/Windows; open issues: Android CMake/termiox build failures on newer Gradle (#81, #84, #88), macOS deployment target (#79), Windows build/error 22 (#44, #90), ARM termiox (#89) |
| `libserialport` (Dart FFI bindings) | 0.3.0+1 | ~4 years | unverified | 160 / 77 | LGPL-3.0; needs the native lib shipped separately (that is what flutter_libserialport does) |
| **`libserialport_plus`** | **1.0.6** | ~days | **jkob.cc (verified)** | 150 / 3 | Dart **build hook** + `native_toolchain_c` compiles bundled libserialport; ffigen bindings; Windows/Linux/macOS/Android; `SerialPort.getAvailablePorts()`, `SerialPortConfig`, `SerialPortReader(port).stream` reads on a background isolate |

Recommendation: start with `libserialport_plus` (modern build-hook pipeline, no
CMake plugin glue, active). Keep `flutter_libserialport` as a drop-in fallback -
both wrap the same C library, so wrap either behind your own `SerialTransport`
interface.

Gotchas:
- **License**: the sigrok libserialport C library is **LGPL-3.0+** even though both Dart wrappers are MIT. Shipping it in a closed-source app is fine with dynamic linking + notice + ability to replace the library; check what link mode the build hook produces before a commercial release.
- Build hooks need a C toolchain on the build machine: MSVC (Windows), Xcode clang (macOS), clang/gcc (Linux), NDK (Android).
- macOS sandbox: add `com.apple.security.device.serial` to both entitlements files.
- Linux: user must be in `dialout` (Debian/Ubuntu) or `uucp` (Arch) to open `/dev/ttyACM*`/`/dev/ttyUSB*`; ModemManager may probe new CDC-ACM devices and confuse an ECU - document a udev rule `ENV{ID_MM_DEVICE_IGNORE}="1"`.
- Windows: CH340 clones need the WCH driver; native Arduino Mega (16U2) / STM32 CDC-ACM work out of the box.
- Device facts: rusEFI = STM32 native USB CDC-ACM (baud ignored); Speeduino on Mega2560 = 16U2 CDC-ACM or CH340 clone at 115200.

### Android (USB OTG)

| Package | Latest | Published | Publisher | Pts / likes | Notes |
|---|---|---|---|---|---|
| `usb_serial` | 0.5.2 | Jul 12 2024 | bessems.dev (verified) | 150 / 194 | FTDI, CDC, CP210x, PL2303, CH34x via felHR85 UsbSerial from **JitPack** - `com.github.felHR85:UsbSerial:6.1.0` fails to resolve (Qiita, 2024-10-26); workaround = patch pub-cache to 6.0.6 |
| **`usb_serial_next`** | **0.2.1** | ~4 days | unverified | 160 / 0 | "maintained successor" to usb_serial; bundles usb-serial-for-android 3.11.0 drivers (MIT): CDC-ACM (incl. CH343/CH9102), FTDI family, CP210x, CH340/CH341A, PL2303 incl. HXN; DTR/RTS, attach/detach events, `lines()`; no JitPack; Flutter 3.27+, minSdk 21; author tested only ESP32-S3 on one phone |

Recommendation: `usb_serial_next` (pair with `bluetooth_serial_next` if you want one
`serial_port_core.SerialPort` interface for USB + SPP on Android). Mitigate the
single-maintainer risk by vendoring (path dependency) if it stalls. libserialport
on Android is not a substitute: raw `/dev/tty*` access needs root; OTG requires
the `UsbManager` permission flow these plugins implement.

Android setup: optional `USB_DEVICE_ATTACHED` intent-filter + `res/xml/device_filter.xml`
(VID/PID list) to auto-launch on plug-in; always request USB permission before open.

---------------------------------------------------------------------------------

## 6. Phone <-> desktop LAN pairing (item 5)

### Discovery

| Package | Latest | Publisher | Platforms | Register + discover | Notes |
|---|---|---|---|---|---|
| **`bonsoir`** | **7.1.6** | skyost.eu (verified) | Android, iOS, macOS, **Windows, Linux** | yes / yes | Android NSD + Apple Bonjour; Linux via Avahi over D-Bus (`avahi-daemon` must run); results may be IPv4/IPv6/link-local `fe80::` - classify and bracket IPv6 when building URIs; prefer `hostAddresses` over `.local` hostname |
| `nsd` | 5.0.1 | haberey.com (verified) | Android, iOS, macOS, Windows (10 1903+) | yes / yes | **no Linux**; service names validated to RFC 6335 (<=15 chars) |
| `multicast_dns` | 0.3.3+1 | flutter.dev | all | **query only** | raw multicast -> needs Apple multicast entitlement on iOS; can fight the OS responder on 5353 |

Pick `bonsoir`. Service type e.g. `_efi2000._tcp`, TXT records: device name,
protocol version, cert/pubkey fingerprint.

### WebSocket server on desktop

Options:
1. `dart:io` only: `HttpServer.bind(InternetAddress.anyIPv4, port)` + `WebSocketTransformer.upgrade(request)` - zero deps.
2. **`shelf` 1.4.3** (tools.dart.dev, Oct 16 2026) + **`shelf_router` 1.1.4** (Apache-2.0, May 2023 - stable/finished) + **`shelf_web_socket` 3.0.0** (Jan 30 2025; `webSocketHandler((webSocket, protocol) {...})`; deps shelf ^1.1.0, web_socket_channel >=2 <4).

Recommendation: shelf stack - gives you `/ws` plus plain HTTP endpoints (`/info`,
`/pair`, log download) with middleware; all pure Dart so the same server code is
unit-testable on the VM.

Client (phone): **`web_socket_channel` 3.0.3** (tools.dart.dev, all platforms incl.
web); `final ch = WebSocketChannel.connect(uri); await ch.ready;`.

### QR pairing

- Desktop shows QR: **`qr_flutter` 4.1.0** (theyakka.com, BSD-3; last release May 14 2023 - pure Dart, still works; pin the release).
- Phone scans: **`mobile_scanner` 7.5.0** (steenbakker.dev, BSD-3; Android/iOS/macOS/web, **not Windows/Linux**). Android: bundled ML Kit adds ~3-10 MB; unbundled (`dev.steenbakker.mobile_scanner.useUnbundled=true` in gradle.properties) ~600 KB but downloads via Play Services. iOS/macOS use AVFoundation + Vision. Needs `NSCameraUsageDescription`.
- Desktop LAN IP for the QR payload: `NetworkInterface.list()` (dart:io) or `network_info_plus` 8.2.2 (fluttercommunity.dev). Getting the SSID on iOS needs location permission + wifi-info entitlement - don't depend on it.

Suggested pairing flow: desktop generates a one-time token + its TLS/public-key
fingerprint, QR = `efi2000://pair?h=192.168.1.20,fe80::..&p=47800&t=<token>&fp=<sha256>`;
phone connects `ws://h:p/ws`, presents token, both persist a long-term shared secret;
later reconnects use bonsoir discovery + the stored secret (HMAC challenge). Keep
everything on the LAN.

Platform permissions for pairing:
- iOS: `NSLocalNetworkUsageDescription`, `NSBonjourServices` = [`_efi2000._tcp`], `NSCameraUsageDescription`.
- macOS: entitlements `com.apple.security.network.server` + `.client`; Local Network prompt on macOS 15+ for Bonjour.
- Android: `INTERNET`, `CHANGE_WIFI_MULTICAST_STATE` (NSD), camera, plus `ACCESS_LOCAL_NETWORK` when targeting 37 (incoming connections also gated).
- Windows: first `bind` on 0.0.0.0 triggers the Defender Firewall prompt - allow on Private networks; document it.
- Linux: avahi-daemon running; firewall (ufw) may block the port.

---------------------------------------------------------------------------------

## 7. State management & architecture (item 6)

### What docs.flutter.dev/app-architecture recommends (Flutter 3.50 docs)

| Recommendation | Level |
|---|---|
| Clearly separated data and UI layers | Strongly recommend |
| Repository pattern in data layer ("Repository classes and Service classes") | Strongly recommend |
| MVVM - ViewModels + Views in UI layer | Strongly recommend |
| `ChangeNotifier`s / `Listenable`s for widget updates | Conditional |
| No logic in widgets | Strongly recommend |
| Domain layer / use-cases | Conditional (only large apps) |
| Unidirectional data flow | Strongly recommend |
| **Commands** for user-interaction events | Recommend |
| Immutable data models | Strongly recommend |
| freezed / built_value for models | Recommend (warns about codegen build time) |
| Separate API vs domain models | Conditional |
| Dependency injection | Strongly recommend - **`provider`** named |
| `go_router` for navigation | Recommend ("preferred way to write 90% of Flutter applications") |
| Abstract repository classes | Strongly recommend |
| Test layers separately and together, use fakes | Strongly recommend |

Riverpod and Bloc are not mentioned (only a link to "other popular options").

Command pattern (design-patterns/command): `Command<T>` extends `ChangeNotifier`
with `running`, `error`, `completed`, `result` (`Result<T>?`), `clearResult()`;
subclasses `Command0<T>` (no arg) and `Command1<T, A>`; ignores re-entry while
running; actions are `Future<Result<T>> Function()`. Ready-made alternative named:
`command_it`.

Result pattern (design-patterns/result): `sealed class Result<T>` with
`final class Ok<T>(value)` and `final class Error<T>(Exception error)`, factories
`Result.ok` / `Result.error`; services wrap exceptions, repositories pass through,
view models `switch` exhaustively. Named alternatives: `result_dart`,
`result_type`, `multiple_result`.

Package status:
- `provider` 6.1.5+1 (dash-overflow.net, MIT, ~15 months old, 11k likes) - stable, used for DI per docs.
- `flutter_riverpod` 3.5.0 (dash-overflow.net, MIT, ~12 days old, 2.9k likes) - healthy alternative; idiomatic 3.x uses `@riverpod` codegen.
- `go_router` 18.1.4 (flutter.dev) - "This package is considered feature-complete"; focus on bug fixes/stability.

### Recommendation for EFI2000

Follow the official layering with `provider` + `ChangeNotifier` ViewModels +
hand-rolled `Command`/`Result` (copy the ~80 lines from the Compass app - no
codegen, no extra deps). Shape:

- **Services** (stateless I/O): `BleTransport`, `SppTransport`, `WifiTransport`, `UsbSerialTransport`, `PairingServer`/`PairingClient`, `NotificationService`. All implement a common `ByteTransport { Stream<Uint8List> input; Future<void> write(Uint8List); Future<void> close(); }`.
- **Protocol layer** (pure Dart package, VM-testable): `Elm327Session` (command queue, `>` framing, init), `ObdDecoder` (PIDs/DTCs), `SpeeduinoProtocol`, `RusefiTsProtocol`.
- **Repositories**: `AdapterRepository`, `LiveDataRepository`, `DtcRepository`, `LogRepository` (drift), `MaintenanceRepository`, `SettingsRepository`.
- **ViewModels**: one per screen, expose Commands (`connect`, `readDtcs`, `clearDtcs`, `startLog`).
- **High-rate telemetry**: don't push 20-50 Hz samples through screen-level `notifyListeners()`; expose per-channel `ValueListenable<double>` / streams from `LiveDataRepository` and bind gauges directly (`CustomPainter(repaint: listenable)`), so only the gauge repaints.

---------------------------------------------------------------------------------

## 8. Charts & gauges (item 7)

| Option | Version | License | Verdict |
|---|---|---|---|
| **Custom `CustomPainter`** | - | yours | **Use for live gauges** |
| `fl_chart` | 1.3.0 (flchart.dev, Oct 21 2026; MIT; all 6 platforms; 7.2k likes) | MIT | **Use for history/scope charts** |
| `gauge_indicator` | 0.6.0 (klyta.it, ~5 months; MIT; all platforms) | MIT | OK as a quick radial gauge if time-boxed |
| `syncfusion_flutter_gauges` | 35.2.12 (syncfusion.com; all platforms) | **commercial** | avoid unless you qualify and accept terms |

Syncfusion license: pub.dev license "unknown"; requires a commercial license or the
free Community License, which requires < USD 1M annual gross revenue, <= 5
developers and <= 10 total employees, never more than USD 3M outside capital, not a
taxpayer-funded government body; license terminates when you stop qualifying.
Feature-rich (radial/linear, needle/marker/range pointers, ranges, annotations,
animation) but the license is a trap for a product you may sell.

60 fps live gauge recipe:
- One `RepaintBoundary` per gauge; `CustomPaint(painter: GaugePainter(value: listenable), ...)` with `super(repaint: listenable)` - repaints without rebuilding widgets.
- Split static and dynamic layers: draw dial/ticks/labels in a separate painter (or cache to a `ui.Picture`) that never repaints; only the needle/arc painter repaints.
- OBD data arrives at ~5-20 Hz (ELM327) or up to ~50 Hz (Speeduino/rusEFI). Animate the needle at display rate with a `Ticker`/`AnimationController` interpolating toward the latest sample (critically-damped spring or exponential smoothing) - smooth at 60/120 Hz without extra data.
- Pre-build `TextPainter`s for labels; avoid allocating `Paint`/`Path` per frame; `shouldRepaint` compares only the value.
- History charts with fl_chart: ring buffer of ~300-1000 points per series, `duration: Duration.zero` (fl_chart docs: "If you want to disable the animations, you can set Duration.zero"), update at <= 10-15 Hz; for a 50 Hz multi-channel scope/log viewer write a custom painter with min/max decimation per pixel column.

---------------------------------------------------------------------------------

## 9. Persistence & export (item 8)

| Package | Version | Publisher | Platforms | Notes |
|---|---|---|---|---|
| `shared_preferences` | 2.5.6 | flutter.dev | all (Android 24+, iOS 13+, macOS 10.15+) | Use `SharedPreferencesAsync` or `SharedPreferencesWithCache`; legacy `SharedPreferences` "will be deprecated in the future" |
| **`drift`** | **2.35.4** | simonbinder.eu | Android, iOS, macOS, Windows, Linux, web | type-safe SQL, streams, migrations |
| `drift_flutter` | 0.3.1 | simonbinder.eu | all | `driftDatabase(name: ...)`; `DriftNativeOptions(shareAcrossIsolates: true)` for background isolates; default file `<name>.sqlite` in documents dir, override `databasePath` |
| `drift_dev` (dev) | 2.35.3 | | | codegen |
| `build_runner` (dev) | 2.16.2 | | | |
| `sqlite3` (transitive) | 3.9.1 | | | 3.x uses **build hooks**: downloads prebuilt SQLite from **GitHub releases** at build time (honours proxy env vars; `url_pattern` user-define for a mirror; `source: source` to compile, `source: system` to use OS lib). **Drop `sqlite3_flutter_libs`** - not needed since 3.0.0 |
| `sqflite` | 2.4.5 (tekartik.com, Oct 21 2026) | | Android, iOS, macOS only | Windows/Linux need `sqflite_common_ffi` - reason to prefer drift |
| `path_provider` | 2.1.6 | flutter.dev | Android, iOS, Linux, macOS, Windows | documents/support/downloads dirs supported on all |
| `csv` | 8.0.0 (Mar 19 2026, unverified uploader, MIT) | | all | **v8 API change**: `CsvCodec` -> `Csv`; no longer a `dart:convert` `Codec` (use `asCodec()`); usage `csv.encode(rows)` / `csv.decode(text)`; old `ListToCsvConverter` examples are outdated |
| `share_plus` | 13.3.1 | fluttercommunity.dev | all | API: `SharePlus.instance.share(ShareParams(files: [XFile(path)], text: ...))`; static `Share.shareXFiles` etc. deprecated; **Linux cannot share files** |
| `file_selector` | 1.1.0 (Nov 21 2025) | flutter.dev | all | `getSaveLocation` on Windows/macOS/Linux only (desktop "Save CSV as..."); macOS needs `com.apple.security.files.user-selected.read-write` |

Export strategy: mobile -> write CSV to temp/doc dir then `share_plus`; desktop ->
`file_selector.getSaveLocation` then write. Also stream logs phone -> desktop over
the paired WebSocket.

Storage split: `SharedPreferencesWithCache` for UI settings; drift for adapters,
vehicles, DTC history, maintenance items, log session index; raw high-rate logs as
append-only binary/CSV files with an index row in drift (avoid one SQL row per
sample at 50 Hz, or batch inserts in transactions).

---------------------------------------------------------------------------------

## 10. Local notifications for maintenance reminders (item 9)

- **`flutter_local_notifications` 22.3.3** (dexterx.dev, BSD-3, Oct 25 2026; prerelease 23.0.0-dev.5). Platforms: Android, iOS, macOS, Linux, Windows, web.
- Requires Flutter >= 3.38.1; Android `compileSdk` >= 35 and AGP >= 8.11.1 (fine on 3.50).
- **Core library desugaring is mandatory** (since v10): `coreLibraryDesugaringEnabled = true`, Java 17 compatibility, `coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")`.
- Scheduling: `zonedSchedule` with `TZDateTime` from **`timezone` 0.11.2** (labs.dart.dev, Oct 12 2026) - initialize the tz database; get the device zone with **`flutter_timezone` 5.1.1** (wolverinebeach.net).
- Android 13+: request `POST_NOTIFICATIONS` (`requestNotificationsPermission()`).
- Exact timing: `SCHEDULE_EXACT_ALARM` (user grants via `requestExactAlarmsPermission()`) or `USE_EXACT_ALARM` (Play policy review). Maintenance reminders don't need exact alarms - use inexact (`AndroidScheduleMode.inexactAllowWhileIdle`) and skip the permission.
- `RECEIVE_BOOT_COMPLETED` + receivers in `<application>` to survive reboot.
- Windows: `cancel` no-op and `getActiveNotifications` empty unless MSIX-packaged; `periodicallyShow` unsupported (throws).
- Mileage-based reminders: evaluate in-app when odometer/PID data arrives (or on desktop sync) and fire an immediate notification; date-based ones use `zonedSchedule`.

---------------------------------------------------------------------------------

## 11. Installing the Flutter SDK in a Linux container (report only - not attempted)

`git clone https://github.com/flutter/flutter.git -b stable` works (the documented
"manual install" route uses the release tarball
`https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.0-stable.tar.xz`,
which is equivalent and avoids a big git download).

What happens on first run of `flutter` (e.g. `flutter --version`):
1. `bin/internal/update_engine_version.sh` / `update_dart_sdk.sh` determine the engine version (stamp in `bin/cache/engine.stamp`; compared with `engine-dart-sdk.stamp`).
2. Downloads the Dart SDK with **curl** (required; script exits if missing) from
   `${FLUTTER_STORAGE_BASE_URL:-https://storage.googleapis.com}[/<realm>]/flutter_infra_release/flutter/<ENGINE_VERSION>/dart-sdk-linux-x64.zip`
   (`arm64`/`riscv64` variants) and unpacks with **unzip** (required) into `bin/cache/dart-sdk`.
3. Builds the `flutter_tools` snapshot, running `pub get` for `packages/flutter_tools` -> contacts **pub.dev** (or `PUB_HOSTED_URL`).
4. `flutter precache` / first build downloads engine artifacts (sky_engine, patched SDK, gen_snapshot, font-subset, Material fonts, linux-x64 desktop artifacts) from `https://storage.googleapis.com/flutter_infra_release/flutter/<engine-hash>/...`. CIPD artifacts default to `https://chrome-infra-packages.appspot.com/dl` (or `$FLUTTER_STORAGE_BASE_URL/flutter_infra_release/cipd`).

Hosts to allow-list:
- `github.com` (clone; also `flutter upgrade` / update checks via git)
- `storage.googleapis.com` (Dart SDK, engine artifacts, release archives; Android engine Maven repo - Flutter Gradle plugin `DEFAULT_MAVEN_HOST = "https://storage.googleapis.com"`, path `download.flutter.io`)
- `pub.dev` (packages; package archives may redirect to Google storage)
- `chrome-infra-packages.appspot.com` (occasional CIPD artifacts)
- For Android builds: `services.gradle.org` (Gradle wrapper), `dl.google.com` / `maven.google.com` (Google Maven, SDK manager), `repo.maven.apache.org` (Maven Central)
- For `sqlite3` 3.x build hook: GitHub release asset hosts (`github.com`, `objects.githubusercontent.com`/release-assets)
- Tool analytics goes to Google unless disabled: `flutter --disable-analytics` and `dart --disable-analytics` (or `flutter config --no-analytics`)

Overrides (mirrors / proxies): `FLUTTER_STORAGE_BASE_URL`, `PUB_HOSTED_URL`
(e.g. CFUG `https://storage.flutter-io.cn` / `https://pub.flutter-io.cn`). curl and
pub honour `HTTPS_PROXY`; **Gradle/Java do not** - set
`systemProp.https.proxyHost/Port` in `~/.gradle/gradle.properties` and import any
proxy CA into the JDK truststore (and system store via `update-ca-certificates`).

Container gotchas:
- Packages: `curl git unzip xz-utils zip libglu1-mesa`; for Linux desktop builds also `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev`; plus `libbluetooth`/BlueZ & `avahi-daemon` only matter at runtime.
- Running as root prints a warning; if the clone is owned by another UID, git's `safe.directory` check breaks version detection -> `git config --global --add safe.directory <flutter dir>`.
- Shallow clones (`--depth 1`) can lose tags and report a `0.0.0-unknown` version, which then fails `environment: flutter: ">=3.50.0"` constraints - use a full clone or the tarball.
- A container can build and test the pure-Dart protocol packages, Linux desktop and Android APKs (with Android SDK); iOS/macOS need a Mac; Windows needs Windows.

---------------------------------------------------------------------------------

## 12. Top gotchas (ranked)

1. **flutter_blue_plus is no longer free for commercial use** (FlutterBluePlus License v1.6, even dev/eval by for-profit) - use `universal_ble`.
2. **Syncfusion gauges are commercial** (community license < $1M revenue, <= 5 devs, <= 10 employees) - write your own `CustomPainter` gauges.
3. **iOS has no SPP**: classic ELM327 only works on Android (and desktop as a COM port). iOS = BLE/WiFi (or MFi like OBDLink MX+ / vLinker FS). OBDLink MX+ is not BLE; only OBDLink CX is.
4. **Local network permission everywhere**: iOS 14+/macOS 15+ (`NSLocalNetworkUsageDescription`, `NSBonjourServices`, first connect may fail -> retry); Android 17 when targetSdk >= 37 (`ACCESS_LOCAL_NETWORK` runtime permission, covers incoming connections and mDNS too; `permission_handler` 13 has `Permission.accessLocalNetwork`, which forces compileSdk 37).
5. **Android WiFi adapter without internet** -> bind process to WiFi (`wifi_iot.forceWifiUsage(true)`) or traffic may go to cellular.
6. **ELM327 BLE GATT varies by clone** (FFF0/FFF1/FFF2, FFE0/FFE1, 18F0/2AF0/2AF1, Vgate 128-bit) - discover by properties, cache per adapter; buffer notifications until `>`; never send before the prompt.
7. **OBDLink CX bonding window** is 5 min after power-on; MTU max 247; no queued writes.
8. **Old serial/BT plugins break on AGP 9** (Flutter 3.50 min AGP 9.1.1, built-in Kotlin required): `flutter_bluetooth_serial` dead; `usb_serial` JitPack dependency (`UsbSerial:6.1.0`) unresolvable -> `usb_serial_next`; `flutter_libserialport` has open Android/macOS build issues -> `libserialport_plus`.
9. **Build hooks download/compile native code at build time** (`sqlite3` from GitHub releases, `libserialport_plus` via C toolchain) - CI/offline builds need those hosts or a mirror/`source: system`.
10. **libserialport C library is LGPL-3.0+** despite MIT Dart wrappers.
11. **Material split**: new 3.50 apps import `package:material_ui`; third-party widgets still on `flutter/material.dart` may need `MaterialUiCompatibilityBridge`.
12. **CocoaPods sunset Dec 2026** - use SwiftPM; `permission_handler` then derives enabled iOS permissions from Info.plist keys.
13. **macOS sandbox entitlements**: bluetooth, serial (`com.apple.security.device.serial`), network client + server, user-selected files. Linux: `dialout` group, avahi-daemon, BlueZ.
14. `mobile_scanner` has no Windows/Linux; `share_plus` cannot share files on Linux; `permission_handler` has no macOS/Linux implementation; `flutter_local_notifications` on Windows needs MSIX for cancel/active list - guard all with platform checks.
15. `flutter_local_notifications` requires core library desugaring + Java 17 even if you never schedule.
16. Single-maintainer/new packages in the critical path (`flutter_classic_bluetooth`, `usb_serial_next`, `libserialport_plus`): hide each behind your own transport interface and be ready to vendor or replace with a JNIgen/Pigeon shim.

---------------------------------------------------------------------------------

## 13. Recommended pubspec.yaml dependencies

```yaml
name: efi2000
description: OBD2 / standalone-ECU scanner and tuner (local-first)
publish_to: none
version: 0.1.0+1

environment:
  sdk: ^3.14.0          # Dart shipped with Flutter 3.50.0
  flutter: ">=3.50.0"

dependencies:
  flutter:
    sdk: flutter
  material_ui: ^1.11.1          # 3.50 template default; replaces package:flutter/material.dart

  # --- architecture ---
  provider: ^6.1.5+1            # DI + ChangeNotifier MVVM (official recommendation)
  go_router: ^18.1.4

  # --- vehicle transports ---
  universal_ble: ^3.3.0         # BLE on Android/iOS/macOS/Windows/Linux (BSD-3)
  flutter_classic_bluetooth: ^1.7.0   # SPP on Android (+ MFi iOS, desktop classic)
  usb_serial_next: ^0.2.1       # Android USB-OTG serial (CDC-ACM, FTDI, CP210x, CH34x, PL2303)
  libserialport_plus: ^1.0.6    # desktop (and Android rooted) serial via build hook
  permission_handler: ^13.0.2   # BT scan/connect, accessLocalNetwork, notifications (needs compileSdk 37)
  wifi_iot: ^0.4.0              # Android forceWifiUsage() for no-internet ELM327 APs

  # --- phone <-> desktop pairing ---
  bonsoir: ^7.1.6
  shelf: ^1.4.3
  shelf_router: ^1.1.4
  shelf_web_socket: ^3.0.0
  web_socket_channel: ^3.0.3
  network_info_plus: ^8.2.2
  qr_flutter: ^4.1.0
  mobile_scanner: ^7.5.0

  # --- charts (gauges are custom CustomPainter) ---
  fl_chart: ^1.3.0

  # --- persistence / export ---
  shared_preferences: ^2.5.6
  drift: ^2.35.4
  drift_flutter: ^0.3.1
  path_provider: ^2.1.6
  csv: ^8.0.0
  share_plus: ^13.3.1
  file_selector: ^1.1.0

  # --- reminders ---
  flutter_local_notifications: ^22.3.3
  timezone: ^0.11.2
  flutter_timezone: ^5.1.1

  # --- misc ---
  wakelock_plus: ^1.8.2         # keep screen on during live dashboards

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^6.0.0
  drift_dev: ^2.35.3
  build_runner: ^2.16.2

# Fallbacks (swap in if the primary stalls):
#   flutter_libserialport: ^0.6.0   (instead of libserialport_plus)
#   usb_serial: ^0.5.2              (needs UsbSerial 6.0.6 JitPack patch)
#   bluetooth_serial_next: ^0.1.0   (Android SPP, shares serial_port_core with usb_serial_next)
#   gauge_indicator: ^0.6.0         (MIT radial gauge widget)
#   flutter_riverpod: ^3.5.0        (if you outgrow provider)
```

Android `app/build.gradle.kts` additions implied by the above:
`compileSdk = 37` (permission_handler 13), `minSdk = 24`,
`isCoreLibraryDesugaringEnabled = true`, Java 17, and
`coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")`.

---------------------------------------------------------------------------------

## Sources

- pub.dev pages: universal_ble (+changelog), flutter_blue_plus (+license), flutter_blue_plus_winrt, flutter_reactive_ble, flutter_classic_bluetooth (+versions, changelog), bluetooth_serial_next, flutter_bluetooth_serial, flutter_spp_bluetooth_serial, flutter_bluetooth_serial_plus, flutter_bluetooth_classic_serial, bluetooth_classic, flutter_bluetooth_serial_ble, flutter_libserialport, libserialport, libserialport_plus (+docs, license), usb_serial, usb_serial_next, bonsoir, nsd, multicast_dns, shelf, shelf_router, shelf_web_socket, web_socket_channel, mobile_scanner, qr_flutter, network_info_plus, provider, flutter_riverpod, go_router, fl_chart, syncfusion_flutter_gauges, gauge_indicator, drift, drift_flutter, sqlite3 (+changelog), sqflite, shared_preferences, path_provider, csv, share_plus, file_selector, flutter_local_notifications, timezone, flutter_timezone, permission_handler (+changelog), permission_handler_platform_interface Permission class, wifi_iot, wakelock_plus, flutter_lints, material_ui
- https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json
- https://docs.flutter.dev/release/whats-new ; /release/release-notes ; /release/release-notes/release-notes-3.50.0 ; /reference/supported-platforms ; /install/manual ; /community/china
- https://docs.flutter.dev/app-architecture/recommendations ; /design-patterns/command ; /design-patterns/result
- https://docs.flutter.dev/platform-integration/android/local-network-permission ; https://github.com/flutter/flutter/issues/184859
- https://developer.android.com/privacy-and-security/local-network-permission
- https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
- https://verygood.ventures/blog/flutter-3-50-dart-3-14/ ; https://flutter.dev/blog/announcing-flutter-3-38-dart-3-10-building-the-future-of-apps
- https://raw.githubusercontent.com/flutter/flutter/stable/bin/internal/update_dart_sdk.sh ; .../FlutterExtension.kt ; .../FlutterPluginConstants.kt ; flutter_tools cache.dart (googlesource mirror)
- https://support.obdlink.com/support/solutions/articles/43000746707-obdlink-cx-adapter-notes
- https://www.carscanner.info/?p=40 ; Home Assistant ESPHome BLE ELM327 thread ; SO 61427535 (OBD2 BLE without developer guide) ; quantexlab ELM327 dev notes
- https://www.syncfusion.com/products/communitylicense ; https://flchart.dev/docs/handle-animations
- https://qiita.com/dekuo-03/items/ca6c613559fe283f2f02 (usb_serial JitPack failure) ; ecosyste.ms flutter_libserialport issues
