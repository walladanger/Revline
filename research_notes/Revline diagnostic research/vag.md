# Legacy VAG diagnostics

## What can Revline ship using its existing K-line code?

### Takeaway

One verified read-only measuring group on one identified VW-group ECU is the smallest end-to-end feature. The group request already exists, while a live module session, value decoding and controller-specific field descriptions still need to be connected to the app.

### Cited Findings

- The integrated baseline was origin/main 8bbdf513b94d36f2992a88df9d87c1e6b2769945. Revline already runs read-only KW1281 identification and faults and KWP2000 identification and faults through KKL. The scan opens a module, reads data, ends the session and moves on. The repository closes the port after a scan. [K-line scanner](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/packages/obd_core/lib/src/kline/kline_scan.dart) · [Vehicle repository](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/app/lib/data/repositories/vehicle_repository.dart)
- Kw1281Session.readGroup returns raw formula/a/b tuples from group reply blocks. It currently ignores an incomplete trailing tuple. The simulator covers raw tuples and keep-alive. K-line timing uses a 5-baud TX break sequence, with a 300 ms idle delay, an address taking two seconds, and a sync response timeout. The scan notes an absent address costs approximately 2.7 seconds. [Session](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/packages/obd_core/lib/src/kline/kline_sessions.dart#L126) · [Simulator test](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/packages/obd_core/test/kline_test.dart#L63) · [Port](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/packages/obd_core/lib/src/kline/kline_port.dart#L172)
- Blafusel shows a group 002 response on ECU 030-906-032E with four triplets. Its worked examples yield 0 rpm, 100 percent, 0 ms, and 900 mbar. It supplies a separate T4 ECU group map, demonstrates that group 002 is not a universal set of signals, and includes question marks on uncertain formulas. Its author also reports intermittent group-read behavior attributable to timing. Use the demonstrated data as a reference vector and separately capture an authorized ECU for field evidence. [Blafusel KW1281 protocol](https://www.blafusel.de/obd/obd2_kw1281.html)
- Ross-Tech documents unavailable groups, special group 000, scaling ambiguity without a label file, and a single-group sample rate of about 3.5 samples/s on some controllers. UDS/ODX/ASAM controllers use an advanced measured-values mechanism instead of legacy groups. Ross-Tech's map output can identify gaps from an authorized vehicle. [VCDS Measuring Blocks](https://www.ross-tech.com/vcds/tour/m-blocks.php) · [Control-module maps](https://wiki.ross-tech.com/wiki/index.php/Control_Module_Maps)
- KLineKWP1281Lib documents format conversion, units and text tables, useful as a behavior reference and bench comparison. It is GPL-3.0 and targets embedded development boards. Revline's dependency policy names MIT, BSD and Apache-2.0 and a clean-room approach. [KLineKWP1281Lib](https://github.com/domnulvlad/KLineKWP1281Lib) · [Revline spec](https://github.com/walladanger/Revline/blob/8bbdf513b94d36f2992a88df9d87c1e6b2769945/docs/SPEC.md#7-architecture)

### Inferences

- Keep wire format, numeric conversion, and ECU-specific field identity distinct in the data model. A useful key includes module address, observed part number, group and field index. An unknown formula should preserve raw bytes. An unknown field should display a generic field number or known unit with no invented signal name. Distinguish refused group, empty response, malformed reply and a legitimate zero. Avoid applying measured-block formulas directly to legacy group 000 raw data.
- Open one fresh session when the user selects a module, validate the ECU identity against the profile, read one supported group, and clean up on navigation or cable removal. If polling is added, serialize the request and keep-alive and report the observed rate. Do not scan every group by default. A simulator covers format/timeout/cancel regressions. A side-by-side VCDS or known ECU reading covers the hardware claim.

### Gaps

- No authorized vehicle or bench test was conducted. The same group and signal names need confirmation for the selected real controller.
- Revline currently appears to define unsupported groups through protocol behavior, not an ECU-specific map shipped with the app.

## Which adapters and adjacent VAG data are relevant?

### Takeaway

Legacy Ross-Tech and Vasya devices expand K-line hardware coverage via adapter-assisted wake-up. The MIB2 and ODIS links are relevant to separately scoped metadata research.

### Cited Findings

- Open kw1281test PR #211 proposes legacy Ross-Tech HEX-USB (0403:FA24) and VasyaDiagnost/Car2diag (0403:FA3F), with firmware-assisted wake-up and pass-through of the subsequent KW1281 bytes. Its author reports identification on a single VDO 1U0920811C cluster and plain KKL regression over COM1. The adapter command link is 115200 and the ECU line speed in the reported tests was 10400. The author explicitly excludes assisted KWP2000 support from current coverage. The upstream repository declares MIT. [PR #211](https://github.com/gmenounos/kw1281test/pull/211) · [Upstream](https://github.com/gmenounos/kw1281test)
- Windows driver modes differ. The PR describes COM when VCP exposes it, D2XX or a Ross-Tech DLL for native drivers, and a WinUSB path. macOS D2XX is described, while the published bench evidence does not establish its scope. Ross-Tech limits its VCP documentation to legacy HEX-USB, KII-USB and HEX-USB+CAN and excludes HEX-V2 and HEX-NET. It also makes no third-party compatibility promise. [PR #211](https://github.com/gmenounos/kw1281test/pull/211) · [Ross-Tech VCP notes](https://www.ross-tech.com/vag-com/usb/virtual-com-port.html)
- The TDIClub thread provides real use and troubleshooting examples, including contradictory reports across modules and setups. The Blafusel vehicle list includes market, model year, powertrain, hardware and reported result, and explains why USB implementations can move an apparent failure. Its multiplexer reference documents vehicles with modules routed to different physical pins, supporting an explicit route field when future hardware offers that capability. [TDIClub field thread](https://forums.tdiclub.com/index.php?threads/kw1281test-a-free-vds-pro-vagtacho-alternative.509151/) · [Reported vehicle combinations](https://www.blafusel.de/obd/obd2_scanned.php) · [Routing reference](https://www.blafusel.de/obd/obd_multiplexer.html)
- MIB2 Toolbox works on infotainment units and has firmware-specific compatibility, making device/version metadata a candidate for read-only inventory work. odis2vcp accepts ODIS XML and exports existing parameterization data as VCP XML or raw, illustrating identity fields and payload handling rather than supplying live measuring-group definitions. Its default branch lists its script and README and the GitHub repository API returned null for detected license. There is no demonstrated permission to redistribute OEM datasets. [MIB2 Toolbox](https://github.com/jilleb/mib2-toolbox) · [odis2vcp](https://github.com/jilleb/odis2vcp) · [GitHub repository metadata](https://api.github.com/repos/jilleb/odis2vcp)

### Inferences

- Begin assisted wake-up research with an already configured Windows VCP and one exact HEX-USB revision, then Vasya D2XX if the hardware is available. Reuse the tested KW1281 byte/session logic after a capability-specific initialization. Treat driver/backend, VID/PID, exact model and firmware as fixture metadata. An unsupported adapter or timeout must never be treated as successful initialization. Avoid auto-installing drivers or bundling vendor DLLs without an explicit integration decision and permission.
- Use community reports to generate test cases, not broad compatibility claims. Record reference scan, module address, part number, firmware, OS, cable/driver, protocol and one sanitized result. Programmatic adoption should be preceded by provenance and licensing review, particularly for any OEM label or parameter datasets.

### Gaps

- PR #211 is open. No Revline verification exists for these adapter-specific wake paths, platforms or driver modes.
- No evidence was established for original Ross-Tech current-generation USB products, blanket Vasya compatibility or third-party ODIS dataset redistribution.
