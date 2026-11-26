# Reference study: OBDGauge, Motorpedia OBD2 Pro, OBDeleven, and the wider OBD2 app market

Prepared 2026-11-19 for the EFI2000 Flutter OBD2 scanner/tuner (Android + iOS, plus a desktop companion).
All third-party material below is paraphrased. Source URLs are given inline. Where something could not be verified it is marked **[unverified]** or **[inference]**.

---

## 0. Executive summary

| Product | What it is | Biggest lesson for us |
|---|---|---|
| OBDGauge (vOBD "K-line Super Gauge") | Open-source Arduino pod gauge that talks K-line directly (no ELM327). GPL-2.0. | A **declarative, table-driven gauge spec** (PID, scaling for 2 unit systems, min/max per unit, per-segment colour ramp, bipolar flag), **derived values** (fuel rate from MAF, trip integrators, G-force, wheel HP, learned gear detection), a **connection state machine** with protocol cycling, keep-alive and fail counters, and **demo / debug / sniff modes**. |
| Motorpedia OBD2 Pro | Spanish-language "TELEMETRÍA PRO" dashboard app, posted to r/OBD2 by a bus mechanic. Post and store page could not be retrieved. | **Dense, glanceable dashboard**: tap a card to cycle through 8 view styles, PID hex on every card, MIN/MAX per card, full-width segmented RPM shift bar, an explicit "no ECU signal" state, an always-visible CSV recording pill, a background-mode chip, and a HUD toggle in the top bar. |
| OBDeleven | Commercial dongle, app, and plan business (FREE / PRO / ULTIMATE plus credits). Deep VAG plus BMW/Toyota/Ford-US/Mercedes. | **Full feature taxonomy** (Diagnostics / Service / Modifications), the UDS service map behind each feature, how to monetise (hardware + plan + consumable credits), and the hard boundaries (VW SFD/SFD2 is backend-authorised and must not be bypassed). |
| Market (Car Scanner, Torque Pro, OBD Fusion, Infocar) | Generic ELM327 apps | Users mainly want reliable connections, custom dashboards, logging/export, enhanced (manufacturer) data and a fair price. The main pain points are clone adapters, the iOS Bluetooth Classic restriction, background limits, and subscription fatigue. |

---

## 1. OBDGauge — https://github.com/tealvince/OBDGauge

Cloned to `/home/claude/research/src/obdgauge` (shallow clone, HEAD `c4d47af`, 2026-09-22). I only read the files. I did not build or run anything.

