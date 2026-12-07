# Awesome-automotive-can-id: assessment for Revline

Source: https://github.com/walladanger/awesome-automotive-can-id (a fork of `iDoka/awesome-automotive-can-id`), a curated index of CAN-bus ID/payload databases across ~30 brands. Assessed 2026-12-07.

Licence of the index itself: MIT (per `license` file). The *linked* resources each carry their own licence (or none) — the table below is what matters.

## What the list actually is

Two things to keep separate:

1. **Raw CAN signal data** — message IDs + payload layouts for *decoding* values (wheel speed, steering angle, doors, climate). Most of this list is this.
2. **Diagnostic data** — ECU request/response addresses + UDS DIDs for *scanning modules* (identification, coding, faults). Only some entries have this.

Revline's module scan is the second kind. The single best source for it turned out to be `commaai/opendbc`, which ships a working, MIT-licensed UDS/ECU-address layer (see `opendbc-diagnostic-addresses.md`).

## Tiers

### Tier 1 — usable now (permissive licence, machine-readable)

| Source | Format | Licence | Covers |
|---|---|---|---|
| commaai/opendbc | DBC + UDS/ECU-address Python | MIT | Toyota, Honda, Hyundai, GM, Ford, Subaru, Mazda, VW, Chrysler, Nissan, + diagnostic layer |
| joshwardell/model3dbc | DBC | MIT | Tesla Model 3 |
| rnd-ash/W203-canbus | C++ + frames | MIT | Mercedes W203/W209/W211/W219 |
| latonita/jeep-canbus | code + data | MIT | Chrysler Jeep |
| v-ivanyshyn/parse_can_logs | markdown | MIT | VW drivetrain CAN IDs |

### Tier 2 — usable format, copyleft (research-only, do not vendor)

| Source | Licence | Covers |
|---|---|---|
| dalathegreat/leaf_can_bus_messages | GPL-3.0 | Nissan Leaf (DBC) |
| vtl/volvo-ddd | GPL-3.0 | Volvo XC70 (`.h`) |
| olegel/VolvoCan | LGPL-2.1 | Volvo XC90 modules |

### Tier 3 — no licence (reference only; re-derive, do not copy)

Format-good but unlicensed. Usable only as a guide to re-derive IDs from scratch (the clean-room approach Revline already uses):

- karlyamashita/common_libraries — the largest `.h` collection (GM/Ford/Chrysler/Toyota/VW CAN-ID headers)
- majbthrd/MazdaCANbus, EricTurner3/s550-canbus (Ford Mustang), P1kachu/talking-with-cars (multi), bri3d/MQBSimosLogVariables (VW MQB), spot2000/MEB (VW EV), equinox311/open-can-db (Mini/Subaru XLSX), afreiday/2016-wrx-can-ids (Subaru), tylerwatt12/VelosterCANBus (Hyundai), HbirdJ/CAN-Translator (Toyota Prius)

### Tier 4 — not usable as data

- **RU blog/forum posts** (drive2.ru, habr.com): Hyundai Solaris, Jaguar XJ, Land Rover, Range Rover, Lexus RX, Mitsubishi Lancer, Skoda Octavia, Citroën C5 X7, Suzuki, Tank — text-only, region/login-gated, no downloadable DB.
- **Empty sections:** Acura, Lotus, SAAB, Porsche, Seat, DS.
- **Google Sheets** (GM LAN bible, Mazda, Tesla S/X, Nissan, VW MK5, Volvo P3, BMW Motorrad, Ducati): content but no licence, manual export.

## opendbc inventory (the part we cloned)

Cloned to `../opendbc` (a sibling of this repo, at `D:\Car Data Dump\opendbc`; MIT, commit 7ee5b97, ~43 MB). Structure:

- `opendbc/dbc/generator/<brand>/*.dbc` — 61 DBC files: Honda 31, Subaru 7, Toyota 7, Chrysler 4, Hyundai 4, Nissan 3, VW 3, GM 2. Ford/Tesla/Rivian are in Python/CAD form rather than `.dbc`.
- `opendbc/car/uds.py` — UDS service/session/DID enums (39 KB).
- `opendbc/car/ecu_addrs.py` — generic ECU discovery sweep.
- `opendbc/car/isotp.py` — ISO-TP transport.
- `opendbc/car/fw_query_definitions.py` — standard VIN addresses + UDS/KWP/OBD queries + per-brand `FwQueryConfig`.

## Recommendation

1. Adapt opendbc's diagnostic layer (`ecu_addrs.py` + `uds.py` + `fw_query_definitions.py`) to generalise Revline's VW-only module scan — MIT, so it can be used directly with attribution.
2. Treat Tier 2/3 as reference only; re-derive any IDs rather than vendoring unlicensed data.
3. The DBC files are a bonus for a future custom-PID / enhanced-live-data feature — but note that's a *signal decode* feature, not a module scan.

The extracted diagnostic reference (addresses + DIDs) is in `opendbc-diagnostic-addresses.md`.
