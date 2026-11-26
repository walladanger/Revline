# TunerStudio (EFI Analytics): how it works and what an interoperable clean-room replacement needs

Research date: 2026-11-19. Prepared for the EFI2000 project (Flutter mobile app plus desktop app for engine tuning and OBD2).

Scope: public web pages, public PDFs that EFI Analytics links from its own site, and open-source code cloned locally. No TunerStudio binaries were opened, decompiled or run.

Local working copies (all untrusted data, read only, no build scripts run):

| Path | What it is | License |
|---|---|---|
| `/home/claude/research/web/*.html` | Saved copies of tunerstudio.com and efianalytics.com pages | EFI Analytics copyright |
| `/home/claude/research/web/pdf/ecudef.txt` | Text of "EFI Analytics ECU Definition files.pdf" (v1.16, Feb 13 2026, 111 pp, iniSpec 3.80) | Marked "EFI Analytics proprietary" (see section 1.4) |
| `/home/claude/research/web/pdf/ms_serial.txt` | Text of "Megasquirt_Serial_Protocol-2014-10-28.pdf" (James Murray) | Restrictive notice (see section 1.4) |
| `/home/claude/research/web/pdf/MLG_Binary_LogFormat_{1.0,2.0}.txt` | EFI Analytics MLVLG binary log spec v1 and v2 | EFI Analytics, publicly linked |
| `/home/claude/research/src/speeduino` | github.com/noisymime/speeduino (firmware + `reference/speeduino.ini`) | GPL-2.0 |
| `/home/claude/research/src/rusefi` | github.com/rusefi/rusefi (sparse checkout: TS protocol, ini, MLG, Java console client) | GPL-3.0 plus rusEFI terms #1 to #3 |
| `/home/claude/research/src/ini` | github.com/hyper-tuner/ini (TypeScript INI parser) | MIT |
| `/home/claude/research/src/ini_parser` | github.com/hyper-tuner/ini_parser (Dart/Flutter INI parser) | MIT |
| `/home/claude/research/src/mlg-converter` | github.com/karniv00l/mlg-converter (TypeScript MLG parser) | MIT |
| `/home/claude/research/src/types` | github.com/hyper-tuner/types | MIT |
| `/home/claude/research/src/hypertuner-cloud` | github.com/hyper-tuner/hypertuner-cloud (MSQ/MSL/log parsers, React UI) | MIT |
| `/home/claude/research/src/hypertuner-app` | github.com/hyper-tuner/hypertuner (README only; the code is in a private repo) | GPL-3.0 |
| `/home/claude/research/src/SpeedyLoader` | github.com/noisymime/SpeedyLoader (Speeduino firmware flasher, Electron) | GPL-3.0 |
| `/home/claude/research/src/FoxTune` | github.com/N1kO23/FoxTune (Flutter TS-compatible tuner) | GPL-3.0 |
| `/home/claude/research/src/LibreTune` | github.com/RallyPat/LibreTune (Rust/Tauri TS-compatible tuner) | GPL-2.0 (see the taint warning in section 5.6) |
| `/home/claude/research/src/samples/m52.msq` | A real `.msq` saved by TunerStudio MS Lite 3.0.28 (from github.com/pazi88/Speeduino-M5x-PCBs) | Repository's own |
| `/home/claude/research/src/samples/sample.msl` | A real `.msl` written by TunerStudio MS Lite 3.3.01 (from github.com/jeremyting02/ve-analyse) | Repository's own |

---

## 0. About the "comments section" on the TunerStudio page

**Finding: https://www.tunerstudio.com/index.php/tuner-studio has no comments section.** I checked this three ways:

- The raw HTML (35 KB, Joomla) contains no comment component: no JComments, Komento, Disqus, Facebook `fb-comments` or iframe. The word "comment" appears only in the feature text "Setting Notes & Comments".
- WebFetch's reading of the page found no comments either.
- The page is a static feature article (category TunerStudio, counter about 882,911 hits, footer "© 2023").

The site menu has a "User Reviews" item. It points to `/index.php/support/faq`, which holds a single 2011 article with three outbound links: "BMW E28 Users", "Volvo Turbo Bricks Forum" and "Wally & Sue in a big RV". It has no review text. The Wayback Machine (web.archive.org) is blocked from this environment, so I could not check whether an older version of the page ever had comments.

To answer the underlying question (what users praise, complain about and ask for), I gathered sentiment from third-party sources instead. See section 6.1.

---

## 1. Is TunerStudio open source?

**No. TunerStudio is closed-source, proprietary, commercial Java software from EFI Analytics, Inc. (Phil Tobin, South Carolina).** The belief that "everything is open source" is true only of parts of the ecosystem around it.