### 1.1 Identity, license, platform
- **Name / author:** "vOBD: The K-line Super Gauge", by Vince Lee, ©2024–2026 (README). Firmware `BUILD_VERSION "2.4"`, `BOARD_REV 3` (`Environment.h`).
- **License:** **GNU GPL v2** (`LICENSE`). Copying any of its code into our app would make that code GPL-2.0, which conflicts with App Store distribution and with closed-source plans. **Borrow ideas only.** The SAE J1979 formulas it uses are public standards, so we can reimplement them from the spec.
- **Platform / language:** C++ Arduino sketch (`src/arduino/ModularOBDGauge/*.ino/.cpp/.h`, about 3.8 k LOC) for an **Arduino Nano Every**. Hardware design is in KiCad (`src/kicad`, Gerbers included) and the enclosure in OpenSCAD/STL (`src/models`). There is also a laser-cut acrylic front glass.
- **Online simulator:** Wokwi project linked from the README (https://wokwi.com/projects/430523461712229377). The author recommends turning on Demo Mode there because the ECU itself is not simulated.

### 1.2 What it does
It is a 2-inch (52 mm) round gauge pod for cars whose ECU speaks K-line. It cycles through 25 "displayables": live PIDs, computed values, and accumulated trip stats. It also reads readiness monitors, reads and clears DTCs, and has calibration menus. The whole UI runs on two buttons.

- Short press button 2 goes to the next gauge, short press button 1 to the previous one. Long press button 1 changes brightness. Long press button 2 opens settings (README "General usage").
- Settings tree: **History** (erase or adjust accumulated distance/fuel/time), **Brightness** (5 levels), **Gauges** (toggle units per gauge or for all, hide current, show from hidden list, auto hide/show by supported PIDs, "Info" raw hex dump), **Codes** (readiness, read, clear), **Values** (fuel "burn" multiplier, vehicle weight for HP, gear N/V thresholds, gear auto-detect drive cycle, add/remove/edit gear), **Modes** (Loop auto-advance, Demo, Debug, Sniff).

### 1.3 Transport and protocols (`VObd.*`, `VSerial.*`)
- **No ELM327.** The firmware **bit-bangs the K-line at 10 400 baud** in software, timed off `micros()`. Hardware: an LM2903 dual comparator converts 12 V K-line to 5 V logic (6 V and 2.5 V reference dividers), and a 2N3906 PNP pulls the line low when transmitting.
- Protocols: **ISO 9141-2**, **KWP2000 slow init** (5-baud) and **KWP2000 fast init**. There is no CAN.
  - *Slow init:* wait for idle (W0), send address `0x33` at 5 baud, expect sync `0x55` plus key bytes KB1/KB2, wait about 37 ms, send `~KB2`, then expect the inverted address `0xCC`. If KB1 == KB2 (for example `08 08` or `94 94`), it reclassifies the link as ISO 9141.
  - *Fast init:* 25 ms low + 25 ms high wake-up pattern, then StartCommunication `C1 33 F1 81 66`, expecting a positive `0xC1` response.
  - Header formats are chosen from the KB1 bits: 1-byte header with or without a separate length byte, or an address header (`0xC0|len`, target `0x33`, source `0xF1`). ISO 9141 requests use `68 6A F1`.
  - Checksum is the 8-bit sum.
- **Timing constants** come straight from ISO 9141-2 / ISO 14230-2 (W0–W4, P1–P4). The firmware enforces **P3min (55 ms) + 5 ms** between requests and sends a **keep-alive `01 00` request** if more than P3max − 1000 ms (4 s) passes without traffic.
- **Response validation:** checks byte count, the negative response `0x7F` (shows "NACK" plus the NRC byte), the SID echo (`0x40 + mode`), and the PID echo for mode 01. It contains a minimal ISO-15765 single/first-frame header parser. Consecutive frames are ignored ("for now").
- **Modes used:** 01 (current data, plus the 00/20/40 support bitmaps and 01 monitor status), 03 (stored DTCs), 04 (clear).

### 1.4 PIDs supported (`VDisplayables.cpp`, `menu_displayables[]`)
| Displayable | Source |
|---|---|
| Speed | 01 0D |
| RPM | 01 0C (/4) |
| Coolant temp | 01 05 (−40) |
| Intake air temp | 01 0F (−40) |
| Throttle % | 01 11 (×100/255) |
| Engine load % | 01 04 |
| Fuel tank level | 01 2F |
| Fuel burn rate L/h | 01 5E (/20). If missing it is **estimated from MAF**: g/s ÷ 14.7 AFR × 3600 ÷ 740 g/L |
| Intake manifold pressure | 01 0B |
| MAF | 01 10 (/100) |
| A/F equivalence ratio (lambda) | 01 24 (upper 16 bits ×2/65536) |
| Short-term fuel trim B1 | 01 06 (bipolar, ±%) |
| Timing advance | 01 0E (bipolar) |
| O2 B1S1 / B1S2 volts | 01 14 / 01 15 (byte A / 200) |
| Battery volts | **Local ADC**, not OBD (no 01 42) |
| Computed values | Run time, total fuel, total distance, average speed, average economy (L/100 km or MPG), **G-force** (d speed / dt), **wheel horsepower** (m·a·v / 75 using the configured vehicle weight), **gear** and **N/V ratio** (RPM / speed) |

### 1.5 Gauge rendering approach
- Physical output is a **16-LED NeoPixel ring**. 3 LEDs are reserved for status and 13 form the bar. A **TM1637 4-digit 7-segment display** shows the number, and each gauge flashes a 4-character name and unit when selected.
- **Per-segment colour ramps**, declared as 13-character strings per gauge. Examples: coolant `"cccccgggorrrr"` runs cyan (cold) → green → orange → red. RPM `"yyyyyyyyyoorr"` gives a redline zone. Fuel trim `"RRRRRRwGGGGGG"` is red for lean side, white for centre, green for rich.
- **Two bar modes:** *fill-from-zero*, or **centred/bipolar** (fills from the middle toward the value). Bipolar is used for trims, timing, G-force and the O2 voltage swing.
- **Dual-value display:** the bar shows the *average* while a single coloured **"spot" LED** marks the *instantaneous* value. Used for average speed vs current speed and average vs instant economy. This is a compact way to show trend plus now.
- **Status LEDs:** orange means ignition power is off. Blue means connecting, with the lit LED showing which protocol is being tried. Violet/purple means resetting, counting down connection failures. Red counts consecutive request errors. This is a full link-health readout in 3 pixels.
- **Sweep animations** in different colours and directions mark the connection stages (init, key bytes received, ACK, protocol identified).
- **Number formatting** fits 4 digits. It auto-scales with k/M/B suffixes, right-justifies, and uses a unit suffix character (`°`, `%`, `V`).
- **Menu-position ring:** while browsing gauges, the ring shows where you are among the visible items. Gauges are colour-coded by "bank" (group) and gaps mark the wrap-around point. This works as a scroll indicator plus a category legend.

### 1.6 HUD mode
**None.** It is a dedicated physical pod. The closest equivalent is **Loop mode**, which auto-advances to the next visible gauge every 10 s (`LOOP_IDLE_CYCLE_MILLIS`).

### 1.7 Code-level ideas worth borrowing (re-implement, do not copy)
1. **Declarative gauge table.** Each entry carries `{name, unit1, unit2, pid, shift, mask, offset/mult/div for unit1, offset/mult/div for unit2, min/max for unit1, min/max for unit2, decimals, suffix, centred, colour ramp, bank/group}`. Our Dart equivalent is a `PidSpec` / `GaugeSpec` JSON schema. Users and the desktop app can then ship "PID packs" as data rather than code.
2. **Supported-PID discovery drives the UI.** Query `0100`, `0120` and `0140` (and in our case `0160…01C0`), then auto-hide gauges the car doesn't support. Also **auto-enable derived gauges** when their inputs exist, for example fuel rate from MAF + speed when `015E` is missing.
3. **Prioritised polling with per-cycle caching.** Every loop it always polls the inputs that feed the accumulators (speed, fuel rate or MAF), then the visible gauge's PID, and reuses a value already fetched in the same cycle. In our app this becomes a scheduler with tiers: visible gauges get high frequency, logged-only PIDs get lower frequency, and slow PIDs (fuel level, IAT) are polled rarely.
4. **Connection state machine:**
   - 3 consecutive request errors cause a disconnect.
   - 9 total request errors or 3 connection errors cause a revert to protocol auto-scan.
   - Once a protocol is known to work it is **persisted**.
   - When idle, a keep-alive `01 00` is sent.
   - A reset step floods the line with nulls and waits 2.6 s before re-init.
5. **Trip integrators:** distance += v·dt, fuel += rate·dt. A **calibration multiplier** (0.10–10.00) corrects fuel totals against real fill-ups. Users can **adjust or erase** each accumulator.
6. **Signal smoothing:** a first-order filter whose gain is min(dt/1 s, 1), used for G-force and HP. It makes the smoothing time-constant independent of the polling rate.
7. **Learned gear detection:** during a 60 s "learn drive" it builds a histogram of RPM/speed (N/V) ratios, finds local maxima (peaks above a minimum prominence) and stores up to 8 gear thresholds. Users can edit each one. Live gear = nearest stored ratio. This is cheap and works on any car with 010C + 010D.
8. **Wheel-HP estimate** from vehicle mass × acceleration × speed. Crude, but it is a feature users like (Torque-style "dyno").
9. **Demo mode:** every gauge sweeps between its own min and max and reverses direction at random. This is also how the Wokwi simulator is used. We should ship a **built-in ELM327 emulator / replay source** for development, screenshots and app review.
10. **Debug, Info and Sniff modes:** a raw byte dump of the last response, per-gauge raw hex, and a **passive bus listen** through a Y-cable to watch another tool's traffic. For us this means a **raw terminal / protocol console** plus an "ELM monitor" (`ATMA`) capture view for the tuner audience.
11. **Persistence discipline:** a versioned settings blob with per-field sanity checks on load. It saves on ignition-off (a capacitor holds the board up long enough) and **only if more than 10 s of new data exists**, which limits flash wear. For us: versioned settings schema + migrations + crash-safe log flushing.
12. **Readiness decode:** `0101` gives the MIL bit, the DTC count (A & 0x7F), and the spark vs compression monitor set (B bit 3). Each monitor is shown as supported/complete. DTC decode: the top 2 bits select P/C/B/U and the remaining 14 bits are printed as hex.
13. **Lessons from defects (ideas only):**
    - The `#define DISPLAYABLE_ITEM_*` indices **drift from the order of the table rows** from index 12 on. For example, the "INTAKE_AIR_FLOW" index actually points at the throttle row, so the auto-enable logic for burn rate checks the wrong gauges. **Use keyed IDs (enums or maps), not parallel index constants.**
    - MIL is tested with `A & 0xF0`, but the spec bit is `0x80`.
    - A 4-byte buffer is written at index `[4]`.
    - Lesson: unit-test protocol decoders against recorded byte captures.

---

## 2. Motorpedia OBD2 Pro ("TELEMETRÍA PRO")

### 2.1 Source availability
- Reddit post: https://www.reddit.com/r/OBD2/comments/1xte7va/motorpedia_obd2_pro_app_built_by_a_bus_mechanic/ . **Could not be read.** WebFetch was blocked for www.reddit.com and old.reddit.com, and `curl` of the `.json` variants returned HTTP 403 (www) and 302 (old) to a bot wall.
- Web searches for "Motorpedia OBD2 Pro", "Motorpedia" plus OBD/Google Play, and Spanish variants found **no store listing, website or press coverage**. It looks like a very new or small indie app.
- **Therefore:** the feature summary below is based on the UI described from the caller's screenshot, plus UX analysis. **No community feedback could be collected.** When someone can open the thread, check:
  1. Platform(s) and adapter types supported.
  2. Price model.
  3. Refresh rate achieved.
  4. Whether background logging survives screen-off on Android 14+.
  5. What the 8 view styles are.
  6. What the flag and folder icons do.
  7. Complaints about clones or connection drops.

### 2.2 UI inventory (from the screenshot description)
- **Dark theme**, Spanish UI, title "TELEMETRÍA PRO".
- **Top bar, left to right:** HUD toggle, notifications bell, folder (saved sessions/logs **[inference]**), flag (bookmark/event marker or language/region **[unverified]**), and a **red-dot "CSV" record pill** showing logging state.
- **Status banner:** "Telemetría multimarca • 6800 RPM • 105°C" ("multimarca" = multi-brand, i.e. generic OBD2), a **"2º PLANO ON"** chip (background mode on), and the hint text "Tap a dial (8 views) • Tap here to add sensors".
- **Full-width RPM segmented LED bar** on a 0–9000 scale, with redline segments in red. This is the shift-light idiom.
- **2-column grid of cards.** Each card shows a title plus the **PID hex**:
  - `010D` speed
  - `0105` coolant
  - `0104` load
  - `010B` MAP
  - `010F` IAT
  - `0111` throttle
- **Display styles alternate** across cards: an analog needle dial with a red zone, a big numeric with a MIN/MAX row, and a horizontal segmented bar from 0 to 100.
- **No-data state:** "SIN SEÑAL ECU" (no ECU signal) with `--` placeholders instead of zeros.

### 2.3 Why it works
1. **Glanceability under driving and workshop conditions.** Dark background, saturated value colours, red reserved for danger. The RPM bar can be read in peripheral vision like a race shift light.
2. **Honest data states.** Showing `--` with an explicit "no ECU signal" banner avoids the classic OBD-app lie of showing 0 km/h or −40 °C when the link is down. Mechanics trust it.
3. **PID hex on every card.** It signals "real data, no magic" to the technical audience. It makes support and debugging trivial ("my 010B reads wrong"), and it teaches users the protocol.
4. **Direct manipulation over settings.** Tapping a dial cycles through 8 view styles in place, and tapping the banner adds sensors. There is no settings screen in the loop, and the hint text teaches the gestures right in the banner.
5. **Session extremes (MIN/MAX).** A mechanic's core need on a road test is "what was the peak coolant temp or the lowest voltage". Per-card min/max answers that without opening a log.
6. **State always visible.** The recording pill, the background-mode chip and the HUD toggle are all in the chrome, so the user never wonders whether the app is still logging.
7. **Background logging ("2º plano").** Logging continues when the screen is off or another app such as navigation is in front. On Android this needs a foreground service. On iOS it is only reliable with BLE background mode (see §4.3).
8. **Visual variety in one grid.** Alternating dial, numeric and bar styles break up visual monotony and fit each metric's semantics: needle for rate-of-change, numeric for precision, bar for percentages.

### 2.4 What to borrow
- **Per-card view cycling (8 styles).** Proposed set for us:
  1. Analog needle dial with coloured zones
  2. Arc/ring gauge
  3. Big numeric
  4. Numeric + MIN/MAX/AVG row
  5. Horizontal segmented bar
  6. Vertical bar / thermometer
  7. Sparkline (last N seconds)
  8. Segmented LED "shift" strip with a bipolar option for trims
- Persist the chosen style per card, per dashboard page.
- **PID hex label** on every card, optional in a "simple" theme.
- **Min/Max (+avg) tracking** per card per session. Long-press resets it. The values are written into the log header.
- **Full-width RPM shift bar** with a configurable redline and a shift-point flash. Reuse the segment engine for any "bar" PID, with OBDGauge-style per-segment colour ramps.
- **Explicit link states**: per card (`--` + reason) and global (banner: "No adapter", "Adapter OK / no ECU", "ECU OK"). Each needs a different fix, so the states must be distinct.
- **HUD mirror mode**: horizontal flip, high-contrast large type, black background, keep screen awake, max brightness, and a reduced card set.
- **Background mode chip + record pill** in the chrome. One tap starts or stops CSV logging. Logs go to a "folder" of sessions that can be shared or exported to the desktop app.
- **Banner as status + teaching surface**: brand mode, the two key values, and contextual tips.

---

## 3. OBDeleven — https://obdeleven.com/

### 3.1 Company, hardware, apps
- **Hardware generations:**
  - FirstGen (white, Android-only, VAG)
  - **NextGen / OBDeleven 2**
  - **OBDeleven 3**: better Bluetooth module and CPU, more diagnostic interfaces, automatic ignition detection, and a smart sleep mode so it can stay plugged in 24/7 (https://obdeleven.com/nextgen-vs-obdeleven-3).
- **Brands:** VW Group (VW, Audi, Škoda, SEAT/CUPRA, Lamborghini, Bentley), BMW/MINI/Rolls-Royce, Toyota/Lexus. OBDeleven 3 adds **US-built Ford** and **Mercedes-Benz** (Mercedes added April 2026, OBDeleven 3 only). Other brands get basic OBD2 (https://obdeleven.com/nextgen-vs-obdeleven-3; https://obdeleven.com/).
- **Apps:** the "OBDeleven" app (all licensed brands) and the legacy "OBDeleven VAG" app (FirstGen and Lifetime-VAG holders) (https://obdeleven.com/pricing-changes-july-2025; https://support.obdeleven.com/en/articles/9979393-what-is-advanced-diagnostics).
- **ELM327 support:** the iOS listing says an ELM327 gives **basic OBD2 diagnostics only**. Full functionality requires OBDeleven 3. Requires iOS 17+ (https://apps.apple.com/us/app/-/id1643119107).
- **CarPlay / Android Auto:** with OBDeleven 3 it projects live OBD2 data (RPM, coolant, battery voltage), scan history, maintenance reminders (CarPlay only) and battery status (Android Auto only) (https://obdeleven.com/how-to-use-obdeleven-on-carplay-or-android-auto).

### 3.2 Business model
- **Three layers: hardware + plan + consumable credits.**
  - **FREE** comes with every device: unlimited advanced diagnostics for licensed brands; One-Click Apps paid with credits.
  - **PRO** adds VAG manual coding and adaptations plus priority support.
  - **ULTIMATE** adds near-unlimited One-Click Apps (fair use), **OCAbuilder** (build your own One-Click Apps) and **RAW data** access (https://obdeleven.com/nextgen-vs-obdeleven-3; https://obdeleven.com/features).
- **July 2025 repricing:** "PRO VAG"/"ULTIMATE VAG" became brand-agnostic PRO/ULTIMATE. Plans run 12/24/36 months, with bigger discounts for longer terms. The PRO pack includes **100 credits**. **OBDeleven 3 + 200 credits = €114.99** with no plan required. Lifetime VAG PRO (FirstGen) did not convert (https://obdeleven.com/pricing-changes-july-2025).
- **Prices:**
  - iOS in-app purchases: 10 credits $3.99, 100 credits $29.99, 500 credits $90.99; PRO $69.99; ULTIMATE $239.99; plus "Shadowing Credits" bundles (1 000 / 5 000 / 10 000 for $34.99 / $139.99 / $269.99, purpose **[unverified]**) (https://apps.apple.com/us/app/-/id1643119107).
  - A third-party review estimates PRO at about $60/yr and ULTIMATE at about $190/yr, says most apps cost **1–10 credits**, and puts extra credits at about $15–18 per 100 (https://obdadvisor.com/obdeleven-pro-vs-ultimate/ — affiliate site, internally inconsistent in places).
  - Credits activate One-Click Apps only (service reset, comfort unlocks, retrofits). They are **not** needed for diagnostics, manual coding, adaptations or SFD unlock. Unused credits can be refunded within 30 days, and they don't expire while the account is active (https://support.obdeleven.com/en/articles/5605414-will-i-need-credits).
  - When a plan lapses, the device reverts to FREE and loses manual coding, SFD unlock and unlimited One-Click Apps (https://obdadvisor.com/obdeleven-pro-vs-ultimate/).
- **Licensing as a moat:** OBDeleven markets itself as **officially licensed** by VW Group (SFD tokens come from VW servers) and lists BMW/Toyota/Ford/Mercedes as "licensed brands" (https://obdeleven.com/what-is-sfd2-unlock; https://obdeleven.com/introducing-ai-fault-explanations).
- **Lessons:** hardware is the entry ticket, the subscription buys capability tiers, and credits monetise one-off "wow" mods. The credit system draws user criticism: some apps charge for features the car can't support (https://iamcarhacker.com/obdeleven-guide-and-review/).

### 3.3 Feature taxonomy with technical mechanism and ELM327 feasibility

Legend for "Generic adapter?":
- **Yes** = works with ELM327 v1.4+ clones in practice.
- **STN** = needs a good-quality adapter (OBDLink/STN, vLinker), mainly for multi-frame **sending**, long timeouts or extended CAN addressing.
- **Prop.** = needs proprietary hardware or a backend.
- **Gated** = needs manufacturer authorisation. We will not bypass these.

Service IDs: OBD modes per SAE J1979, UDS per ISO 14229, KWP2000 per ISO 14230-3. VAG-specific details come from common practice and are **[inference]** where marked.

#### Diagnostics
| Feature | What it does technically | Generic adapter? |
|---|---|---|
| Read & clear faults (advanced) | Scans **every module**, not just the engine. UDS: `0x19 ReadDTCInformation` (sub-function `0x02` reportDTCByStatusMask; plus snapshot/extended-data sub-functions) and `0x14 ClearDiagnosticInformation`. KWP-era modules: `0x18 ReadDTCByStatus` / `0x14`. Older VAG (≈2008–2015 PQ/MLB) runs KWP2000 over **VW TP2.0** on CAN; pre-2005 VAG uses **KW1281** on K-line. Module discovery uses a per-brand address table plus the gateway installation list. Output includes freeze frame, a Google link per code, and AI explanations (https://iamcarhacker.com/obdeleven-guide-and-review/; https://support.obdeleven.com/en/articles/9979393-what-is-advanced-diagnostics). | **Yes for UDS on ISO-15765** (`ATSH` to set the request ID, `ATCRA` to filter the response ID). **Hard for TP2.0**: channel setup, keep-alive and ACK timing are fragile on ELM, better on STN. **No for KW1281** (ELM327 doesn't implement it). |
| Live data | OBD: `01` PIDs. Enhanced: UDS `0x22 ReadDataByIdentifier` with manufacturer DIDs, or KWP `0x21 ReadDataByLocalIdentifier` / VAG measuring blocks. Labels and scaling come from the vendor's database (ODX/label files). | **Yes**. The limiting factor is the **DID database**, not the adapter. |
| Battery status | Voltage (ELM `ATRV` or `01 42`), plus on VAG/BMW the battery monitoring sensor and energy-management values read via `0x22`. | Yes (voltage). Enhanced values need the DID database. |
| Freeze frame data | OBD `02` (freeze frame of PIDs), UDS `0x19 04` (DTC snapshot record). | Yes |
| Output tests | Actuator tests (fans, wipers, lamps, gauges). UDS `0x2F InputOutputControlByIdentifier` and/or `0x31 RoutineControl`, usually after `0x10 03` extended session, sometimes `0x27`. Listed as working on FREE (https://iamcarhacker.com/obdeleven-guide-and-review/). SFD-blocked on 2020+ VAG. | **Yes** for short frames. Needs a confirm and safety interlock UI. Gated on SFD modules. |
| Charts | Live data plotted over time. Graphing, logging and replay of boost, fuel pressure, misfires and lambda (https://iamcarhacker.com/obdeleven-guide-and-review/). | Yes (app side) |
| Gauges | Dial/digital widgets on live data, also projected to CarPlay/Android Auto. | Yes |
| Car inspection | Aggregated health report: full scan, faults, **mileage consistency across modules** (cluster vs ECU vs ABS stored odometers) for used-car checks **[inference, partly confirmed]** (https://obdeleven.com/pricing-changes-july-2025; https://iamcarhacker.com/obdeleven-guide-and-review/). | Mostly yes with a DID database. The value is in the report UX. |
| Emissions readiness check | OBD `01 01` (monitor status since clear) and `01 41` (this drive cycle). OBD Fusion adds per-US-state pass rules. | Yes |
| Remote car | Shows range, fuel level and charging status remotely (iOS notes 2.12–2.14) (https://apps.apple.com/us/app/-/id1643119107). Mechanism **[unverified]**: likely data cached by the always-plugged OBDeleven 3 and synced through the phone, or an OEM connected-services API. | **Prop.** (always-on dongle) or OEM API |
| EV & hybrid battery check | HV battery SOC/SOH, cell voltages and temperatures via manufacturer `0x22` DIDs from the BMS. VW Group EV check added Oct 2025, BMW out of beta (https://apps.apple.com/us/app/-/id1643119107). | Yes **if** you have the DIDs. Long multi-frame responses need good ISO-TP flow control (STN is better). |
| Crash check | Reads airbag/SRS module crash records and crash-related faults to flag accident history **[inference]**. Uses `0x19` plus manufacturer `0x22` crash-data DIDs. Reading only. Clearing crash data is not offered and is often impossible without replacing the module. | Read: yes with DIDs. Never clear. |

#### Service
| Feature | What it does technically | Generic adapter? |
|---|---|---|
| Identification by VIN | OBD `09 02`, or UDS `0x22 F190`. VIN decoding (WMI/VDS/model year) picks the brand profile and module map. | Yes |
| SFD unlock | VW **Schutz der FahrzeugDiagnose**: per-ECU protection from MY2020 (MQB-evo and later) that blocks coding, adaptations, basic settings, actuator tests and some programming. Reading DTCs, measuring values and identification stay open. The unlock is **temporary**. OBDeleven requests a **token from VW's servers** tied to the ECU, which requires a verified account with 2FA and personal data per the VW AG agreement, plus a PRO/ULTIMATE plan. Not available in China. **SFD2** (≈2024+) needs manufacturer cryptographic signing, and no third-party tool currently unlocks it (https://support.obdeleven.com/en/articles/5685826-how-to-unlock-sfd-protected-control-units-on-ios; https://www.vag-coding.net/tutorials-information/vcds-what-is-sfd-protection/; https://obdeleven.com/what-is-sfd2-unlock). | **Gated.** Only via a licensed backend. **We will not attempt a bypass.** Detect SFD status and explain it instead. |
| Control unit information | UDS identification DIDs: `F187` spare part no., `F189` SW version, `F191` HW part no., `F197` system name, `F18C` serial, `F19E`/`F1A2` ASAM/ODX dataset ID/version (VW usage **[inference]**). KWP: `0x1A ReadECUIdentification`. | Yes |
| Control unit reset | UDS `0x11 ECUReset` (0x01 hard, 0x03 soft). KWP `0x11`. | Yes. Gated on some SFD modules. |
| Diagnostic service change | **[inference]** Selects the diagnostic session/service level: UDS `0x10 DiagnosticSessionControl` (0x01 default, 0x02 programming, 0x03 extended, plus OEM-specific sessions), and possibly switches the transport (UDS vs KWP/TP2.0) for dual-stack modules. | Yes (0x10) |
| Security access | UDS `0x27` seed/key. On VAG, "login codes" for KWP-era modules and seed-key algorithms per module for UDS. The algorithms are proprietary, and some keys are public folklore. Needed before some adaptations, basic settings and EEPROM writes. | Adapter-agnostic. **Legal/ethical gating**: use only documented and owner-legitimate codes. Never implement immobiliser/key/odometer functions. |
| Vehicle backup | Reads identification, coding and adaptation values of every module and stores them (cloud for OBDeleven), so they can be restored after a bad change **[inference]**. | Yes (reads). Restore uses writes, see Coding. |
| History log | Per-change journal of old value → new value, so a coding change can be copied back and undone (https://iamcarhacker.com/obdeleven-guide-and-review/). Also scan history. | Yes (app side). **We should do this locally and automatically.** |
| Vehicle information | VIN decode, equipment/PR codes (VAG), mileage, build data. Some from DIDs and some from the vendor's backend. | Partly |
| Trip tracker | Phone GPS trips, with OBDeleven 3 pairing so only trips in this car are recorded. Week/month/year comparisons (https://apps.apple.com/us/app/-/id1643119107). | Yes (phone GPS + adapter presence) |
| Maintenance reminders | **User-defined** tasks (preset or custom) with last date/mileage and an interval. Mileage auto-filled from the last scan. Not read from the car's service-interval ECU (https://support.obdeleven.com/en/articles/12153051-what-are-maintenance-reminders). | Yes |
| Car compare | Compare cars, e.g. coding or equipment **[unverified]**. Possibly a comparison of scans or specs between garage vehicles. | — |
| Car alerts | OBDeleven 3 stays plugged in, **monitors fault codes in the background** and pushes a notification when a DTC appears or disappears. Details require a full scan. Works on the FREE plan (https://support.obdeleven.com/en/articles/14494211-what-are-car-alerts). | **Prop.** (needs a low-power always-on dongle). Generic ELM327s drain the battery and don't sleep or wake reliably. |

#### Modifications
| Feature | What it does technically | Generic adapter? |
|---|---|---|
| One-Click Apps | Pre-packaged **scripts** of reads, bit changes and writes (coding bits, adaptation values) that enable or disable features such as needle sweep, seatbelt chime and auto-lock speed. Each one checks preconditions and backs up. Paid with credits, or unlimited on ULTIMATE. OCAbuilder (ULTIMATE) lets users author them (https://obdeleven.com/features; https://support.obdeleven.com/en/articles/5605414-will-i-need-credits). | Writes usually exceed 7 bytes, so they need **multi-frame ISO-TP transmit**. Plain ELM327 cannot send multi-frame messages natively; STN (`STPX`) and similar can. In practice: **STN-class adapter.** |
| Coding (VAG long coding) | Read the coding DID (VW UDS DID `0x0600` **[inference, widely used]**) or the KWP coding. A **byte/bit editor with labels** shows the meaning of each bit, then writes with UDS `0x2E WriteDataByIdentifier` (KWP: `0x3B WriteDataByLocalIdentifier`), usually in session `0x10 03`, sometimes after `0x27`. Requires label files describing the bits per part number. | STN-class (multi-frame write). Gated on SFD modules. |
| Adaptations | Read/write named channel values (VAG: per-module adaptation DIDs, many with enumerated values). `0x22`/`0x2E` in extended session, some need `0x27`. | STN-class, gated on SFD |
| Basic settings | Run calibration/learning routines (throttle body adaptation, EPB service position, steering angle, DSG basic settings). UDS `0x31 RoutineControl` (start 0x01 / stop 0x02 / results 0x03). KWP `0x31` StartRoutineByLocalIdentifier / VAG basic-settings groups. | Yes for short frames. **Safety-critical** (vehicle conditions, ignition, battery support). Gated on SFD. |
| Gateway coding | Edits the gateway's **installation list** (the bitmap of modules the gateway expects) and other J533 coding, e.g. after retrofits. Same mechanism as coding. | STN-class |
| EEPROM coding | Direct memory read/write on older modules (e.g. clusters). Most likely KWP/UDS `0x23 ReadMemoryByAddress` / `0x3D WriteMemoryByAddress` **[inference]**. Android only (https://obdadvisor.com/obdeleven-pro-vs-ultimate/). | Technically possible. **High brick risk.** Do not ship. |

### 3.4 Manufacturer-gated or sensitive areas (we will not bypass)
- **VW SFD / SFD2.** Unlock only via a licensed backend token flow. If we ever add VAG writes, show "SFD protected — locked" read-only status and explain why (https://www.vag-coding.net/tutorials-information/vcds-what-is-sfd-protection/).
- **FCA Secure Gateway (2018+)** and similar OEM gateways: writes and DTC clears need an authorised tool and account (AutoAuth-style) **[from general knowledge]**. Same treatment as SFD.
- **Never implement:** immobiliser/key programming, odometer/mileage changes, emissions-control defeat (EGR/DPF/SCR delete maps), or airbag crash-data clearing. These are illegal in many places and a liability.
- **ECU flashing ("tuning")** uses `0x34/0x36/0x37` download, seed-key, checksums and dataset signatures. The EU and US treat emissions tampering as a serious offence. Treat any "tuner" scope as a separate, opt-in, legally reviewed track. A safe "tuner" scope is: logging, dashboards, performance timing, readiness checks, and maybe parameter viewing.

### 3.5 Pain points users report (OBDeleven)
- Connection drops or failures and slow full scans (30–50 modules on large Audis). Non-VAG cars get too little live data. Device-generation confusion (FirstGen Android-only). Live data is buried too many taps deep (https://apps.apple.com/us/app/-/id1643119107; https://iamcarhacker.com/obdeleven-guide-and-review/).
- SFD2 cars (2024+) can't be coded. BMW has no manual coding. Ford support is limited to US-built cars on OBDeleven 3. Credits feel nickel-and-dime (https://obdadvisor.com/obdeleven-pro-vs-ultimate/).
- Users praised AI fault explanations: plain language plus severity and a fix list, built from DTC + freeze frame + manufacturer context. Free, but limited to licensed brands (https://obdeleven.com/introducing-ai-fault-explanations).

---

## 4. Market scan: Car Scanner, Torque Pro, OBD Fusion, Infocar

### 4.1 Snapshot
- **Car Scanner ELM OBD2** (Android 10M+ installs, 4.7★ from about 360K reviews):
  - Custom dashboards and **HUD mode**, DTCs with freeze frame and **Mode 06**, all-sensor view, readiness.
  - **Custom/extended PIDs** and **brand connection profiles** (Toyota, GM, Ford, Nissan, Hyundai/Kia, Mazda, Subaru, VAG).
  - 0-60/0-100 timer, trip computer and fuel statistics.
  - **Coding** for VAG (MQB, PQ26, MLB-evo), Toyota/Lexus CAN and some Renault/Dacia.
  - Wi-Fi/BT/BLE and recently USB.
  - Free with ads and in-app purchases.
  - Sources: https://play.google.com/store/apps/details?id=com.ovz.carscanner ; https://www.carscanner.info/
- **Torque Pro** (Android only, $4.95 one-time, plugins about $1–3):
  - Drag-and-drop dials/graphs/maps, custom PIDs by hex with alarm thresholds, manufacturer plugins, GPS trip logging with CSV export and replay.
  - Criticised as having a 2012-era UI, a steep setup, needing **Bluetooth Classic only**, and friction with Android 14/15 permissions and background limits.
  - Several unrelated iOS apps use the "Torque Pro" name.
  - Source: https://obdadvisor.com/torque-pro-review/
- **OBD Fusion** (iOS/Android, about $9–10 + **enhanced-diagnostics packs about $14 each** for Ford/Mazda/Nissan/FCA):
  - Custom dashboards, Mode 06, CSV logging and playback, state-by-state emissions readiness, MPG/L/100 km, custom PID equations.
  - Requests: GPX export, trip merging and editing.
  - Requires Wi-Fi or BLE on iOS.
  - Source: https://apps.apple.com/ch/app/obd-fusion/id650684932
- **Infocar** (freemium + subscriptions: PRO from $3.99/3 mo to $23.99 forever; "Manufacturer Data Plus" $12.99/mo–$69.99/yr):
  - Driving style score, trip records with event maps (speeding, hard braking), replay, Excel export, manufacturer diagnosis per ECU with 3 severity levels, 800+ sensors, HUD, maintenance and expense tracking.
  - Complaints: no auto-connect on iOS (the developer suggests a Shortcuts automation), freezes while flipping screens, wrong computed values when engine displacement is missing, a request for TPMS display.
  - Source: https://apps.apple.com/us/app/-/id1447599519

### 4.2 Top 10 most-requested features
Synthesised from the listings and reviews above plus general market knowledge.
1. **Reliable connect / auto-reconnect** that doesn't need babysitting: auto-connect on ignition, survive screen-off, clear error states.
2. **Customisable dashboards**: multiple pages, many gauge styles, per-gauge alarms, landscape and portrait.
3. **Complete DTC handling**: stored/pending/permanent codes, freeze frame, clear with a report, **plain-language explanations and severity** (AI explanations are the 2025–26 trend).
4. **Enhanced / manufacturer data**: ABS/SRS/TCM codes, transmission temp, TPMS, DPF soot/regen status, EV battery SOH. This is the most common paid upsell.
5. **Logging + export + replay**: CSV, GPS overlay, GPX, PDF reports, log replay on desktop.
6. **Trip computer / fuel economy** with calibration (displacement, fuel type, correction factor) and expense tracking.
7. **Performance tools**: 0–60/0–100, ¼ mile, braking distance, HP/torque estimates, shift light.
8. **HUD mirror mode** and **CarPlay / Android Auto** projection.
9. **Emissions readiness / smog-check prediction** and Mode 06 test results.
10. **Service functions and coding**: oil-service reset, battery registration, EPB service mode, DPF regen, throttle relearn, brand comfort coding. Plus **multi-vehicle garage by VIN** and maintenance reminders.

### 4.3 Common pain points and their technical causes
- **Clone adapters.**
  - "v2.1" single-chip clones (often Jieli-family MCUs running software CAN) have buggy or incomplete firmware: missing commands, distorted or dropped data, CAN errors. v1.5 clones are often more reliable. Version strings and chip markings are faked (https://www.cnx-software.com/2022/08/27/beware-of-fake-elm327-obd-ii-bluetooth-adapters/).
  - Warning signs: units under about $10, "mini" in the name, MAC addresses starting 11:22:33 or 00:00:00, certain brand names. Coding and service functions need a high-quality adapter (https://www.carscanner.info/?p=40).
  - **Design response:** adapter self-test and capability probe (ATI, AT@1, STI/STDI, protocol support, `ATCAF0`/`ATFCSM` behaviour, multi-PID response, latency). Grade the adapter (Clone-basic / Good ELM / STN-class) and gate features by that grade.
- **iOS and Bluetooth Classic.**
  - iOS apps can't use Bluetooth Classic SPP unless the accessory is **MFi** (External Accessory framework). So ELM327 adapters on iPhone must be **BLE or Wi-Fi**. The MFi exceptions are OBDLink MX+ and vLinker FS/MS (https://www.obdautodoctor.com/help/articles/supported-obd-adapters/; https://inthehand.com/2022/12/15/12-days-of-bluetooth-6-bluetooth-classic-on-ios/).
  - Wi-Fi adapters can break cellular internet while connected (https://www.carscanner.info/?p=40).
  - BLE adapters expose vendor-specific UART service/characteristic UUIDs (some apps require you to enter them manually), so we need **GATT auto-discovery** of a notify+write characteristic pair.
- **Throughput.**
  - Classic BT is faster than BLE on Android (https://www.carscanner.info/?p=40).
  - Optimisations from general practice:
    - multi-PID requests (up to 6 PIDs per Mode 01 request on CAN)
    - the "expected responses" digit (`010C1`) to skip timeouts
    - `ATAT1/2` adaptive timing
    - `ATH0`, `ATS0` and echo off
    - priority scheduling
  - Show the live **Hz** so users can see the effect.
- **Background execution.** Android 14/15 restricts background Bluetooth sessions (https://obdadvisor.com/torque-pro-review/), so a **foreground service** is required. iOS can't auto-launch an app when the adapter connects (the Infocar workaround is Shortcuts), and only BLE (`bluetooth-central` background mode) keeps talking in the background. Wi-Fi sockets get suspended.
- **Wrong derived values** (economy, HP) when car parameters are missing, so ask for or decode the parameters and expose a calibration multiplier (OBDGauge pattern).
- **Paywall fatigue.** Subscriptions and credits draw complaints. Torque's one-time price is praised.
- **Gated vehicles**: SFD2, SGW and similar.

---

## 5. Implications for EFI2000 (Flutter, Android + iOS + desktop)

### 5.1 Architecture notes
- **Transport abstraction** `ObdLink`, with these implementations:
  - Android Bluetooth Classic (RFCOMM/SPP UUID `00001101-0000-1000-8000-00805F9B34FB` via a platform channel or plugin)
  - BLE (CoreBluetooth/Android GATT, e.g. through `flutter_blue_plus`), with UART characteristic auto-discovery
  - Wi-Fi TCP (commonly `192.168.0.10:35000`)
  - Desktop USB serial
  - **Emulator/replay** (from recorded CSV/raw logs)
- **Protocol layers:** ELM/STN command layer → ISO-TP framing helpers (needed for STN `STPX` or manual framing) → OBD (J1979) service → UDS/KWP service → brand profiles (module address maps, DID/label packs as data files).
- **Declarative PID/gauge packs** (JSON) shared by mobile and desktop. Formulas follow Torque-style equations (`A`, `B`, `(A*256+B)/4`). The OBDGauge two-unit scaling and ranges go into the schema.
- **Scheduler** with tiers (visible / logged / slow), per-cycle caching, keep-alive, error counters and auto-recovery (OBDGauge state machine).
- **Local-first storage**: sessions (CSV + JSON header containing VIN, adapter grade, PID list, min/max), garage profiles by VIN, an automatic change journal before any write. The desktop app consumes the same files: drag-and-drop or LAN sync, no cloud required.

### 5.2 Recommended feature tiers

**MVP**
- Connection: Android Classic + BLE + Wi-Fi; iOS BLE + Wi-Fi. Adapter probe/grade. Protocol auto-detect with persistence. Keep-alive and reconnect. **Demo/emulator mode.**
- Supported-PID discovery and auto-hide.
- Dashboard: 2-column cards with PID hex labels, 4 view styles (needle, big numeric + MIN/MAX, segmented bar, sparkline), full-width RPM shift bar, explicit no-signal states, metric/imperial, dark theme.
- DTCs: `03` / `07` / `0A` read, `04` clear with confirm, `02` freeze frame, readiness (`0101` / `0141`), VIN (`0902`), offline DTC description database.
- CSV logging with record pill and session min/max.
- Raw terminal (AT/hex console).

**v1**
- All 8 view styles per card. Multi-page layout editor. Alarms/thresholds (bell). **HUD mirror mode.**
- **Background logging** (Android foreground service; iOS BLE background) with a status chip.
- Derived values: fuel rate from MAF, trip computer with calibration factor, avg/instant economy (OBDGauge spot-marker idea), G-force (OBD + phone IMU), HP estimate, **learned gear detection**.
- Multi-PID batching and live Hz readout.
- Custom PIDs/equations and importable PID packs.
- Mode 06. PDF/HTML scan report. GPS track + GPX. Log replay. **Desktop companion** for analysis and replay.
- Garage by VIN. Maintenance reminders. 0–100 / braking timers.

**Later**
- UDS multi-module scan (`0x19` / `0x14`) via brand address maps.
- Enhanced `0x22` DID packs (start with one brand).
- ECU identification (F187/F189/F191…).
- **Read-only** coding/adaptation viewer with labels.
- Then **gated writes** (`0x2E`, `0x31` basic settings, `0x2F` output tests, `0x11` reset), only on STN-class adapters, with a battery-voltage check, automatic backup and an undo journal.
- Service functions (oil reset, battery registration, EPB, DPF regen).
- CarPlay / Android Auto.
- AI/LLM fault explanations (local-first if possible).
- Car alerts only if we ever ship our own always-on hardware.

**Never / separate legal track**
- SFD/SFD2/SGW bypass, immobiliser/odometer changes, EEPROM writes, emissions-defeat tuning.
- ECU flashing would be a separate, legally reviewed project.

---

## 6. Source index
- OBDGauge repo: https://github.com/tealvince/OBDGauge ; Wokwi sim: https://wokwi.com/projects/430523461712229377
- Motorpedia Reddit post (not retrievable): https://www.reddit.com/r/OBD2/comments/1xte7va/motorpedia_obd2_pro_app_built_by_a_bus_mechanic/
- OBDeleven: https://obdeleven.com/ · https://obdeleven.com/plans · https://obdeleven.com/features · https://obdeleven.com/diagnostics · https://obdeleven.com/pricing-changes-july-2025 · https://obdeleven.com/nextgen-vs-obdeleven-3 · https://obdeleven.com/what-is-sfd2-unlock · https://obdeleven.com/how-to-use-obdeleven-on-carplay-or-android-auto · https://obdeleven.com/introducing-ai-fault-explanations
- OBDeleven support: https://support.obdeleven.com/en/articles/5685826-how-to-unlock-sfd-protected-control-units-on-ios · https://support.obdeleven.com/en/articles/14494211-what-are-car-alerts · https://support.obdeleven.com/en/articles/12153051-what-are-maintenance-reminders · https://support.obdeleven.com/en/articles/9979393-what-is-advanced-diagnostics · https://support.obdeleven.com/en/articles/5605414-will-i-need-credits
- OBDeleven iOS listing: https://apps.apple.com/us/app/-/id1643119107
- Third-party on OBDeleven/SFD: https://obdadvisor.com/obdeleven-pro-vs-ultimate/ · https://iamcarhacker.com/obdeleven-guide-and-review/ · https://www.vag-coding.net/tutorials-information/vcds-what-is-sfd-protection/
- Market apps: https://play.google.com/store/apps/details?id=com.ovz.carscanner · https://www.carscanner.info/ · https://obdadvisor.com/torque-pro-review/ · https://apps.apple.com/ch/app/obd-fusion/id650684932 · https://apps.apple.com/us/app/-/id1447599519
- Adapters / iOS Bluetooth: https://www.obdautodoctor.com/help/articles/supported-obd-adapters/ · https://www.carscanner.info/?p=40 · https://www.cnx-software.com/2022/08/27/beware-of-fake-elm327-obd-ii-bluetooth-adapters/ · https://inthehand.com/2022/12/15/12-days-of-bluetooth-6-bluetooth-classic-on-ios/
