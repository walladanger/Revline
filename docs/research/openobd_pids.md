# OpenOBD: every supported Service $01/$02 PID, with formula

Source: `app/src/main/java/io/github/foadsf/openobd/obd/Pids.kt` (repo Foadsf/OpenOBD, commit a269071, GPL-3.0).
These are facts taken from SAE J1979 as OpenOBD implements them. The table is written out again here, not copied from the source.

Notation: A, B, C, D, E are the data bytes after the PID byte (for example `41 0C [A] [B]`).
`AB` = 256·A + B. `s16(AB)` = AB read as a two's-complement signed 16-bit number.
"Gauge" is the arc range in SI units (`min..max`). "-" means not gaugeable (min = max = 0), so the PID appears only in the "All sensors" list, the Vehicle › Status card or the freeze frame.
"dp" = decimal places in the display text. Values are stored in metric. Imperial converts only these units, for display: km/h→mph ×0.621371, km→mi ×0.621371, °C→°F (×9/5+32), kPa→psi ×0.145038, L/h→gal/h ×0.264172.

The app defines 101 PIDs: 77 explicit entries plus 3 × 8 generated O₂-sensor entries.
Any other PID the car reports appears as "PID xx" with its raw hex bytes (`pidInfo()` fallback, Pids.kt:199-201).

Meta PIDs are excluded from the live lists (`META`, Pids.kt:194): 00, 01, 02, 20, 40, 41, 60, 80, A0, C0, E0.
- 00/20/40/…/E0 are support bitmaps.
- 01 and 41 are decoded separately as readiness (Monitors.kt).
- 02 is the freeze-frame DTC, used only as `020200` in Service $02.