### 1.1 Closed: everything EFI Analytics ships
- **TunerStudio MS** (Lite, Registered and Ultra are all one installer, unlocked by a registration key), **MegaLogViewer MS/HD**, **Shadow Dash MS** (Android), **TS Dash / TS Dash Pro** (Raspberry Pi dash) with the **Dash Echo** server, and **BigComm Pro** (the EFI Analytics tuner for BigStuff3 ECUs).
- The EULA (https://www.efianalytics.com/register/license.jsp) has these relevant terms:
  - The software is owned and copyrighted by EFI Analytics.
  - **Section 4 "REVERSE ENGINEERING": the user agrees not to reverse compile, modify, translate or disassemble the software.**
  - A licence covers one individual on up to 3 machines, with activations tied to hardware within a 30-day window. Activations roll off after 30 to 45 days of non-use and cannot be cleared on demand.
  - Commercial use (anything other than an individual using it for themselves) needs a separate agreement.
  - Repackaging is forbidden.
- **Clean-room consequence:** never decompile TunerStudio, Shadow Dash or MegaLogViewer, and never consult anything derived from doing so. The rusEFI repository contains `java_tools/ts_screenshots/lib/TunerStudioMS.jar` and `java_tools/ts_plugin_launcher/lib/TunerStudioPluginAPI.jar`. **I deliberately did not open either. Your developers should not open them.**

### 1.2 Open (or open-ish): firmware and their ECU definition (.ini) files
| Project | Firmware licence | Ships a TS `.ini`? | Notes |
|---|---|---|---|
| **Speeduino** (noisymime/speeduino) | GPL-2.0 (`LICENSE`) | Yes: `reference/speeduino.ini` (6,061 lines; `signature = "speeduino 202504-dev"`, `iniSpecVersion = 3.64`) | Open hardware too. Speaks msEnvelope_1.0 newserial plus legacy plain commands. |
| **rusEFI** (rusefi/rusefi) | GPL-3.0 **plus extra terms**: #1 intended for off-road land and water vehicles, #2 not compliant with automotive environmental regulations, #3 not approved for manned aircraft (`license.txt`) | Yes: generated per board, `firmware/tunerstudio/generated/rusefi_<board>.ini` (about 14.5 k lines each), from `tunerstudio.template.ini` plus `rusefi_config.txt` | Also ships a GPL Java console with its own TS-protocol client, INI parser and MSQ writer. |
| **FOME** (rusEFI fork), **epicEFI** | GPL (rusEFI-derived) | Yes | Same protocol family as rusEFI. |
| **MegaSquirt MS1/MS2/MS3** (B&G, MS/Extra by Murray and Ringwood) | **Source-available, not open source.** The source can be downloaded for review and modification, but the code and derivatives are licensed only for genuine B&G hardware (Wikipedia "MegaSquirt"). | Yes: `ms2extra.ini`, `ms3.ini` etc. ship with the firmware | Its protocol document forbids use with other EMS (see 1.4). |
| **FreeMS2 / FreeEMS** | Community "free" firmware | Some | Niche. |

**The `.ini` (ECU Definition) format is a de facto open interchange format.** Firmware projects author and publish these files under their own licences (GPL for Speeduino and rusEFI). TunerStudio only consumes them. This is what lets third-party tuners (MSDroid, FoxTune, LibreTune, HyperTuner) interoperate with any ECU that ships one.

### 1.3 Half-open: things EFI Analytics publishes for integrators
- **ECU Definition spec PDF.** The tunerstudio.com page "ECU Definition Specification aka the ini document" links to https://www.efianalytics.com/TunerStudio/docs/EFI%20Analytics%20ECU%20Definition%20files.pdf (111 pp, v1.16, 2026-02-13).
- **MLG binary log format v1.0 and v2.0 PDFs** (`.../docs/MLG_Binary_LogFormat_1.0.pdf` and `_2.0.pdf`). They are explicitly meant as a standard log format for viewers.
- **Plugin API.** A Java `TunerStudioPluginAPI.jar` with javadoc, plus an example plugin. Plugins implement `ApplicationPlugin`, named in the jar manifest. This is only relevant if you want to run inside TS; skip it for a replacement.
- **Developer articles** on tunerstudio.com: conditional ini blocks and `[SettingGroups]`, bit fields, command buttons, math parser functions, `.inc` file formats.

### 1.4 Legal cautions for a clean room
- The ECU Definition PDF is stamped on every page "EFI Analytics, Inc – Proprietary … not to be distributed without specific permission", even though EFI Analytics links it publicly.
  - Reading it to learn an interchange format for interoperability is generally defensible.
  - **Do not redistribute it or copy its text into product docs.**
  - Prefer to anchor the implementation on the GPL `.ini` files and firmware source, which show the same grammar in practice.
- The MegaSquirt Serial Protocol PDF says it is provided for interoperability with Megasquirt and **"is not permitted for use with other engine management or control systems"**.
  - Supporting real MegaSquirt ECUs from your app falls inside that permission.
  - For Speeduino, rusEFI and generic ECUs, base the implementation on their GPL firmware source (`speeduino/comms.cpp`, `rusefi/firmware/console/binary/tunerstudio*.cpp`), which implement the same wire format independently.
- "TunerStudio", "MegaLogViewer" and "Shadow Dash" are EFI Analytics product names, and "MegaSquirt" is a B&G trademark. Use them only nominatively ("opens TunerStudio-compatible .ini/.msq files").

---

## 2. TunerStudio architecture and workflow

### 2.1 Product line, editions and platforms (as of late 2025 / 2026)
- **Downloads page.**
  - TunerStudio MS **3.3.01** for Windows 8/10/11 (about 88 MB) and Linux (tar plus `.sh`).
  - **macOS is stuck at 3.1.06** (Mac OS X 10.7+).
  - MegaLogViewer MS/HD 4.6.14 (Win/Linux); the macOS build is 4.1.05.
  - Shadow Dash MS **1.6.10 (2018-09-25)** for Android, plus a legacy Shadow Logger 1.21 APK.
- The Lite and registered editions are the same installer. A beta channel and auto-update exist.
- **Change log highlights** (`/index.php/downloads/tschangelogmenu`):

| Version | Date | Notable changes |
|---|---|---|
| 3.3.00 | 2025-09-02 | Multiple loaded logs and a multi-log bar; 3D table trace during log playback; "**RE edition** with different features"; **MLG v3 spec reader** (adds F64 and little-endian variants of existing types; spec not published); ini encryption from the command line; ini menu override keywords. |
| 3.2.05 | 2024-11-05 | Ultra can export `.mlg` to `.msl`/`.csv`; XCP DAQ fixes. |
| 3.2.03 | 2024 | XCP DAQ/ODT reports; "Follow mode" for 2D tables (Ultra); password-protected dialogs; Undo/Redo/Burn on the logging tab. |
| 3.2.02 | 2024 | Per-page command definitions in the ini; drag-and-drop. |
| 3.1.09 | 2024-02 | ARM64 support via the jssc serial library; user passwords on dialogs; `#include` search hierarchy (Install/inc, cache/inc, Project/inc). |

- **Editions** (article "TunerStudio 3.1 Features by Edition", `/tsarticles/119-tunerstudio-30-feature-matrix`, paraphrased):
  - **MS Lite (free).**
    - Connect and edit all controller settings, plus offline tuning.
    - Load and save tunes; basic logging capped at **15 records/s**; unlimited log length.
    - A single 8-gauge front dash with selectable gauges; 3D table tuning dialog.
    - Ignition and composite logger display; firmware loader; contextual help bubbles.
    - Multiple projects; standard serial, Bluetooth Direct (Windows) and FTDI D2XX.
  - **MS (Registered).** Adds:
    - VE Analyze Live autotune and WUE Analyze; multiple tabbed dashboards and the Dashboard Designer.
    - High-speed logging above 15 Hz; data log profiles; triggered auto logging.
    - Automatic restore points; graphical difference reports and compare-to-saved-tune; contextual setting notes and a notes log.
    - Curve graph tools, baselines and multi-select; enhanced 2D/3D tables; settings search; save/load of single dialogs.
    - Advanced math functions; add-channel wizard (simple); GPS; performance and economy fields; WiFi (TCP) connections; recent project list.
  - **MS Ultra.** Adds:
    - Integrated log viewer with trace onto any table or curve; log trailing and playback; full application log playback (dashboards and tables follow the log).
    - Tuning and Dyno Views plus a designer (`.tuneView` files); trim-table autotune (per-cylinder).
    - Advanced channel editor; X-Y plotting on curve graphs.
    - Trigger sound alerts; User Actions and Action Triggers; acceleration performance dash.
- **Pricing** (https://www.efianalytics.com/register/browseProducts.jsp, Nov 2026; all shown as "sale" prices):

| Product | List price | Sale price |
|---|---|---|
| TunerStudio MS | $89.95 | **$69.95** |
| TunerStudio MS Ultra | $129.95 | **$99.95** |
| MS → Ultra upgrade | $99.95 | $39.95 |
| MegaLogViewer MS | $49.95 | $34.95 |
| MegaLogViewer HD | $69.95 | $49.95 |
| MLV MS → HD upgrade | $49.95 | $19.95 |
| Shadow Dash MS (Android) | $19.99 | $14.99 |
| TS Dash Pro | $59.99 | $39.99 |
| Dash Echo single seat | $24.99 | $19.99 |
| Dash Echo 3-seat pack | $74.97 | $49.99 |

  - Combos also exist (TS plus MLV, Ultra plus MLV HD).
  - The store states that **factory OEM and OBD2 tuning are not supported** and that there is a restocking fee.
  - The Shadow Dash listing says it is **"Not compatible with many Android 16 devices"**.
- **Technology.**
  - TunerStudio is a Java (Swing) desktop application using the jssc serial library (changelog), FTDI D2XX and Bluetooth (Windows only for "direct" BT).
  - It also has an XCP transport alongside the "basic request-reply" protocol: the spec mentions XCP `GET_ID` and DAQ/ODT.
  - TS Dash runs on a JRE (OpenJDK 8 or 11 recommended) on a Raspberry Pi 3+ or 4.

### 2.2 On-disk layout
Per rusEFI's `docs/AI/tunerstudio-user-folders.md`, which documents rusEFI's own integrations with TS's user folders:
- `~/.efiAnalytics/` holds app state:
  - `tsUser.properties` (keys `projectsDir`, `lastProjectPath`, `lastConnectedFirmwareSignature`, `recentlyOpenedProject_N`, `loadLastProjectOnStart2`);
  - `TunerStudio/config/ecuDef/<signature without spaces>.ini` (TS's cache of known ECU definitions, keyed by signature);
  - `TunerStudio/plugins/`.
- `<Documents>/TunerStudioProjects/<project>/` holds one folder per vehicle:
  - `projectCfg/mainController.ini` (the project's copy of the firmware ini);
  - `projectCfg/project.properties` (name, signature, comm port and driver settings, ecuUid);
  - `projectCfg/custom.ini` (user overlay, merged after the main ini);
  - `CurrentTune.msq`;
  - folders `DataLogs/`, `dashboard/` (`*.dash`), `inc/` (lookup tables), `TuneView/` (`*.tuneView`), `restorePoints/`.
- Shadow Dash uses `/Shadow Dash MS/home_{landscape,portrait}.dash` and `/Shadow Dash MS/<FirmwareFamily>/dashboard/dashboard_{0,1}_{landscape,portrait}.dash`. Firmware families are MS1_BG, MS1_Extra, MS2_BG, MS2_Extra and MS3. With rusEFI, the community drops the ini into `.efiAnalytics/config/ecuDef/` renamed `unknown.ini` (wiki.rusefi.com/Shadow-Dash).

### 2.3 Project and connection workflow (observable behaviour)
1. **New project.**
   - Pick a firmware: detect it, or pick or browse an ini.
   - Choose project-property "Settings". These are the `#set`/`#unset` flags and `[SettingGroups]` options in the ini, such as `CELSIUS`, `LAMBDA`, `CAN_COMMANDS` or `mcu_stm32`. They act as preprocessor defines and need a project reload.
   - Set communications: COM/baud, FTDI D2XX, Bluetooth direct, or TCP/IP with a default IP and port from the ini (`defaultIpAddress`, `defaultIpPort`).
2. **Detect / interrogate.**
   - TS scans ports with a plain (unframed) **`Q`** query. rusEFI's `ts_protocol.txt` says TS auto-detect depends on the well-known `Q` because no ini is loaded yet.
   - The returned **signature string** must match an ini's `signature =`. TS looks for it in its ecuDef cache or an installer/online repository.
   - The `versionInfo` command (often `S` or `V`) returns the title-bar text.
   - Firmware also answers plain `F` with an ASCII protocol version (`"001"` or `"002"`). Speeduino's `F` handler is always allowed "as it provides the initial serial protocol version".
3. **Load calibration.**
   - For each page, if `crc32CheckCommand` exists, TS compares the controller's CRC32 with its local cache to skip re-reading pages. The spec notes this significantly speeds up interrogation.
   - Otherwise it reads each page with `pageReadCommand` in chunks of at most `blockingFactor` bytes.
4. **Compare on connect.** If the project has offline changes (the local MSQ differs from the controller), TS shows a side-by-side difference report and lets the user choose per setting. A restore point is saved on accept.
5. **Online tuning.**
   - Edits are written to controller RAM via `pageChunkWrite` (or `pageValueWrite` per byte).
   - A **Burn** sends `burnCommand` to persist to flash. Auto-burn fires on dialog close and on a page change (configurable via `autoBurnOnCloseDialog` and `autoBurnOnPageChange`).
   - TS re-reads pages when views open (`refreshLocalStoreOnActivity`).
6. **Runtime.**
   - Gauges, dashboards, table traces and the logger subscribe to OutputChannels.
   - TS polls `ochGetCommand` (optionally offset/length-optimised or "scattered") at the chosen record rate, defaulting to `defaultRuntimeRecordPerSec`.
   - Logging writes `.msl` (text) or `.mlg` (binary) into `DataLogs/`.
7. **Analysis.** VE Analyze Live and WUE Analyze tabs, the high-speed loggers tab (tooth/composite/trigger), the Graphing & Logging tab (Ultra), and MegaLogViewer for offline work.

### 2.4 The ECU Definition (.ini) file

General grammar (from the spec and from the GPL Speeduino and rusEFI inis):
- Line based: `key = value, value, …`. Section headers are `[Name]`; comments start with `;`.
- Strings are double-quoted. Expressions are wrapped in `{ … }`.
- Preprocessor: `#define`, `#set`, `#unset`, `#if`, `#elif`, `#else`, `#endif`, `#include file.ini`.
  - `#include` is resolved from `projectCfg/`, then the app's `inc/`. Since 3.1.09 the order is Install/inc, cache/inc, Project/inc.
- **Order matters.**
  - Sections load in this fixed order: `[TunerStudio]`, loose protocol keys, `[PcVariables]`, `[Constants]`, `[OutputChannels]`, `[Replay]`, `[ExtendedReplay]`, `[TableEditor]`, `[GaugeConfigurations]`, `[ControllerCommands]`, `[PortEditor]`, `[CurveEditor]`, `[TriggerWheel]`, `[UiDialogs]`/`[UserDefined]`, `[FTPBrowser]`, `[Menu]`, `[KeyActions]`, `[Datalog]`, `[FrontPage]`, `[VerbiageOverrides]`, `[ConstantExtensions]`, `[TurboBaud]`, `[EventTriggers]`, `[VeAnalyze]`, `[WueAnalyze]`, `[Tools]`, `[LoggerDefinition]`, `[SettingContextHelp]`, `[DatalogViews]`.
  - Within a section, lines are processed in order. Constants used in expressions must be defined earlier.
- The `iniSpecVersion` in `[TunerStudio]` declares the feature level. TS refuses an ini whose spec version is newer than it supports.
  - Speeduino declares 3.64. The latest documented is **3.80** (2026-02-13; adds a `checkbox` UI field).
  - The spec PDF has a per-version feature log from 2.9 to 3.80. It is useful as a compatibility checklist.

#### 2.4.1 `[MegaTune]` and `[TunerStudio]` (identification)
```ini
; speeduino.ini (GPL-2.0)
[MegaTune]
   MTversion      = 2.25
   queryCommand   = "Q"
   signature      = "speeduino 202504-dev"
   versionInfo    = "S" ;This info is what is displayed to user
[TunerStudio]
   iniSpecVersion = 3.64
```
```ini
; rusefi_uaefi.ini (GPL-3.0)
[TunerStudio]
	queryCommand	= "S"
	versionInfo	= "V"  ; firmware version for title bar.
	signature= "rusEFI master.2026.11.12.uaefi.2719445755"
	noCommReadDelay = true;
	defaultRuntimeRecordPerSec = 100;
	maxUnusedRuntimeRange = 1000;
	defaultIpAddress = localhost
	defaultIpPort = 29001
```

Other `[TunerStudio]` keys from the spec and the inis:
- `iniVersion` (a tune-definition revision for the same signature);
- `helpManualDownloadRoot` (base URL for cached PDF help);
- `useLegacyFTempUnits`, `ignoreMissingBitOptions`, `surpressConfigErrorVerbiage`, `suppressConnectAnywayFunction`;
- `enable2ndByteCanID` (a top-level rusEFI key);
- `forceBigEndianProtocol` (3.65: big-endian `%2o`/`%2c` regardless of data endianness).

MegaSquirt uses CAN-addressed commands, for example `queryCommand = "r\$tsCanId\x0f\x00\x00\x00\x14"` (read table 0x0f, offset 0, 20 bytes) and `versionInfo = "r\$tsCanId\x0e\x00\x00\x00\x3c"`.

#### 2.4.2 Command string notation (used by every command key)
| Token | Meaning |
|---|---|
| plain ASCII char | That byte, for example `r` is 0x72 |
| `\xNN` | Literal byte |
| `\$name` | Value of the Constant or PcVariable `name` as one byte (typically `\$tsCanId`) |
| `%2i` | The page's **`pageIdentifier`** bytes, emitted verbatim (2 bytes). In rusEFI `pageIdentifier = "\x00\x00", "\x00\x01"…`, so the firmware reads a LE u16 of 0x0100 for page 2 (rusEFI `tunerstudio.h` comment: "Issue TS zeroes LSB byte of pageIdentifier"). |
| `%2o` | 2-byte offset = `parameterStartOffset[page] + offset` (or `outputChannelStartOffset + offset` for runtime reads) |
| `%2c` | 2-byte count (length) |
| `%v` / `%2v` | The data bytes being written (length `%2c`) |

**Endianness of `%2o`/`%2c` follows the ini's `endianness`** unless `forceBigEndianProtocol` is set:
- Speeduino and rusEFI declare `endianness = little`, so their offsets and counts go out little-endian. Speeduino decodes `word(payload[4], payload[3])`; rusEFI reads `uint16_t` on a little-endian MCU.
- MegaSquirt is big-endian.

#### 2.4.3 Paging and protocol keys (usually at the top of `[Constants]`)
| Key | Meaning |
|---|---|
| `nPages` | Number of logical pages. TS pages are 1-based in the ini; XCP pages are 0-based. |
| `pageSize` | Comma list of page sizes. Speeduino: `128, 288, 288, 128, 288, 128, 240, 384, 192, 192, 288, 192, 128, 288, 256`. rusEFI uaefi: `17732, 256, 2048, 1268, 8000`. |
| `pageIdentifier` | Per-page bytes substituted for `%2i`. Speeduino: `"\$tsCanId\x01"` … `"\$tsCanId\x0F"`. |
| `pageReadCommand` | Speeduino `"p%2i%2o%2c"`; rusEFI `"R%2i%2o%2c"`; MS3 `"r%2i%2o%2c"`. |
| `pageValueWrite` / `pageChunkWrite` | Speeduino `"M%2i%2o%2c%v"`; rusEFI `"C%2i%2o%2c%v"`; MS `"w…"`. |
| `burnCommand` | Speeduino `"b%2i"` (or `"B%2i"` in COMMS_COMPAT); rusEFI `"B%2i"`. An empty string means the page is not burnable (RAM-only pages such as rusEFI scatter offsets). |
| `crc32CheckCommand` | Speeduino `"d%2i"`; rusEFI `"k%2i%2o%2c"`. Returns a standard CRC32 of the whole page. |
| `parameterStartOffset` | Optional base address per page. |
| `messageEnvelopeFormat` | `msEnvelope_1.0` turns on the CRC32 framing (section 2.5). |
| `endianness` | `big` (default, "Motorola") or `little`. |
| `blockingFactor` | Maximum payload bytes per read or write chunk (commands not counted). Speeduino 251 on AVR (257-byte buffer minus 6 bytes of framing) or 121 on STM32 / compat mode; rusEFI 1024. |
| `tableBlockingFactor` | Same idea for `[ReferenceTables]` writes. |
| `interWriteDelay`, `tsWriteBlocks`/`writeBlocks` | Per-byte write pacing, or write at full speed. |
| `blockReadTimeout` | ms (Speeduino 2000, rusEFI 3000). |
| `pageActivationDelay` | ms after selecting a page. |
| `delayAfterPortOpen` | ms. Speeduino uses 1000 because the Arduino Mega resets on DTR. |
| `refreshLocalStoreOnActivity`, `autoBurnOnCloseDialog`, `autoBurnOnPageChange` | Synchronisation behaviour. |
| `retrieveConfigError` (rusEFI `"e"`), `readSdCompressed`, `noCommReadDelay`, `timedPageRefresh`, `triggeredPageRefresh` | Misc. |
| Since 3.77 | Commands can be written per page after `page = N` (`pageSize`, `pageIdentifier`, `pageReadCommand`…) instead of long comma arrays. |

#### 2.4.4 `[Constants]` (calibration memory map)
Entry format (spec section 4; also the comments in the Speeduino and rusEFI inis):
```
name = scalar, TYPE, offset, "units", scale, translate, min, max, digits [, flags]
name = array,  TYPE, offset, [shape], "units", scale, translate, min, max, digits [, flags]
name = bits,   TYPE, offset, [lo:hi(+k)], "opt0", "opt1", … | 1="Opt", 3="Opt" | $DEFINE_LIST [, overrides]
name = string, ASCII, offset, length [, displayColumns]
name = oddArray, TYPE, offset, [N], …           ; every other element of an existing array
page = N                                       ; starts the next page; offsets restart at 0
```
- **Types:** `U08 S08 U16 S16 U32 S32 F32`, `ASCII` for strings, and `M08` since 3.43 (unsigned up to its maximum, then a negative signed byte). MLG logs additionally have `S64`, and F64 since MLG v3.
- **Offsets:** a number, or `nextOffset` (the offset after the previous constant) or `lastOffset` (the same offset as the previous one, used to multi-map bit fields).
- **Scaling** (expressions allowed in any numeric slot):
  - `user = (raw + translate) * scale`
  - `raw = user / scale − translate`
  - With `useScaleAsDivisor`: `user = scale / (raw + translate)`
  - Non-linear scaling via `useMappingTable = const, file.inc`
- **Shapes:**
  - `[8]` is 1D.
  - `[12x12]` is 2D, written as **[columns x rows]**. Storage is row by row: X-order, as in `[x1,y1][x2,y1]…`.
  - Dynamic sizes such as `[{fuel_cols}x{fuel_rows}]` make a resizable table (3.53+, see `maximumElements`).
- **Bits:**
  - `[0:3]` means bits 0 to 3 (bit 0 is the LSB). `[4:7+1]` shows index+1.
  - The string `"INVALID"` hides an option and is refused on MSQ load.
  - Since 3.69 the shorthand `1="Option 1", 3="Option 2"` means the other indices are INVALID.
  - `#define LIST = "a","b"` with `$LIST` expansion and `$LIST, 1="INVALID", 2="STEPPER"` overrides (Speeduino builds `$invalid_x8` … `$invalid_x32768` this way).
- **Flags:**
  - `noMsqSave`: never stored in the MSQ.
  - `controllerPriority`: always silently taken from the ECU on connect.
  - An optional column-width override (3.70).

#### 2.4.5 `[PcVariables]`
- Same syntax as Constants but **no offset**. They live only in the PC and the MSQ, and load before Constants.
- Used for user preferences (unit choice, alarm limits), aliases (`AUXin00Alias = string, ASCII, 20`), CAN id (`tsCanId = bits, U08, [0:3], "CAN ID 0", …`) and read-only axis arrays (with `noMsqSave` plus a `defaultValue` in `[ConstantsExtensions]`).
- Special classes (3.62): `name = channelValueOnConnect, outputChannel` and `name = continuousChannelValue, outputChannel`. They capture runtime values so that offline visibility expressions still work.

#### 2.4.6 `[ConstantsExtensions]`
`requiresPowerCycle = c`, `defaultValue = c, v | v v v …`, `rawValue`, `controllerPriority`, `readOnly`, `reverseIndex`, `oppositeEndian`, `useMappingTable`, `maintainConstantValue = c, {expr}`, `maximumElements = c, n`, `useScaleAsDivisor = c, {expr}`, `noMsqSave`.

#### 2.4.7 `[SettingGroups]` and conditionals
```ini
[SettingGroups]
    settingGroup  = pressure_units, "Pressure Display"   ; speeduino.ini
    settingOption = DEFAULT, "PSI"
    settingOption = pressure_bar, "BAR"
#if pressure_bar
   …
#else
   …
#endif
```
`DEFAULT` falls into the `#else` branch. `#set FLAG` defaults a boolean group to active and `#unset FLAG` to inactive. Users change them in Project Properties, which needs a reload. TS also has a built-in `settingGroups.xml`, which an ini can override by `referenceName`.

#### 2.4.8 `[OutputChannels]` (runtime data)
```ini
; speeduino.ini
ochGetCommand    = "r\$tsCanId\x30%2o%2c"   ; 'r', canId, 0x30 (=48 "send output channels"), offset, count
ochBlockSize     =  139
secl             = scalar, U08,  0, "sec",    1.000, 0.000
inj1Status       = bits,   U08,  1, [0:0]
map              = scalar, U16,  4, "kpa",    1.000, 0.000
batteryVoltage   = scalar, U08,  9, "V",      0.100, 0.000
; rusEFI: ochGetCommand = "O%2o%2c" , ochBlockSize = 2248
; MS3:    ochGetCommand = "r\$tsCanId\x07%2o%2c", ochBlockSize = 507 ; or "A" (legacy, whole block)
vacuum = {(barometer-map)*0.2953007}, "inHg"   ; expression channel (spec example)
```
Runtime read strategies (spec section 11.2):
1. **Unoptimised.** Read the whole block. `ochGetCommand = "A"` returns `ochBlockSize` bytes.
2. **Optimised blocking.** If `ochGetCommand` contains `%2o%2c`, TS reads only the byte ranges currently subscribed by any gauge, log or widget. It merges gaps smaller than a hysteresis (rusEFI uses `maxUnusedRuntimeRange = 1000`).
3. **Fully optimised "scattered get".**
   - `scatteredOffsetArray` names a U16 array Constant on a RAM-only page. Each element is `(sizeBytes << 13) | offset` (size 1/2/3/4 means byte/word/dword/qword; offset is 13 bits), and 0x0000 terminates the list.
   - `scatteredOchGetCommand = "g"` returns just those bytes, in order.
   - `scatteredGetEnabled = {expr}`.
   - TS rewrites the array whenever subscriptions change. An error response of 0x93 means "offset array not set".
   - rusEFI implements this as page 0x0100 with command `'9'` and 128 offsets (currently commented out of its ini).

Also in this section:
- `deadValue = { 0 }`.
- Expression channels can be used anywhere as variables.
- The functions `getChannelValueByOffset()` etc. look up channels by stream offset.

#### 2.4.9 Editors: `[TableEditor]`, `[CurveEditor]`
```ini
table = veTable1Tbl, veTable1Map, "VE Table 1", 2     ; id, 3D-view id, title, page
   topicHelp   = "file://$getProjectsDirPath()/docs/x.pdf#anchor"
   xyLabels    = "RPM", "Load"
   xBins       = rpmBins, rpm [, readOnly]            ; 1D constant, tracking OutputChannel
   yBins       = loadBins, fuelLoad
   zBins       = veTable
   upDownLabel = "RICHER", "LEANER"
   gridHeight  = 2.0
   gridOrient  = 250, 0, 340                          ; default 3D rotation

curve = coldAdvance, "Cold Advance"
   columnLabel = "Coolant", "Offset"
   xAxis = -40, {clthighlim}, 9 ; min, max, gridlines
   yAxis = -10, 10, 5
   xBins = tempTable, coolant, readonly
   yBins = cold_adv_table [, {activeExpr}]            ; several yBins allowed
   gauge = cltGauge
   showTextValues = true ; lineLabel = "…" ; size = w,h ; suppressGraph ; showXYDataPlot = true, xField, yField, {start}
```
- The "green bubble" live trace comes from the tracking channels on `xBins` and `yBins`.
- Resizable tables get insert/delete row/column and interpolated resize actions automatically.

#### 2.4.10 `[GaugeConfigurations]` (gauge templates)
```ini
gaugeCategory = "Sensor inputs"
;name    = channel, "Title", "Units", lo, hi, loDanger, loWarn, hiWarn, hiDanger, valueDigits, labelDigits [, {activeExpr}]
mapGauge = map, "Engine MAP", "kPa", 0, {loadhigh}, 0, 20, 200, {loadhigh}, 1, 0
```
Titles and units may be string functions, for example `{ bitStringValue(algorithmUnits, algorithm) }` or `{ stringValue(alias) }`.

#### 2.4.11 `[FrontPage]`
- `gauge1 … gaugeN = template` sets the default dash order, laid out in two rows.
- `indicator = { expr }, "offLabel", "onLabel", offBg, offFg, onBg, onFg [, {enable}]` defines status lamps.
- `indicatorTemplate` does the same but appears only in the right-click menu.

#### 2.4.12 `[Datalog]`
```ini
category = "Engine"                 ; mlg v2 field category
;     channel   label     type  format   {enable}  lag
entry = time,   "Time",   float, "%.3f"
entry = rpm,    "RPM",    int,   "%d"
entry = maf,    "MAF",    float, "%.1f", { MAFOption }
entry = table3Active, "VE Table 3", int, "activeInactive"   ; yesNo|onOff|highLow|activeInactive|hex
```
The type column is ignored by modern TS. The label becomes the log column name (MegaLogViewer keys off well-known labels such as "RPM", "MAP", "AFR", "Time").

#### 2.4.13 `[Menu]`, `[UserDefined]`/`[UiDialogs]`, `[KeyActions]`, `[SettingContextHelp]`
- **Menus.**
  - `menuDialog = main | <dialog>`; `menu = "&Label" [, {enable}[, {visible}]]`; `subMenu = target, "Label"`; `groupMenu`; `groupChildMenu`; `std_separator`.
  - Targets can be dialogs, tables (2D id or 3D map id), curves or `std_*` built-ins: `std_realtime`, `std_constants`, `std_injection`, `std_warmup`, `std_accel`, `std_port_edit`, `std_trigwiz`, `std_ms2gentherm`, `std_ms2geno2`, `std_ms3Rtc`, `std_ms3SdConsole`.
  - Since 3.78: `removeSubMenu`, `updateSubMenuLabel`, `replaceSubMenu` for `custom.ini` overrides.
- **Dialogs.** `dialog = name, "Title", yAxis|xAxis|border|card|indexCard [, password]`. Components:
  - Row items: `field = "Label", const, {enable}, {visible} [, displayInHex]` (prefix `!` for red text, `#` for blue), `displayOnlyField`, `radio = horizontal|vertical, "Label", bitConst`, `checkbox` (3.80), `slider`, `array1D = "", "Label %INDEX%", arr`, `settingSelector` plus `settingOption = "Preset", c1=v1, c2=v2`, `commandButton = "Label", cmd, {enable}, clickOnCloseIfEnabled|…`, `runtimeValue`.
  - Panels: `panel = dlgOrTableOrCurve [, North|South|East|West|Center][, {visible}]`, `gauge`, `liveGraph` plus `graphLine`, `indicatorPanel`, `readoutPanel` plus `readout`, `channelSelector`, `canDeviceSelector`, `canClientIdSelector`, `logFieldSelector`, `userPassword = U32const`.
  - Help: `topicHelp`, `webHelp`, `help = name, "Title"` plus `text = "…"`.
- **KeyActions:** `showPanel = xyz, dialog` (hold keys x, y, z to open a hidden dialog).
- **SettingContextHelp:** `constName = "tooltip"`. These are the "?" help bubbles.

#### 2.4.14 `[ControllerCommands]`
```ini
cmdReset   = "xf1\x02\x87\x00"                      ; raw bytes, standard notation (spec example)
cmdEnter   = cmdTestMode, cmdBurnPg2                 ; chains
displayCommand = cmdReset, "Reset the ECU"           ; exposes to user actions / gauge clicks
```
These bypass TS memory synchronisation. Speeduino handles them as `E` with a 16-bit command id.

#### 2.4.15 `[LoggerDefinition]` (high-speed tooth, composite and trigger loggers)
```ini
; rusefi_uaefi.ini (GPL-3.0)
loggerDef = compositeLogger, "Composite Logger", composite   ; types: composite|tooth|trigger|csv
	startCommand = "l\x01"
	stopCommand  = "l\x02"
	dataReadCommand = "l\x03"
	dataReadTimeout = 10000
	dataReadyCondition = { toothLogReady }
	continuousRead = true
	recordDef = 0, 0, 8                       ; headerLen, footerLen, recordLen (bytes)
	recordField = refTime, "RefTime", 0, 32, 0.001, "ms"   ; name, header, startBIT, bitCount, scale, units[, {update}]
	recordField = priLevel, "PriLevel", 32, 1, 1, "Flag"
	calcField = toothTime, "ToothTime", "ms", { time - pastValue(time, 1) }
	calcField = time, "Time", "ms", { refTime }  ; must be last
```
- Composite views need the fields PriLevel, SecLevel, Trigger, ToothTime and Time. Tooth views need ToothTime.
- Options: `headerField`, `verticalMarker`, `defaultXAxis`, `overlaidDatasetCount`, `stopOnExit`, and `logProcessorType = UDP_Stream` with `slavePort` (for example, cylinder pressure streamed over UDP).

#### 2.4.16 `[ReferenceTables]` (sensor calibration writers)
- Global keys: `tableWriteCommand` (Speeduino `"t\$tsCanId%2i%2o%2c%v"`), `tableBlockingFactor`, `tableCrcCommand`.
- Per table:
  - `referenceTable = std_ms2gentherm, "Calibrate Thermistor Tables…"`
  - `tableIdentifier = 000, "Coolant", 001, "Air"`, `adcCount`, `bytesPerAdc`, `scale`, `tableLimits = id, min, max, default`
  - `tableGenerator = thermGenerator|linearGenerator|fileBrowseGenerator, …`
  - `thermOption = "GM", 2490, -40, 100700, 30, 2238, 99, 177` (bias resistor, then three temperature/resistance points; Steinhart-Hart)
  - `solution = "AEM …", { 9.72 + adcValue*0.0096665 }` or `{ table(adcValue*5/1023, "file.inc") }`
- `.inc` lookup files come in two formats:
  - (1) `key<TAB>value` rows, interpolated.
  - (2) `DB|DW value` per ADC count, indexed by row with no interpolation.
  - Comments start with `;`, `#`, `'` or `:`.

#### 2.4.17 `[VeAnalyze]`, `[WueAnalyze]`, `[Tools]`, `[EventTriggers]`, `[DatalogViews]`, `[FTPBrowser]`, `[PortEditor]`
```ini
; speeduino.ini (GPL-2.0)
[VeAnalyze]
  ;    tableName,  lambdaTargetTableName, lambdaChannel, egoCorrectionChannel, activeCondition
  veAnalyzeMap = veTable1Tbl, afrTable1Tbl, afr, egoCorrection
  lambdaTargetTables = afrTable1Tbl, afrTSCustom
  filter = std_xAxisMin            ; auto filters built from table axes
  filter = std_DeadLambda
  filter = minCltFilter, "Minimum CLT", coolant, <, 71, , true   ; name, label, channel, op, default, ?, userAdjustable
  filter = accelFilter,  "Accel Flag", engine,  &, 16, , false
  filter = std_Custom              ; user expression filter
[WueAnalyze]
  wueAnalyzeMap = warmup_analyzer_curve, warmup_afr_curve, afrTable1Tbl, afr, coolant, warmupEnrich, egoCorrection
[Tools]
  addTool = veTableGenerator, "VE Table Generator", veTable1Tbl
```
- `[DatalogViews]`: `graph0.0="RPM"`, …, `logViewName = "Fueling"` (preset log-viewer tabs).
- `[FTPBrowser]`: an SD-card browser over FTP (port 22021, anonymous login).
- `[PortEditor]`: generic programmable outputs (`std_port_edit`).
- `[EventTriggers]` and `[Tuning]` (rusEFI: `gauge1..4` and `spotDepth` for the 3D tuning view).

#### 2.4.18 Expressions and string functions
- C-like operators: `! ~ - * / % + - << >> < <= > >= == != & ^ | && || ?:`.
- Functions: `sin cos tan asin acos atan sqrt abs log log10 recip pow round floor ceil exp isNaN min max`, `lastValue`, `historicalValue`/`pastValue(x,n)`, `maxValue`, `minValue`, `smoothBasic`, `smoothFiltered`, `accumulate`, `persistentAccumulate`, `table(x,"f.inc")`, `tableLookup(array.z, array.x, array.y, xCh, yCh)`, `arrayValue(array.c, idx)`, `selectExpression(i, e0, e1…)`, `getChannelValueByOffset` (and its Scale/Translate/Digits/Min/Max variants), `getLogTime`, `isOnline`, `getWorkingLocalCanId`, `accelHp`, `aerodynamicDragHp`, `rollingDragHp`, `isAdvancedMathAvaliable`, plus newer `PlaybackActive()` and `logPlaybackActive()`.
- String functions: `bitStringValue(bitConst, expr)`, `stringValue(strConst)`, `$getProjectsDirPath()`, `$getWorkingDirPath()`.
- **Implementation note:** expressions are re-evaluated reactively. Visibility, limits, scale and even table dimensions depend on other constants and live channels, so a dependency graph or subscription model is needed (the spec describes TS's own pub/sub channel engine).

### 2.5 Wire protocol: legacy "plain" vs `msEnvelope_1.0` ("newserial")

**Transport.** Serial (USB-CDC, FTDI, Bluetooth SPP/RS-232 bridge) or TCP (WiFi bridge, rusEFI simulator on 29001). The link is half-duplex request/response with no unsolicited data.

**Plain/legacy mode** (MS compat mode, Speeduino `comms_legacy.cpp`):
- The bare command bytes go out, for example `Q`, `S`, `F`, `A`, or `r <canId> <table> <off_hi> <off_lo> <len_hi> <len_lo>`.
- The response is the raw data with no length, status or CRC, so the client must know the expected length (`ochBlockSize`, page size, signature length).
- Speeduino accepts plain commands only until the first valid CRC frame arrives, then locks them out until power cycle (`currentStatus.allowLegacyComms = false`). It ignores a stray 0xF0 that Windows emits on port open.

**Enveloped mode** (`messageEnvelopeFormat = msEnvelope_1.0`). Verified identically in Speeduino `comms.cpp`, rusEFI `tunerstudio_io.cpp`/`tunerstudio.cpp`, rusEFI Java `IoHelper.makeCrc32Packet`, and FoxTune `frame.dart`:
```
Request : [len_hi len_lo] [payload: cmd byte + args ...] [crc32 b3 b2 b1 b0]
Response: [len_hi len_lo] [status] [data ...]             [crc32 b3 b2 b1 b0]
  len   = big-endian uint16 = number of payload bytes (status+data for responses); NOT incl. len or CRC
  crc32 = big-endian, standard CRC-32 (IEEE 802.3, poly 0x04C11DB7 reflected / 0xEDB88320, init 0xFFFFFFFF,
          final xor 0xFFFFFFFF -- java.util.zip.CRC32 / zlib crc32) over the payload only
  args inside payload use the ini's endianness (little for Speeduino/rusEFI, big for MegaSquirt)
```
- Note: the MS PDF's prose says Size includes the size and CRC bytes, but every implementation (including its own diagrams) uses the payload length. **Follow the implementations.**
- **Status byte values.** From the MS protocol PDF, Speeduino `SERIAL_RC_*` and rusEFI `TS_RESPONSE_*`:

| Code | Meaning | Client action |
|---|---|---|
| 0x00 | OK. Speeduino and rusEFI use it for every success. | Accept |
| 0x01 | OK, realtime data (MS `A`) | Accept |
| 0x02 | OK, page data (MS `r`) | Accept |
| 0x03 | Config error, with text (MS `A`) | Show the message |
| 0x04 | Burn OK | Accept |
| 0x05 | page10 OK | Accept |
| 0x06 | CAN data | Accept |
| 0x80 | Underrun (timeout mid-packet, 25 ms per char on MS) | Retry |
| 0x81 | Overrun | Retry |
| 0x82 | CRC failure | Retry |
| 0x83 | Unrecognised command | Do not retry |
| 0x84 | **Out of range: do not retry** | Stop |
| 0x85 | Busy: wait and retry | Wait, then retry |
| 0x86 | Flash locked | Report |
| 0x87, 0x88 | Sequence failures | Report |
| 0x89 to 0x8B | CAN queue full / timeout / failure | Report |
| 0x8C to 0x8E | Parity / framing / noise | Retry |
| 0x8F | txmode range | Retry |
| 0x90 | Unknown | Report |
| 0x93 | Scattered offset array not set | Rewrite the array |

  - Treat values below 0x80 as success and 0x80 and above as errors.
  - Speeduino uses 0x80 for timeout. rusEFI uses 0x8D for framing errors.
- **Common command letters.** They are not universal; the ini is the authority.

| Purpose | MegaSquirt (MS2/MS3) | Speeduino | rusEFI |
|---|---|---|---|
| signature (`queryCommand`) | `Q` (20-byte serial format string), or `r` table 0x0f | `Q` → "speeduino 202504-dev" | `S` (and plain `Q`/`S` during detect) |
| title text (`versionInfo`) | `S` (about 60 bytes) | `S` | `V` → "rusEFI v…@hash" |
| protocol version | `F` → "002" | `F` → "002" | `F` → "001" (TS_PROTOCOL) |
| capabilities | `f <canId>` → serialVer, tableBF(2), writeBF(2) | `f` → 2, blockingFactor, tableBlockingFactor | – |
| comm test | `c` → 16-bit seconds | `C` → 0x00, 0xFF | `t`/`T` |
| page read | `r canId table off(2) len(2)` | `p` [canId][page] (the `pageIdentifier` bytes) + off(2 LE) + len(2 LE) | `R` page(2) off(2) cnt(2), all LE; `(` for 32-bit args |
| page write | `w canId table off len data` | `M …` | `C …` |
| burn | `b canId table` | `b`/`B` + page id | `B` + page |
| page CRC32 | `k canId table 0 0` | `d` + page id (CRC sent big-endian) | `k` page off cnt; `K` 32-bit |
| realtime | `A`, or `r canId 0x07 off len`, `g` scattered | `A`, or `r canId 0x30 off len` | `O off cnt`, `A`, `9` scattered |
| loggers | table 0xf0 to 0xf8 reads | `H`/`h` tooth, `J`/`j` composite, `T` read | `l` + 0x01 to 0x07 |
| misc | `I` CAN id, `M` monitor version, `h` CAN halt | `E` command buttons, `t` calibration table write, `U` reset | `E` execute text, `e` config error, `G` text, `L` bootloader query |

- Recommended client sequence:
  1. Open the port; wait `delayAfterPortOpen`; flush.
  2. Plain `Q` (detect).
  3. Load the ini by signature.
  4. Switch to framed commands per the ini.
  5. `crc32CheckCommand` per page.
  6. Read pages that differ, in `blockingFactor` chunks.
  7. Poll runtime.
- On any error code, resync by flushing the buffer. rusEFI's firmware tracks `in_sync` and only reports errors when it was in sync.

### 2.6 MegaSquirt CAN addressing
- `$tsCanId` lets one serial link reach CAN-attached devices: CAN id 0 is the master ECU; 1 GPIO trans; 2 GPIO; 4 TinyIOx; 5 IO-x; 7 MicroSquirt trans.
- MS3 "tables" are 0–31 plus 0xf0–0xf8:
  - tuning pages: 4, 5, 8–13, 18, 19, 21–25, 27, 28;
  - 7 = outpc (realtime); 14 = signature; 15 = RevNum; 0–3 = sensor calibration tables;
  - 0xf0–0xf8 = logger buffers.

---

## 3. File formats

### 3.1 `.msq` (tune file, XML)
Verified against a real TS-written file (`/home/claude/research/src/samples/m52.msq`), the rusEFI `msq-file` JAXB model (`java_tools/msq-file/.../tune/xml/*.java`) and HyperTuner's `TuneParser.ts`:
```xml
<?xml version="1.0" encoding="ISO-8859-1"?>
<msq xmlns="http://www.msefi.com/:msq">
<bibliography author="TunerStudio MS Lite! 3.0.28 - EFI Analytics, Inc." tuneComment="" writeDate="Tue Jan 07 09:28:51 EET 2020"/>
<versionInfo fileFormat="5.0" firmwareInfo="Speeduino+2019.11" nPages="11" signature="speeduino 201911"/>
<page>                                            <!-- no number: PcVariables -->
  <pcVariable name="tsCanId">"CAN ID 0"</pcVariable>
  <pcVariable cols="1" digits="0" name="algorithmLimits" rows="8"> 511.0 100.0 … </pcVariable>
</page>
<page number="0" size="128">                     <!-- 0-based = ini page 1 -->
  <constant name="aeMode">"TPS"</constant>        <!-- bits: quoted option label -->
  <constant digits="1" name="reqFuel" units="ms">14.6</constant>   <!-- scalar: user (scaled) value -->
  <constant cols="1" digits="0" name="wueRates" rows="10" units="%"> 220.0 211.0 … </constant>  <!-- 1D -->
  <constant cols="16" digits="1" name="veTable" rows="16" units="%"> …16 values per line… </constant> <!-- 2D -->
</page>
…
<settings Comment="These setting are only used if this msq is opened without a project.">
  <setting name="CELSIUS" value="CELSIUS"/>        <!-- active #set / SettingGroup flags -->
</settings>
<userComments Comment="These are user comments that can be related to a particular setting or dialog.">
  <userComment name="idleUpPolarity" value=""/>
</userComments>
</msq>
```
Rules:
- Values are **scaled user values**, not raw bytes. Bit fields hold the **quoted option string**; string constants hold the text.
- `digits` and `units` are informational.
- 2D arrays are emitted as `rows` lines of `cols` values. 1D arrays use `cols="1" rows=N`, one value per line.
- On load, match constants by **name** (not offset). That is how TS survives firmware or ini upgrades: unknown names are dropped and missing ones keep their defaults.
- Validate against min/max and refuse "INVALID" bit options.
- The page `number` and `size` let a reader detect a layout mismatch.
- `.msqpart` (a partial tune used by Action Management) uses the same XML with a subset of constants.
- Restore points are `.msq` files in `restorePoints/`.
- rusEFI writes `fileFormat="5.0"` (as `version`). Encoding is ISO-8859-1 in TS output.

### 3.2 `.mlg` (MLVLG binary datalog)
From the EFI Analytics spec v1/v2 PDFs, cross-checked with `mlg-converter/src/parser.ts` (MIT) and rusEFI `binary_mlg_logging.cpp` (GPL). **All big-endian.**

```
Header (v2; v1 differences in brackets)
 off  len  field
 0    6    "MLVLG\0"
 6    2    format version: 0x0001 or 0x0002   (TS 3.3 also reads a v3 with F64 + little-endian types; spec unpublished)
 8    4    Unix timestamp (s), 0 if unknown
 12   4    infoDataStart  [v1: 2 bytes at 12]
 16   4    dataBeginIndex [v1: at 14]
 20   2    recordLength   [v1: at 18]   = sum of field sizes
 22   2    numLoggerFields [v1: at 20]
 24   89*n LoggerField[]  [v1: at 22, 55 bytes each, no category]
 …         bit-field name strings (NUL-terminated), then infoData (NUL-terminated free text) at infoDataStart

LoggerField, scalar (type 0..7: U08,S08,U16,S16,U32,S32,S64,F32)
 0 type(1) | 1 name(34) | 35 units(10) | 45 displayStyle(1: 0 Float,1 Hex,2 bits,3 Date,4 On/Off,5 Yes/No,6 High/Low,
 7 Active/Inactive,8 True/False) | 46 scale(F32) | 50 transform(F32) | 54 digits(S08) | 55 category(34, v2 only)
 display = (raw + transform) * scale
LoggerField, bit (type 10 U08_BITFIELD, 11 U16_BITFIELD, 12 U32_BITFIELD)
 0 type | 1 name(34) | 35 units(10) | 45 displayStyle | 46 bitFieldStyle(1) | 47 bitFieldNamesIndex(4, file offset)
 | 51 bits(1) | 52 unused(3) | 55 category(34, v2)

Data blocks from dataBeginIndex, back to back:
 type 0 (data):   [0x00][counter u8 rolling][timestamp u16, 10 µs/bit][record: raw fields in header order][sum8 of record bytes]
 type 1 (marker): [0x01][counter][timestamp u16][50-byte NUL-terminated message]
```
- The 16-bit timestamp wraps every 655.36 ms. Real elapsed time normally comes from a logged `Time` field (rusEFI logs a seconds field). A reader must unwrap the timestamp or prefer the `Time` channel.
- The checksum is a simple 8-bit sum ("1 byte overflow from adding all values").

### 3.3 `.msl` / `.csv` (text datalog, MegaLogViewer "MS log")
From the real TS 3.3.01 sample (`samples/sample.msl`) and HyperTuner's `MslLogParser.ts`:
```
"<signature / title string>"
"Capture Date: Sat Jun 27 11:40:15 NZST 2026, File author: TunerStudio MS Lite! version 3.3.01"
Time<TAB>SecL<TAB>RPM<TAB>MAP …        <- field labels from [Datalog]
s<TAB>sec<TAB>rpm …                    <- units line
0.000<TAB>152<TAB>1000 …               <- data, formatted per [Datalog] format strings
MARK 000 - <comment>                   <- markers
```
- Lines starting with `"` are info lines.
- Values are tab-delimited; boolean formats are written as text ("Active"/"Inactive", "On"/"Off" …).
- MegaLogViewer HD loads many other CSV dialects. Shadow Dash also writes `.msl`.

### 3.4 `.dash` (dashboard), `.gauge`, `.tuneView`
`.dash` is XML. Verified from `speeduino/reference/Calculations.dash`, written by TS 3.2.05.05:
```xml
<dsh xmlns="http://www.EFIAnalytics.com/:dsh">
  <bibliography author="TunerStudio 3.2.05.05 - …" company="…" writeDate="…"/>
  <versionInfo fileFormat="3.0" firmwareSignature="speeduino 202501"/>
  <gaugeCluster antiAliasing="true" clusterBackgroundColor="-13421773" clusterBackgroundImageFileName=""
                clusterBackgroundImageStyle="Center" forceAspect="false" forceAspectWidth="16.0" forceAspectHeight="9.0">
    <imageFile fileName="logo.png" imageId="IMG_ID_logo.png_0" type="png">BASE64…</imageFile>  <!-- embedded images -->
    <dashComp type="Gauge">        <!-- also type="Indicator", type="Label" -->
      <Title type="String">Pulse Width</Title>  <Units type="String">mSec</Units>
      <OutputChannel type="String">pulseWidth</OutputChannel>
      <EcuConfigurationName type="String"/>     <!-- which ECU/CAN device; "Application Events" for app channels -->
      <Min type="double">0.0</Min> <Max type="double">0.0</Max> <MinVP type="ValueProvider">…</MinVP>
      <LowWarning/HighWarning/LowCritical/HighCritical …VP>   <!-- ValueProvider = number or expression -->
      <GaugePainter type="GaugePainter">Basic Readout</GaugePainter>   <!-- painter/style name -->
      <StartAngle/SweepAngle/SweepBeginDegree/FaceAngle type="int">, <ValueDigits>, <LabelDigits>, <NeedleColor … type="Color">
      <RelativeX/RelativeY/RelativeWidth/RelativeHeight type="double">  <!-- 0..1 of cluster -->
      <ShortClickAction/LongClickAction type="String"/>   <!-- user actions / controller commands -->
    </dashComp>
    <dashComp type="Indicator"> <Painter type="IndicatorPainter">Basic Rectangle Indicator</Painter>
      <OnText/OffText/OnBackgroundColor/OffBackgroundColor/OnImageFileName …> <OutputChannel>protocolError</OutputChannel>
    </dashComp>
```
- Every property is a child element carrying a `type` attribute: String, double, int, boolean, Color (signed ARGB int plus alpha/red/green/blue attributes), ValueProvider, GaugePainter or IndicatorPainter.
- Geometry is relative, so dashes scale to any screen size. That is good for mobile.
- Painter names are strings such as "Basic Readout", "Basic Rectangle Indicator", analog dial and bar styles. A reimplementation needs a mapping table from painter name to its own widget. Unknown painters should fall back gracefully.
- `.gauge` is a single exported gauge (`dashComp`). `.tuneView` is a saved Ultra tuning/dyno view.
- I found no public samples of `.gauge` or `.tuneView` in the cloned repos. LibreTune claims parity for both (see the 5.6 caveat before looking).

### 3.5 Other project artefacts
`custom.ini` (user overlay, also used by the Add-Channel wizard), `.inc` lookup tables (section 2.4.16), `project.properties`, `settingGroups.xml` (TS's built-in options), project backup archives ("Create Project Backup", which TS Dash imports) and comm debug logs (`TunerStudioAppDebug.txt`).

---

## 4. Key UX features users value, and how they work
- **VE Analyze Live (autotune).**
  - Publicly described behaviour (website, paraphrased):
    - It collects live records; discards low-credibility ones through standard filters (RPM, CLT, load/MAP/MAF, transient flags, dead lambda, axis limits) and a custom expression filter.
    - It aligns lambda with the cell that produced it using a **lambda delay table**: exhaust transport delay as a function of RPM and load. TS calls this "dynamic offset record seeking".
    - It computes **weighted statistical averages** per cell and shows a **heat map** of data coverage and change.
    - It enforces **authority limits** (maximum change per session) and "cell change resistance".
    - It can just recommend, or push updates to the ECU live ("Update Controller").
  - The ini hooks it with `[VeAnalyze]`: the target table, the lambda channel, the EGO-correction channel (to remove closed-loop correction) and filters.
  - Users praise it as far better than the old MegaTune autotune. Caveats: results depend heavily on correct lambda delays; leave live update off at first; drive 30 minutes or more; still review the logs (HybridZ thread).
  - **WUE Analyze** does the same for warm-up enrichment. Trim-table autotune does it per cylinder (Ultra).
  - Clean-room note: the algorithm is not published, so design your own. LibreTune and FoxTune each built independent versions.
- **Tables.**
  - 2D grid with keyboard ops: set, scale, `+`/`-` increments, interpolate, smooth, copy/paste, re-bin.
  - Live operating-point **trace**: highlighted cells, a blue "tell-tale" trail of the last N records, the green bubble on curves.
  - **3D view** with rotation (`gridOrient`), switchable from 2D, plus a 3D tuning dialog with a gauge cluster.
  - Follow mode (Ultra); resizable tables.
- **Dashboards.** Tabbed dashes, a full-screen mode, a WYSIWYG designer, many painter styles, images, indicators, click actions and gauge-template right-click swapping. These are shared as `.dash` files.
- **Logging and viewing.**
  - 15 Hz in Lite; higher rates registered (MS3 more than 100 Hz with scattered get).
  - Log profiles, triggered logging, markers, MLV HD scatter plots, histogram/table generators, compare mode, playback.
  - Ultra integrates log playback into the whole UI.
- **Burn and safety.** RAM-vs-flash model: the Burn button, auto-burn on dialog close, undo/redo, requires-power-cycle notices, the CRC32 page check.
- **Difference reports and restore points.**
  - Compare on connect: offline edits vs the ECU, choosing a side per setting.
  - Compare against any `.msq`; automatic restore points on project close, on accept and on load.
- **Notes per setting** stored in the MSQ (`userComments`).
- **Firmware loader** (MS2/MS3) built in. Speeduino uses SpeedyLoader (GPL, Electron, avrdude/teensy/dfu).
- **Shadow Dash (Android).** **Correction to the brief:** Shadow Dash does **not** pair with TunerStudio.
  - It is a standalone Android client that connects **directly to the ECU** over a Bluetooth-RS232 adapter, an FTDI USB OTG cable or a WiFi-RS232 adapter.
  - It renders TS `.dash` files, loads and saves `.msq`, and logs `.msl` together with phone GPS and accelerometer data.
  - It offers HUD mode and four swipeable dashes. It is not a full tuner.
  - Multi-client sharing comes from **TS Dash's "Dash Echo" server** (paid seats). TunerStudio, MegaLogViewer and secondary dashes connect over WiFi or Ethernet to a Raspberry Pi dash that owns the ECU link, using a protocol that is efficient over wireless. Tune edits from one client are published to all clients.
  - TS Dash also provides a web config UI, GPIO, a shutdown manager and log browsing from TS and MLV.

---

## 5. Open-source references for an interoperable INI / TS-protocol client

### 5.1 Firmware-side ground truth (the best clean-room anchors)
- **Speeduino** (GPL-2.0), `/home/claude/research/src/speeduino`:
  - `reference/speeduino.ini`: a complete, real-world ini (15 pages, spec 3.64, scattered `#if` groups, `[VeAnalyze]`, `[WueAnalyze]`, `[ReferenceTables]`, `[LoggerDefinition]`).
  - `speeduino/comms.cpp` (1,233 lines): the msEnvelope receiver/transmitter state machine, the return codes, `p`/`M`/`d`/`b`/`r 0x30`/`f`/`F`/`Q`/`S`/`E`/`t`.
  - `comms_legacy.cpp`: plain mode.
  - `page_crc.cpp`: page CRC32 via FastCRC.
  - `reference/Calculations.dash`: a sample `.dash`.
- **rusEFI** (GPL-3.0 plus terms), `/home/claude/research/src/rusefi`:
  - `firmware/integration/ts_protocol.txt`: the command letters and response codes.
  - `firmware/console/binary/tunerstudio.cpp`: the packet parser, plain-vs-CRC handling, and the `R`/`C`/`B`/`k`/`O`/`9`/`l` handlers.
  - `tunerstudio_io.cpp`: framing and CRC.
  - `tunerstudio.h`: page ids and request structs.
  - `firmware/tunerstudio/generated/*.ini`: big generated inis using `messageEnvelopeFormat`, `pageIdentifier` and 5 pages.
  - `firmware/console/binary_mlg_log/`: the MLG writer.
- These show what the ECU expects, so a client written against them is interoperable without touching TunerStudio.

### 5.2 Client-side references
| Project | Language | License | Most useful files | Use for |
|---|---|---|---|---|
| **hyper-tuner/ini_parser** | **Dart** (Flutter package, `text_parser`) | **MIT** | `lib/pre_processor.dart` (`#if`, `#set`, `#define`), `lib/sections/*_parser.dart` (constants, PcVariables, OutputChannels, TableEditor, CurveEditor, UI dialogs, menu, gauges, datalog, front page, context help, controller commands, ConstantsExtensions, SettingGroups), `lib/models/ini_config.dart` | **Best permissively licensed starting point for a Flutter app.** Gaps: no nested `#if`/`#elif`; strips `;` even inside strings; no `nextOffset`/`lastOffset`; no expression evaluator; `[VeAnalyze]`, `[ReferenceTables]`, `[LoggerDefinition]` and `[Tools]` are commented out. Last commit 2024-12-29 (low activity). |
| **hyper-tuner/ini** | TypeScript (parsimmon) | MIT | `src/ini.ts` (1,174 lines) | A second permissive reference; feeds HyperTuner Cloud. |
| **karniv00l/mlg-converter** (also hyper-tuner/mlg-cli) | TypeScript | MIT | `src/parser.ts`, `src/types.ts` | MLG v1/v2 reader and converters; easy to port to Dart (DataView maps to `ByteData`, big-endian). |
| **hyper-tuner/hypertuner-cloud** | TS/React | MIT | `src/utils/tune/TuneParser.ts` (MSQ), `src/utils/logs/MslLogParser.ts`, `TriggerLogsParser.ts`, `tune/expression.ts`, `tune/table.ts` | MSQ/MSL parsing and a web viewer for tunes and logs (a cloud-sharing model to emulate). |
| **rusEFI Java console** | Java | GPL-3.0 | `java_console/inifile/.../opensr5/ini/*` (IniFileModel, ExpressionEvaluator via exp4j, TsStringFunction, Dialog/Table/Curve/Gauge models), `java_console/io/.../binaryprotocol/BinaryProtocol.java`, `IoHelper.java`, `IncomingDataBuffer.java`, `java_tools/msq-file/.../tune/xml/*` | A mature, production client. Copyleft: read for understanding only, unless your product is GPL-3. |
| **FoxTune** (N1kO23/FoxTune) | **Dart/Flutter** | **GPL-3.0** | `packages/foxtune_ini` (parser, preprocessor, tokenizer, **expression evaluator**), `foxtune_protocol` (`frame.dart`, `crc32.dart`, `command_set.dart`, `realtime_plan.dart`, simulated Speeduino/rusEFI), `foxtune_tune` (`msq_codec`, `msl_reader`/`msl_writer`, autotune), `foxtune_transport` (USB OTG, serial, TCP) | The architecture closest to EFI2000 (pure-Dart core plus a Flutter UI; Android OTG proven on a real Speeduino). GPL: architectural inspiration only for a closed product. |
| **LibreTune** (RallyPat/LibreTune) | Rust core plus Tauri/React | GPL-2.0 | `crates/libretune-core/src/{ini,protocol,datalog/mlg.rs,dash,tune}` | The most feature-complete open TS alternative (about 130 stars, created 2026-01, very active). **See 5.6 before reading its code.** |
| **SpeedyLoader** | JS/Electron | GPL-3.0 | `main.js`, `renderer.js` | Speeduino firmware flashing flow (AVR, Teensy, STM32). |

### 5.3 What I would build on (summary)
- **Spec ground truth:** the Speeduino and rusEFI inis plus their firmware comms code (GPL; reading them to learn a wire format is fine).
- **Code you can legally reuse in a closed or commercial Flutter app:** `hyper-tuner/ini_parser` (Dart, MIT) and a Dart port of `mlg-converter` (MIT), keeping their MIT notices. Write the msEnvelope framer, CRC32, command builder, MSQ codec and expression engine yourselves. Each is small and fully specified above.
- **Reference-only (copyleft):** FoxTune (GPL-3) for Flutter architecture and Android OTG, and rusEFI Java (GPL-3) for client behaviour. Use them only if the product will be GPL.

### 5.4 Minimum viable interoperable client checklist
1. INI preprocessor: `#define` lists (with `$X` expansion and `n="…"` overrides), `#set`/`#unset`, nested `#if`/`#elif`/`#else`/`#endif` driven by project settings, and `#include`.
2. Tokeniser that respects quotes, `{…}` expressions, `[a:b+k]` and `[RxC]` shapes, and `\$` / `\x` escapes.
3. Models for Constants (page, offset with `nextOffset`/`lastOffset`, type, shape, scale/translate, limits, digits, bits options), PcVariables, OutputChannels (data and expression channels), Tables, Curves, Gauges, FrontPage, Datalog, Menus, Dialogs, ControllerCommands, ConstantsExtensions, SettingContextHelp, VeAnalyze, ReferenceTables and LoggerDefinition.
4. An expression engine (C operators plus the function list) with dependency tracking. Visibility, limits, units and dimensions all react to it.
5. A command builder for `%2i`/`%2o`/`%2c`/`%v`/`\$var` with ini-driven endianness and chunking by `blockingFactor`.
6. Framing: msEnvelope_1.0 plus plain mode; CRC32 (zlib); status codes; resync; timeouts (`blockReadTimeout`); port-open delay.
7. Session flow: detect (`Q`), signature to ini lookup (local cache plus online repos), per-page CRC compare, read, diff vs local tune, write RAM, burn, auto-burn rules, power-cycle prompts.
8. Runtime: optimised offset/length polling over the subscribed channels, then scattered-get later.
9. File I/O: MSQ read/write (by name, scaled values, quoted bit labels, `settings`, `userComments`), MSL write/read, MLG v1/v2 read/write (plus v3 when known), `.dash` read/render (relative geometry, painters), `.inc` lookups.
10. Loggers: tooth/composite via `[LoggerDefinition]` bit-field records.
11. Test against the **rusEFI simulator** (TCP 29001, real firmware) and FoxTune's style of protocol-accurate simulators. Speeduino also builds a `board_native` target.

### 5.5 Endianness cheat-sheet
| Item | Byte order |
|---|---|
| Envelope length and CRC32 | Big-endian |
| Command args `%2o`/`%2c`, and data in pages and OutputChannels | Per the ini `endianness` (`little` for Speeduino/rusEFI, `big` for MegaSquirt), unless `forceBigEndianProtocol` or a per-constant `oppositeEndian` applies |
| `pageIdentifier` | Literal bytes |
| MLG files | Big-endian (v1/v2) |
| Speeduino `d` CRC reply | Big-endian; rusEFI `k` CRC also big-endian |

### 5.6 Clean-room hygiene warnings
- **LibreTune's `docs/architecture.md` states that it "tracks the reverse-engineered TunerStudioMS specification (`SPECIFICATION.md`, kept outside the repo)".** Its docs also mention TS-internal names (`EcuDefinitionServices`, a `*.tsplugin` SPI). That suggests parts of its knowledge came from reverse engineering TunerStudio, which the TS EULA prohibits.
  - Treat LibreTune as **potentially tainted**. Use it only as a black-box UX and feature benchmark (run it; don't port its code).
  - It is GPL-2.0 anyway.
  - I read only its README, architecture note and the head of `command_builder.rs`. In that file the `%2i` doc comment treats it as a numeric page index, whereas the spec says `%2i` substitutes `pageIdentifier` bytes, a sign that it diverges in places.
- FoxTune states it was built against firmware source and simulators ("confirmed against the firmware's comms.cpp"), which is the right approach.
- Do not open `TunerStudioMS.jar` or `TunerStudioPluginAPI.jar` (in the rusEFI tree), or the TS/MLV/Shadow Dash installers or APK.

---

## 6. User sentiment, pricing and opportunities for a mobile-first competitor

### 6.1 What users say (no comments exist on the TS page; these are third-party sources)
**Praise**
- VE Analyze Live and autotune are much better than MegaTune-era autotune, and per-cell lambda delay beats MLV's single fixed delay (forums.hybridz.org thread 88772).
- The developer (Phil Tobin) responds quickly (grassrootsmotorsports thread 120765).
- Deep feature set: dashboards, MLV scatter plots and histograms, firmware loader.
- Works with every MegaSquirt, Speeduino, rusEFI/FOME and others through the ini format. It is the de facto standard.
- FoxTune's README sums it up as robust, with proper support.

**Complaints**
- Dated Java desktop UX, with occasional lock-ups, Java-version and admin/serial-permission issues.
- MLV opening browser windows on its own (purchase or registration pages) annoys users.
- A rotary user felt forced into a 12x12 map with unneeded cells (GRM 2016 thread).
- Documentation lags features; the tools take time to learn (msefi and HybridZ threads).
- Autotune needs careful lambda-delay setup and has many confusing constants.
- **Platform gaps:**
  - The Mac build lags (3.1.06 vs 3.3.01).
  - There is no iOS app.
  - Android is limited to Shadow Dash: a 2018 build, flagged by EFI Analytics as not compatible with many Android 16 devices, and dash/logging only, not tuning.
- **Paywalls:** Lite logs at only 15 Hz and has a single dash. Autotune, multi-dash and diff reports need $70; the log viewer and dyno views need $100 Ultra; MLV and Dash Echo are separate purchases.
- **Licence friction:** 3 machines, hardware-tied activation with a 30-day window, no on-demand reset, commercial use needs a separate agreement.
- **No OBD2 or OEM support**, by design ("restocking fee" if bought for that).
- **Sharing data for help is hard** (rusEFI forum thread p=33599 asks for a "share tune+log" button; TS has a debug package option in Help).
- Mobile alternative MSDroid (Android, about 4.1 to 4.2 stars, 700 to 800 reviews, 50k+ installs) is praised as "fantastic when it works", but users report connection drops, freezing at "loading tune from controller", crashes after updates and comma-decimal entry problems.

**Feature requests seen**
- Store the TS config and ini on the ECU so the right definition can always be found.
- Novice/expert/developer modes and driver/pit/PC profiles.
- One-click upload of tune plus log for help.
- Hardware IDs in logs.
- Event-capture markers.
- Flow graphs explaining how the pulse width is computed (rusEFI forum).
- Linux and Windows alternatives (GRM).
- Wireless and phone tuning without a laptop (FoxTune's stated reason to exist; HP Academy on Haltech's app).

### 6.2 Gaps and opportunities for EFI2000 (Flutter mobile plus desktop)
1. **A true mobile tuner.**
   - Full table and curve editing, burn, autotune and loggers on Android phones and tablets (USB OTG, BT-SPP, BLE and WiFi bridges) and on iOS (BLE or WiFi only; iOS has no generic USB serial without Apple MFi).
   - TunerStudio has nothing here, and Shadow Dash is aging.
   - Proven feasible: FoxTune tunes a real Speeduino over OTG.
2. **One app for OBD2 diagnostics and standalone ECU tuning.** TS explicitly refuses OBD2, and this matches EFI2000's "OBD Car Scanner and Tuner" positioning.
3. **Modern UX.** Touch-first 2D/3D tables with live trace, dark mode, HiDPI, guided wizards (base map generator, sensor setup from `[ReferenceTables]`), novice/expert modes, and contextual help from `[SettingContextHelp]`.
4. **Free core, pay for the cloud.**
   - Avoid gating 15 Hz logging, autotune or multi-dash behind a paywall. LibreTune, FoxTune and HyperTuner are all free, and they set user expectations.
   - Monetise sync, backup, collaboration, remote tuning sessions (a Dash-Echo-like multi-client feature over the internet), fleet or shop features and pro analytics.
5. **Sharing and versioning.** Git-like tune history with diffs (TS diff reports are a loved feature), one-tap share of tune plus log plus ini to a web viewer (HyperTuner Cloud model), signature-based online ini repository (GitHub raw files for Speeduino, rusEFI and FOME).
6. **Analysis in-app.** MLV-class log viewer, scatter plots and histograms on mobile, log playback driving the whole UI (an Ultra-only feature in TS), and GPS/accelerometer performance metrics.
7. **Interop as a feature.** Read and write `.msq`, `.msl`, `.mlg` and `.dash` so users can move back and forth with TunerStudio and MegaLogViewer without lock-in, and import TS projects (`projectCfg/mainController.ini`, `CurrentTune.msq`, `dashboard/*.dash`).
8. **Open-ECU focus first.** Speeduino, rusEFI, FOME and epicEFI have GPL firmware and inis and are growing communities.
   - MegaSquirt support is fine for genuine MS hardware but carries protocol-doc licence conditions.
   - Avoid features that only make sense for MS clones (EFI Analytics warns about illegal clones).
9. **Risk areas.**
   - Safety: write-then-verify by page CRC before burn, authority limits, never auto-burn from autotune by default.
   - Long-tail ini features (hundreds of spec keys, expression functions, `std_*` built-in dialogs that TS hard-codes per firmware).
   - Keeping up with iniSpec bumps.
   - Competing open projects (LibreTune is moving fast on desktop).
   - EFI Analytics may add mobile tuning or an "RE edition" aimed at rusEFI users (3.3.00 changelog).

---

## 7. Source URLs consulted
- TunerStudio and EFI Analytics pages:
  - https://www.tunerstudio.com/index.php/tuner-studio
  - https://www.tunerstudio.com/
  - `/index.php/products/tuner-studio/tsarticles/119-tunerstudio-30-feature-matrix`, `/120-introducing-tunerstudio-ms-ultra`, `/111-trim-table-auto-tune`, `/96-warmup-enrichment-wue-analyze`, `/95-high-speed-logging`, `/126-log-playback`, `/125-action-management`, `/114-tunerstudio-tuning-and-dyno-views`, `/115-tunerstudio-add-channel-wizard`, `/116-tunerstudio-integrated-firmware-loader`, `/117-direct-bluetooth-connectivity`, `/100-usb-a-wifi-support-1`
  - `/index.php/products/megalogviewer` (+ `/menumegalogviewerhd`), `/products/shadowdashmsmenu` (+ `/shadowrequirements`), `/products/ts-dash` (+ `/131-ecu-hub`, `/133-ts-dash-setup`, `/134-ts-dash-getting-started`, `/135-ts-dash-requirements`)
  - `/index.php/downloads`, `/downloads/tschangelogmenu?showall=1`, `/support/faq` ("User Reviews"), `/support/manuals/tsdevmanuals/{137,57,68,80}-…`, `/support/manuals/{88,79,104,127,84}-…`
  - https://www.efianalytics.com/register/browseProducts.jsp, `/register/register.jsp?appName=TunerStudioMS`, `/register/license.jsp`
  - https://www.efianalytics.com/TunerStudio/docs/EFI%20Analytics%20ECU%20Definition%20files.pdf, `/MLG_Binary_LogFormat_1.0.pdf`, `/MLG_Binary_LogFormat_2.0.pdf` (a v3 PDF is not published: 404)
- Protocol:
  - http://www.msextra.com/doc/pdf/Megasquirt_Serial_Protocol-2014-10-28.pdf
- Third-party sentiment and context:
  - https://grassrootsmotorsports.com/forum/grm/alternative-to-tunerstudiomegalogviewer/120765/page1
  - https://forums.hybridz.org/topic/88772-tried-out-auto-tune-with-tunerstudio-ms
  - https://msefi.com/viewtopic.php?p=227349
  - https://www.rusefi.com/forum/viewtopic.php?p=33599
  - https://play.google.com/store/apps/details?id=com.msdroid
  - https://wiki.rusefi.com/Shadow-Dash
  - https://en.wikipedia.org/wiki/MegaSquirt
  - https://github.com/tatan1410/FreeMS2
- GitHub repositories:
  - noisymime/speeduino, rusefi/rusefi, hyper-tuner/{ini, ini_parser, types, hypertuner, hypertuner-cloud, mlg-cli}, karniv00l/mlg-converter, noisymime/SpeedyLoader, N1kO23/FoxTune, RallyPat/LibreTune
  - Discovered but not cloned: d0pawlus/OpenTune (Rust/Tauri, GPL-3.0), PJawZK/Epic-DashTune_Public (Kotlin, epicEFI mobile), MartinHani/HaniCore (ME7 firmware tuned with LibreTune), aeo24/FOME_MCP (Python framing), boxidau/megasquirt_node_logger (TypeScript)
  - Samples: pazi88/Speeduino-M5x-PCBs (TS-written msq), jeremyting02/ve-analyse (TS-written msl)
