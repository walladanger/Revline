# MukiTech integration

This increment brings selected diagnostic and dashboard behavior into the shared Flutter and Dart code. It uses independently written implementations. The source projects remain useful references for future work.

## Source mapping

| Source | Existing Revline coverage | Increment and remaining work |
| --- | --- | --- |
| [OBD2 CAN Bus Library](https://github.com/muki01/OBD2_CAN_Bus_Library) | ELM CAN protocol detection, PID discovery, DTCs, freeze frames and vehicle identity | Added read-only Mode 09 supported information discovery by ECU. Direct ESP32 TWAI needs an external hardware adapter and a separate transport. |
| [OBD2 K-Line Library](https://github.com/muki01/OBD2_KLine_Library) | ISO 9141 and ISO 14230 initialization, K-line scanning and measurements through supported adapters | Compare timeout and initialization fixtures. DS2 and KW82 require verified hardware and protocol definitions before support can be claimed. |
| [VAG KW1281](https://github.com/muki01/VAG_KW1281) | KW1281 scan and narrowly scoped group 002 pilot | Expand only with ECU-specific verified group definitions and independent fixtures. The existing pilot is not universal VW support. |
| [Car Dashboard ESP32 CYD](https://github.com/muki01/Car-Dashboard-ESP32-CYD) | Gauge layouts, trip computer, acceleration timer and threshold alarms | Added a shared signal overview and configurable alarm activation delay. Alarm activations are recorded as events while logging. Further work includes per-signal freshness and alert severity. |
| [OBD2 Diagnostic UI](https://github.com/muki01/OBD2-Diagnostic-UI) | Live data, DTCs, freeze frames, vehicle information and speed timer | Shared signal overview and Mode 09 discovery augment existing screens. Review remaining interactions against the existing UI before adding duplicates. |

The ESP32 projects use embedded hardware APIs. Revline's Flutter interface runs on phones and desktops, with protocol logic in `packages/obd_core`. A direct CAN or K-line interface requires a supported physical interface, platform transport and validated protocol tests. An ELM adapter cannot provide missing electrical capabilities.

## Licensing and provenance

The CAN, K-line, VAG and CarCYD repositories carry GPL-3.0 license texts. The diagnostic web UI has an MIT license. Review individual files and dependency notices before incorporating any source. Translating GPL source can still create a derivative work. Where a feature needs implementation, use independently verified protocol specifications and observations, retain provenance, and obtain permission or legal review when necessary. This increment does not vendor upstream source.

## Verification

Run `dart test` and `dart analyze` in `packages/obd_core`, then `flutter analyze` and `flutter test --exclude-tags shots` in `app`. Focused tests cover Mode 09 discovery and alarm delays. Test the signal overview on narrow and wide layouts and verify Mode 09 on a supported ELM adapter. Native dongle discovery is currently unavailable in the new card.

The activation delay defaults to immediate for existing saved rules. A delayed alarm requires the observed value to remain outside its threshold across checks. Missing values reset a pending activation. Existing hysteresis remains in effect after activation.