| PID | Name (as shown) | Unit | Gauge | Formula / decode | dp |
|---|---|---|---|---|---|
| 03 | Fuel system status | text | - | A (and B if B≠0) mapped: 0 "—", 1 Open loop (warming up), 2 Closed loop, 4 Open loop (load/decel), 8 Open loop (fault), 16 Closed loop (sensor fault), else "Code n". Shown as "A / B" | - |
| 04 | Engine load | % | 0..100 | A·100/255 | 1 |
| 05 | Coolant temperature | °C | -40..130 | A − 40 | 0 |
| 06 | Short-term fuel trim B1 | % | -25..25 | (A − 128)·100/128 | 1 |
| 07 | Long-term fuel trim B1 | % | -25..25 | (A − 128)·100/128 | 1 |
| 08 | Short-term fuel trim B2 | % | -25..25 | (A − 128)·100/128 | 1 |
| 09 | Long-term fuel trim B2 | % | -25..25 | (A − 128)·100/128 | 1 |
| 0A | Fuel pressure | kPa | 0..765 | 3·A | 0 |
| 0B | Intake manifold pressure | kPa | 0..255 | A | 0 |
| 0C | Engine speed | rpm | 0..8000 | AB/4 | 0 |
| 0D | Vehicle speed | km/h | 0..220 | A | 0 |
| 0E | Timing advance | ° | -64..64 | A/2 − 64 | 1 |
| 0F | Intake air temperature | °C | -40..100 | A − 40 | 0 |
| 10 | Mass air flow | g/s | 0..300 | AB/100 | 2 |
| 11 | Throttle position | % | 0..100 | A·100/255 | 1 |
| 12 | Secondary air status | text | - | A: 1 Upstream, 2 Downstream of catalyst, 4 From outside / off, 8 Pump on for diagnostics, else "Code n" | - |
| 13 | O₂ sensors present | text | - | bit list of A (bit0→B1S1 … bit3→B1S4, bit4→B2S1 … bit7→B2S4); "none" if 0 | - |
| 14–1B | O₂ sensor n voltage (n = PID−0x13, 1..8) | V | 0..1.275 | V = A/200; text appends " · trim (B−128)·100/128 %" unless B = 0xFF | 3 (V), 1 (trim) |
| 1C | OBD standard | text | - | A → OBD_STANDARDS table (1 OBD-II (CARB), 2 OBD (EPA), 3 OBD and OBD-II, 4 OBD-I, 5 Not OBD compliant, 6 EOBD (Europe), 7 EOBD and OBD-II, 8 EOBD and OBD, 9 EOBD, OBD and OBD-II, 10 JOBD (Japan), 11 JOBD and OBD-II, 12 JOBD and EOBD, 13 JOBD, EOBD and OBD-II, 17 EMD, 18 EMD+, 19 HD OBD-C, 20 HD OBD, 21 WWH-OBD, 23 HD EOBD-I, 24 HD EOBD-I N, 25 HD EOBD-II, 26 HD EOBD-II N, 28 OBDBr-1, 29 OBDBr-2, 30 KOBD (Korea), 31 IOBD I (India), 32 IOBD II (India), 33 HD EOBD-VI) | - |
| 1D | O₂ sensors present (4 banks) | text | - | bit list of A: B1S1, B1S2, B2S1, B2S2, B3S1, B3S2, B4S1, B4S2 | - |
| 1E | Power take-off | text | - | A bit0 → "Active" / "Inactive" | - |
| 1F | Run time since start | s | - | AB | 0 |
| 21 | Distance with MIL on | km | - | AB | 0 |
| 22 | Fuel rail pressure (rel.) | kPa | 0..5177 | AB·0.079 | 1 |
| 23 | Fuel rail gauge pressure | kPa | 0..655350 | AB·10 | 0 |
| 24–2B | O₂ sensor n λ (voltage) (n = PID−0x23) | λ | 0..2 | λ = AB·2/65536; text also shows V = (256C+D)·8/65536 | 3 |
| 2C | Commanded EGR | % | 0..100 | A·100/255 | 1 |
| 2D | EGR error | % | -100..100 | (A − 128)·100/128 | 1 |
| 2E | Commanded evap purge | % | 0..100 | A·100/255 | 1 |
| 2F | Fuel tank level | % | 0..100 | A·100/255 | 1 |
| 30 | Warm-ups since codes cleared | (count) | - | A | 0 |
| 31 | Distance since codes cleared | km | - | AB | 0 |
| 32 | Evap vapour pressure | Pa | -8192..8192 | s16(AB)/4 | 1 |
| 33 | Barometric pressure | kPa | 0..255 | A | 0 |
| 34–3B | O₂ sensor n λ (current) (n = PID−0x33) | λ | 0..2 | λ = AB·2/65536; text also shows mA = (256C+D)/256 − 128 | 3 (λ), 2 (mA) |
| 3C | Catalyst temp B1S1 | °C | -40..1000 | AB/10 − 40 | 0 |
| 3D | Catalyst temp B2S1 | °C | -40..1000 | AB/10 − 40 | 0 |
| 3E | Catalyst temp B1S2 | °C | -40..1000 | AB/10 − 40 | 0 |
| 3F | Catalyst temp B2S2 | °C | -40..1000 | AB/10 − 40 | 0 |
| 42 | Control module voltage | V | 0..18 | AB/1000 | 2 |
| 43 | Absolute load | % | 0..100 | AB·100/255 | 1 |
| 44 | Commanded λ | λ | 0..2 | AB·2/65536 (text has no unit suffix) | 3 |
| 45 | Relative throttle position | % | 0..100 | A·100/255 | 1 |
| 46 | Ambient air temperature | °C | -40..60 | A − 40 | 0 |
| 47 | Throttle position B | % | 0..100 | A·100/255 | 1 |
| 48 | Throttle position C | % | 0..100 | A·100/255 | 1 |
| 49 | Accelerator pedal D | % | 0..100 | A·100/255 | 1 |
| 4A | Accelerator pedal E | % | 0..100 | A·100/255 | 1 |
| 4B | Accelerator pedal F | % | 0..100 | A·100/255 | 1 |
| 4C | Commanded throttle actuator | % | 0..100 | A·100/255 | 1 |
| 4D | Time run with MIL on | min | - | AB | 0 |
| 4E | Time since codes cleared | min | - | AB | 0 |
| 4F | Maximum ratings | text | - | "λ A · B V · C mA · (D·10) kPa" | - |
| 50 | Maximum air flow | g/s | - | A·10 | 0 |
| 51 | Fuel type | text | - | A → FUEL_TYPES (0 Not available, 1 Gasoline, 2 Methanol, 3 Ethanol, 4 Diesel, 5 LPG, 6 CNG, 7 Propane, 8 Electric, 9 Bi-fuel gasoline, 10 Bi-fuel methanol, 11 Bi-fuel ethanol, 12 Bi-fuel LPG, 13 Bi-fuel CNG, 14 Bi-fuel propane, 15 Bi-fuel electricity, 16 Bi-fuel electric/combustion, 17 Hybrid gasoline, 18 Hybrid ethanol, 19 Hybrid diesel, 20 Hybrid electric, 21 Hybrid electric/combustion, 22 Hybrid regenerative, 23 Bi-fuel diesel) | - |
| 52 | Ethanol fuel | % | 0..100 | A·100/255 | 1 |
| 53 | Evap vapour pressure (abs.) | kPa | 0..330 | AB/200 | 2 |
| 54 | Evap vapour pressure (wide) | Pa | -32768..32767 | s16(AB) | 0 |
| 55 | Short-term O₂ trim B1/B3 | % | -100..100 | (A − 128)·100/128 | 1 |
| 56 | Long-term O₂ trim B1/B3 | % | -100..100 | (A − 128)·100/128 | 1 |
| 57 | Short-term O₂ trim B2/B4 | % | -100..100 | (A − 128)·100/128 | 1 |
| 58 | Long-term O₂ trim B2/B4 | % | -100..100 | (A − 128)·100/128 | 1 |
| 59 | Fuel rail absolute pressure | kPa | 0..655350 | AB·10 | 0 |
| 5A | Relative pedal position | % | 0..100 | A·100/255 | 1 |
| 5B | Hybrid battery remaining | % | 0..100 | A·100/255 | 1 |
| 5C | Engine oil temperature | °C | -40..160 | A − 40 | 0 |
| 5D | Fuel injection timing | ° | -210..302 | AB/128 − 210 | 2 |
| 5E | Engine fuel rate | L/h | 0..50 | AB/20 | 2 |
| 5F | Emission requirements | text | - | "Code A" (bits not decoded) | - |
| 61 | Driver demand torque | % | -125..130 | A − 125 | 0 |
| 62 | Actual engine torque | % | -125..130 | A − 125 | 0 |
| 63 | Engine reference torque | N·m | - | AB | 0 |
| 64 | Engine torque points | text | - | A..E each shown as (x − 125) % joined by " · " | - |
| 66 | Mass air flow sensor | g/s | 0..300 | (256B + C)/32 (sensor A only; A = support bits, ignored) | 2 |
| 67 | Coolant temperature sensors | °C | -40..130 | B − 40 (sensor 1 only) | 0 |
| 68 | Intake air temperature sensors | °C | -40..100 | B − 40 (sensor 1 only) | 0 |
| 8E | Engine friction torque | % | -125..130 | A − 125 | 0 |
| A2 | Cylinder fuel rate | mg/stroke | 0..2048 | AB/32 | 1 |
| A4 | Transmission gear ratio | text | - | gear = B >> 4; ratio = (256C + D)/1000 → "Gear g · ratio r" or "Ratio r" if gear = 0 | 3 |
| A6 | Odometer | km | - | (A·2^24 + B·2^16 + C·2^8 + D)/10 | 0 (Care rounds to int) |

