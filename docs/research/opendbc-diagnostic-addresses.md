# opendbc diagnostic reference: UDS services, DIDs, and per-brand ECU addresses

Source: `commaai/opendbc` (MIT), cloned to `../opendbc` (a sibling of this repo), commit `7ee5b97`. Files: `opendbc/car/uds.py`, `opendbc/car/ecu_addrs.py`, `opendbc/car/fw_query_definitions.py`, and each brand's `opendbc/car/<brand>/values.py`.

These are facts (standard UDS service/DID numbers and observed ECU addresses), re-stated here in tables. The addresses come from the comments and `extra_ecus` lists in the per-brand `values.py`.

## UDS services (`SERVICE_TYPE`, uds.py)

| Service | Hex |
|---|---|
| DiagnosticSessionControl | 0x10 |
| ECU Reset | 0x11 |
| ClearDiagnosticInformation | 0x14 |
| ReadDTCInformation | 0x19 |
| ReadDataByIdentifier | 0x22 |
| ReadMemoryByAddress | 0x23 |
| SecurityAccess | 0x27 |
| WriteDataByIdentifier | 0x2E |
| InputOutputControlByIdentifier | 0x2F |
| RoutineControl | 0x31 |
| TesterPresent | 0x3E |

Response = service + 0x40; negative response = `0x7F <service>`.

## Diagnostic sessions (`SESSION_TYPE`)

Default = 1, Programming = 2, ExtendedDiagnostic = 3, SafetySystemDiagnostic = 4.

## Standard DIDs (`DATA_IDENTIFIER_TYPE`)

| DID | Meaning |
|---|---|
| 0xF181 | Application software identification |
| 0xF187 | Vehicle manufacturer spare part number |
| 0xF189 | Vehicle manufacturer ECU software version number |
| 0xF190 | VIN |
| 0xF191 | Vehicle manufacturer ECU hardware number |
| 0xF197 | System name / engine type |

Full range 0xF180–0xF19E (boot/app software ID, fingerprints, manufacturing date, serial, supplier IDs, calibration date, ODX file).

## Standard VIN query forms (`StdQueries`)

| Form | Request | Response |
|---|---|---|
| OBD-II (SAE) | `09 02` | `49 02` |
| UDS | `22 F190` | `62 F190` |
| GM | `1A 90` | `5A 90` |
| KWP2000 | `21 81` | `61 81` |

## Generic ECU discovery (`ecu_addrs.py`)

`get_all_ecu_addrs()` sweeps every address in `0x700 + i` for `i in 0..255` (11-bit diagnostic range 0x700–0x7FF) plus `0x18DA00F1 + (i << 8)` for `i in 0..255` (29-bit), sends a TesterPresent, and collects the responders. This is a brand-agnostic version of Revline's VW module scan.

Standard VIN addresses to try first: `0x7E0` (engine), `0x7E2` (hybrid), `0x760`, `0x7C6` (Hyundai CAN-FD cluster), `0x18DA10F1` (29-bit engine), `0x18DA0EF1`.

## Per-brand ECU addresses

| Brand | ECU | Address |
|---|---|---|
| Chrysler | ABS (alt, hybrids) | 0x7E4 |
| Ford | Engine / PCM | 0x7E0 |
| Ford | Gear Shift Module | 0x732 |
| Ford | APIM (accessory protocol) | 0x7D0 |
| GM | Forward camera | 0x24B |
| Honda | Combination meter | 0x18DA60F1 |
| Honda | PGM-FI (engine) | 0x18DA10F1 |
| Honda | Camera (radarless Civic) | 0x18DAB3F1 / 0x18DAB0F1 |
| Hyundai | ADAS driving ECU | 0x730 |
| Hyundai | ADAS parking ECU | 0x7B1 |
| Hyundai | HVAC | 0x7B3 |
| Hyundai | Corner radar | 0x7B7 |
| Hyundai | Combination meter (CAN-FD) | 0x7C6 |
| Toyota | Hybrid control | 0x7E2 (KWP) / 0x7D2 (UDS) |
| Toyota | SRS airbag | 0x780 |
| Toyota | Transmission | 0x701 / 0x7E1 |
| Toyota | HVAC | 0x7C4 |
| Volkswagen | Forward camera | 0x74F |

### Toyota — full ECU map (from the `values.py` comment)

Responds to UDS: combination meter 0x7C0, HV battery 0x713/0x747, motor generator 0x716/0x724, 2nd ABS "Brake/EPB" 0x730, EPB `(0x750, 0x2C)`, telematics `(0x750, 0xC7)`.
Responds to KWP `0x1A8801`: steering angle sensor 0x7B3, EPS/EMPS 0x7A0/0x7A1, 2nd SRS 0x784, central gateway `(0x750, 0x5F)`.
Responds to KWP `0x1A8881`: body control module `(0x750, 0x40)`, telematics `(0x750, 0xC7)`.
(`(0x750, 0xNN)` is functional address 0x750 with KWP sub-address 0xNN.)

## How this maps onto Revline

Revline's module scan hard-codes VW addresses (`0x7E0`/`0x7E8` …) and a VW name catalogue. The opendbc equivalent is generic:

- `ecu_addrs.get_all_ecu_addrs()` replaces the hard-coded VW address sweep with a full 0x700–0x7FF + 29-bit sweep.
- `uds.DATA_IDENTIFIER_TYPE` is the same DID set Revline already reads (F187 part number, F189 software version, F197 system name).
- `fw_query_definitions` gives the per-brand address + DID map above, which is the non-VW seed data.

For a non-VW module scan, the missing pieces are (a) a non-VW *module name* catalogue (the DID replies are numbers, not names — the pack supplies the labels), and (b) per-brand DID meanings beyond the standard F18x block.
