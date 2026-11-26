# Revline changelog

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
