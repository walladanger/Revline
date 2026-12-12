/// Adapter compatibility data: what each known USB/serial OBD adapter can do,
/// which transport Revline should open for it, and what to tell the user about
/// it. Entries are keyed by `vid:pid` plus the USB product string, because the
/// FTDI cables below share the same `0403:6001` id and differ only in their
/// descriptor ("FT232R USB UART", "EOBD2", "FT245R USB FIFO").
///
/// The data is our own summary of each product's public spec sheet - never
/// vendor firmware, never copied tooling. No entry is marked verified until a
/// unit has actually passed a test; unknown adapters fall back to
/// [unknownAdapter].
library;

/// One known adapter model.
class AdapterCompat {
  const AdapterCompat({
    required this.id,
    required this.label,
    required this.vidPid,
    required this.chip,
    required this.protocols,
    required this.defaultBaud,
    required this.platforms,
    this.usbName,
    this.expectedCommands = const [],
    this.verified = false,
    this.caveats = const [],
  });

  /// Stable id, e.g. `kkl-409-clip`.
  final String id;

  /// Human name shown in Setup & adapter options.
  final String label;

  /// `vid:pid` USB identifiers (lower-case hex), separated by `,` when several.
  final String vidPid;

  /// USB/UART chip inside the cable or dongle.
  final String chip;

  /// USB product string the cable reports, e.g. `EOBD2`. Used as the
  /// tie-breaker when several adapters share one `vid:pid`.
  final String? usbName;

  /// Protocols the adapter speaks: `K-line`, `KWP2000`, `CAN/UDS`, `TP2.0`.
  final List<String> protocols;

  /// First baud rate to try when connecting (null = not a plain UART / probe).
  final int? defaultBaud;

  /// Platforms where Revline can use this transport: `Android OTG`,
  /// `desktop USB`, `desktop Bluetooth COM`.
  final List<String> platforms;

  /// OBD-II service modes this product class is expected to answer. This is
  /// not a test result for our units - see [verified].
  final List<String> expectedCommands;

  /// True once a physical unit has passed a recorded test in this repo.
  /// Everything starts false; do not flip it from a spec sheet.
  final bool verified;

  /// Honest notes the user should see before connecting.
  final List<String> caveats;

  /// The USB identifiers this adapter reports, as a list of `vid:pid` strings.
  List<String> get ids => vidPid
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  /// True when [vidPid] matches one of this entry's ids.
  bool matchesVidPid(String? vidPid) {
    if (vidPid == null || vidPid.isEmpty) return false;
    final key = vidPid.toLowerCase();
    return ids.any((i) => key == i.toLowerCase());
  }

  /// True when both the id and (when given) the USB product string match.
  /// A null/empty [product] matches on the id alone.
  bool matches(String? vidPid, {String? product}) {
    if (!matchesVidPid(vidPid)) return false;
    if (product == null || product.trim().isEmpty || usbName == null)
      return true;
    return usbName!.toLowerCase() == product.trim().toLowerCase();
  }
}

/// Look up a known adapter by `vid:pid` and, when available, the USB product
/// string. Returns [unknownAdapter] when nothing matches.
///
/// Pass the product string whenever you have it: all four FTDI products share
/// `0403:6001`, so the id alone always resolves to the first entry.
AdapterCompat adapterFor(String? vidPid, {String? product}) {
  if (vidPid == null || vidPid.isEmpty) return unknownAdapter;
  for (final a in _catalog) {
    if (a.matches(vidPid, product: product)) return a;
  }
  return unknownAdapter;
}

/// All known adapters. Add a row here whenever a new cable or dongle is tested.
const _catalog = <AdapterCompat>[
  AdapterCompat(
    id: 'kkl-409-clip',
    label: 'KKL 409.1 USB K-line cable (clip shell)',
    vidPid: '0403:6001',
    usbName: 'FT232R USB UART',
    chip: 'FTDI FT232R',
    protocols: const ['K-line', 'KWP2000'],
    defaultBaud: 9600,
    platforms: const ['Android OTG', 'desktop USB'],
    expectedCommands: const [
      '01 (Mode 01 live data)',
      '03 (DTCs)',
      '09 02 (VIN)',
    ],
    caveats: const [
      'K-line only - no CAN. Works on pre-CAN VW-group cars (roughly 1996-2004).',
      'FT232R enumerates as a virtual COM port; pair it with the serial transport.',
    ],
  ),
  AdapterCompat(
    id: 'kkl-409-screw',
    label: 'KKL 409.1 USB K-line cable (screw shell, LED)',
    vidPid: '0403:6001',
    usbName: 'FT232R USB UART',
    chip: 'FTDI FT232R (stated; confirm on the unit)',
    protocols: const ['K-line', 'KWP2000'],
    defaultBaud: 9600,
    platforms: const ['Android OTG', 'desktop USB'],
    expectedCommands: const [
      '01 (Mode 01 live data)',
      '03 (DTCs)',
      '09 02 (VIN)',
    ],
    caveats: const [
      'Chip not confirmed on a unit yet; check the USB descriptor first.',
      'K-line only - no CAN. Works on pre-CAN VW-group cars (roughly 1996-2004).',
    ],
  ),
  AdapterCompat(
    id: 'galletto-1260',
    label: 'EOBD2 Galletto 1260 USB ECU flasher cable',
    vidPid: '0403:6001',
    usbName: 'EOBD2',
    chip: 'FTDI FT232R',
    protocols: const ['K-line'],
    defaultBaud: 10400,
    platforms: const ['Android OTG', 'desktop USB'],
    caveats: const [
      'It is an ECU flasher, not a scan tool: no ELM327 AT commands, no Mode 01 live data.',
      'Revline should use it for K-line reads only; never write an ECU.',
      'FT232R, USB name "EOBD2".',
    ],
  ),
  AdapterCompat(
    id: 'vag-can-pro',
    label: 'VCP VAG CAN PRO V5.5.1 USB diagnostic cable',
    vidPid: '0403:6001',
    usbName: 'FT245R USB FIFO',
    chip: 'FTDI FT245R',
    protocols: const ['CAN/UDS', 'K-line', 'TP2.0', 'KWP2000'],
    defaultBaud: null,
    platforms: const ['Android OTG', 'desktop USB'],
    caveats: const [
      'Proprietary VCP protocol over an FT245R FIFO, not ELM327 and not a plain serial UART.',
      'Requires VCP framing/firmware support; do not treat the COM port as an AT-command modem.',
    ],
  ),
];

/// Fallback for any adapter not in the catalog: probe every baud and protocol.
const unknownAdapter = AdapterCompat(
  id: 'unknown',
  label: 'Unknown adapter',
  vidPid: '',
  chip: 'Unknown',
  protocols: const [],
  defaultBaud: null,
  platforms: const ['Android OTG', 'desktop USB'],
  caveats: const ['Not tested with Revline - probe baud rates manually.'],
);