## Display rules for these values
- **Gauge number** (Components.kt:51, 161-163): units in {rpm, km/h, mph, °C, °F, kPa, km, mi, s, min}, or |v| ≥ 100, show 0 dp. Everything else shows 1 dp.
- **List text** (`Units.show`, Pids.kt:220-226): metric shows the decoder's text unchanged. Imperial converts only the five units above, at 1 dp for psi and gal/h and 0 dp for the rest.
- **Gauge colour overrides** (Components.kt:156-160): PID 05 at ≥ 110 °C is crimson. PID 0C at ≥ 6000 rpm is amber. Everything else is sky.
- **Default dashboard slots** (Session.kt:351): 0C, 0D, 05, 04.

## Vehicle › Status card PIDs (VehicleScreen.kt:55)
These are read once, in this order, when the car supports them: 1C, 51, A6, 31, 4E, 30, 21, 4D, 1F.

## Demo-car PID set (DemoTransport.kt:111-115)
01, 03, 04, 05, 06, 07, 0B, 0C, 0D, 0E, 0F, 10, 11, 13, 14, 15, 1C, 1F, 21, 2F, 30, 31, 33, 42, 43, 44, 45, 46, 47, 49, 4A, 4C, 4D, 4E, 51, 5C, A6.
That is 37 PIDs. Without 01 it is 36, which is why the screenshots show "All sensors (36)".

## Other decoded tables (not Service $01 PIDs)
- **Readiness** (PID 01 and 41), Monitors.kt:27-44:
  - A bit7 = MIL on. A & 0x7F = DTC count.
  - B bit3 = compression ignition.
  - B bits 0–2 say whether the misfire, fuel system and components monitors are supported. B bits 4–6 say whether each is incomplete.
  - C = supported bitmap. D = incomplete bitmap (bit set means not complete).
  - Spark-ignition names for C/D bits 0..7: Catalyst, Heated catalyst, Evaporative system, Secondary air system, A/C refrigerant, Oxygen sensor, Oxygen sensor heater, EGR / VVT system.
  - Compression-ignition names for bits 0..7: NMHC catalyst, NOx / SCR aftertreatment, (reserved), Boost pressure, (reserved), Exhaust gas sensor, Particulate filter, EGR / VVT system.
- **Service $06 (CAN)**, Monitors.kt:76-79: 9-byte records `[MID][TID][UAS][val hi][val lo][min hi][min lo][max hi][max lo]`.
  - Display value = s(v)·scale + offset, using the UAS table (Monitors.kt:133-157). Values are signed when UAS ≥ 0x80.
  - Pass = min ≤ value ≤ max.
- **DTC bytes** (Dtc.kt:4-9): letter = "PCBU"[A>>6]; then (A>>4)&3, then hex(A&0xF), then hex2(B).
