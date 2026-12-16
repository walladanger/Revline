/// Brand-agnostic UDS scan over 11-bit or 29-bit CAN.
///
/// Unlike [scanUdsModules], this needs no per-make address table: it probes
/// the eight standard OBD request/response pairs (7E0→7E8 … 7E7→7EF), reads
/// the standard identification DIDs (ISO 14229 F187/F189/F190/F191/F197 …)
/// and walks a fallback chain of fault-memory requests shared by UDS and
/// KWP2000 modules. It is read-only: tester-present, identification and
/// `19 02`/`18`/`13` only — no session change and nothing written.
///
/// A functional broadcast (`7DF`, tester-present) runs first and adds any
/// responder inside the standard 7E8–7EF range; makes that answer on other
/// ids (Toyota 7Ax, BMW 6xx …) need their own [GenericUdsTarget] list from a
/// brand pack.
///
/// On 29-bit CAN (ELM protocols 7 and 9) the same scan uses ISO 15765-4
/// normal-fixed addressing: requests go to `18 DA <ecu> F1`, answers come
/// back on `18 DA F1 <ecu>`, and the functional broadcast is `18 DB 33 F1`.
/// That is how Honda, and many GM, Toyota and Hyundai cars, address their
/// modules. The header is set as `ATCP 18` + `ATSH DA xx F1` rather than one
/// 4-byte `ATSH`, because genuine ELM327 v1.x answers `?` to the 4-byte form.
library;

import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../log/rev_log.dart';
import '../tp20/kwp2000.dart';
import 'module_scan.dart';

final _log = RevLog.of('modules');

/// One request/response pair, with the label shown in the scan list.
class GenericUdsTarget {
  const GenericUdsTarget(this.tx, this.rx, this.name);

  /// A 29-bit normal-fixed pair for module [ecu]: request `18DA<ecu>F1`,
  /// answer `18DAF1<ecu>` (ISO 15765-4, tester address F1).
  const GenericUdsTarget.normalFixed(int ecu, this.name)
      : tx = 0x18DA00F1 | (ecu << 8),
        rx = 0x18DAF100 | ecu;

  final int tx;
  final int rx;
  final String name;

  /// True for a 29-bit CAN pair (anything above the 11-bit range).
  bool get is29Bit => tx > 0x7FF || rx > 0x7FF;

  /// The module's own byte of a normal-fixed 29-bit pair (`10` in 18DA10F1).
  int? get normalFixedEcu => is29Bit && tx & 0xFFFF00FF == 0x18DA00F1 ? (tx >> 8) & 0xFF : null;

  String get txHex => is29Bit ? _id8(tx) : _id3(tx);
  String get rxHex => is29Bit ? _id8(rx) : _id3(rx);
}

/// AT commands that point the adapter at one module: request header,
/// receive filter and ISO-TP flow-control header. Flow-control mode
/// (`ATFCSM1`) and data (`ATFCSD`) are set once by the caller.
///
/// 29-bit headers are split into `ATCP` (priority byte) and a 3-byte `ATSH`,
/// which every ELM327 since v1.0 accepts; the 4-byte `ATSH` form only works
/// on v2.x and STN chips. `ATCRA` and `ATFCSH` take all 8 hex digits.
List<String> physicalAddressing(GenericUdsTarget t) => t.is29Bit
    ? [
        'ATCP${_hex2(t.tx >> 24)}',
        'ATSH${(t.tx & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
        'ATCRA${t.rxHex}',
        'ATFCSH${t.txHex}',
      ]
    : ['ATSH${t.txHex}', 'ATCRA${t.rxHex}', 'ATFCSH${t.txHex}'];

/// AT commands for the functional (broadcast) OBD request address: `7DF` on
/// 11-bit CAN, `18DB33F1` on 29-bit. The receive filter is cleared, so the
/// adapter's default OBD filter (7E8–7EF or 18DAF1xx) applies again.
List<String> functionalAddressing({required bool is29Bit}) =>
    is29Bit ? ['ATCP18', 'ATSHDB33F1', 'ATCRA', 'ATFCSH18DB33F1'] : ['ATSH7DF', 'ATCRA', 'ATFCSH7DF'];

/// Put the adapter back on normal OBD addressing after a scan, so Mode 01
/// polling keeps working.
List<String> restoreObdAddressing({required bool is29Bit}) => [
      if (is29Bit) ...['ATCP18', 'ATSHDB33F1'] else 'ATSH7DF',
      'ATCRA',
      'ATFCSM0',
      'ATAR',
    ];

const genericObdTargets = <GenericUdsTarget>[
  GenericUdsTarget(0x7E0, 0x7E8, 'Engine control'),
  GenericUdsTarget(0x7E1, 0x7E9, 'Transmission control'),
  GenericUdsTarget(0x7E2, 0x7EA, 'Control module 7E2'),
  GenericUdsTarget(0x7E3, 0x7EB, 'Control module 7E3'),
  GenericUdsTarget(0x7E4, 0x7EC, 'Control module 7E4'),
  GenericUdsTarget(0x7E5, 0x7ED, 'Control module 7E5'),
  GenericUdsTarget(0x7E6, 0x7EE, 'Control module 7E6'),
  GenericUdsTarget(0x7E7, 0x7EF, 'Control module 7E7'),
];

/// The 29-bit counterpart of [genericObdTargets]: the ISO 15765-4 engine
/// (10) and transmission (18) addresses. Anything else on the car is found by
/// the functional broadcast or comes from a pack.
const genericObd29Targets = <GenericUdsTarget>[
  GenericUdsTarget.normalFixed(0x10, 'Engine control'),
  GenericUdsTarget.normalFixed(0x18, 'Transmission control'),
];

/// Honda / Acura modules on 29-bit CAN, from commaai/opendbc (MIT), see
/// `docs/research/opendbc-diagnostic-addresses.md`. Facts only: no table
/// from a commercial tool (HDS) is used.
const hondaUdsTargets = <GenericUdsTarget>[
  GenericUdsTarget.normalFixed(0x10, 'PGM-FI (engine)'),
  GenericUdsTarget.normalFixed(0x18, 'Transmission control'),
  GenericUdsTarget.normalFixed(0x60, 'Combination meter'),
  GenericUdsTarget.normalFixed(0xB0, 'Camera'),
  GenericUdsTarget.normalFixed(0xB3, 'Camera (radarless)'),
];

/// True when [vin]'s manufacturer code (WMI, first three characters) is
/// Honda's or Acura's. Covers the common Japanese, US, Canadian, Mexican
/// and UK plants; an unknown WMI just falls back to the generic targets.
bool isHondaVin(String? vin) {
  if (vin == null || vin.length < 3) return false;
  return const {
    'JHM', 'JHL', 'JHG', 'JH4', 'JH2', 'JH3', // Japan (Honda, Acura, motorcycles)
    '1HG', '1HF', '19X', '19U', '19V', '5FN', '5FP', '5FR', '5FS', '5J6', '5J8', // USA
    '2HG', '2HJ', '2HK', '2HN', '2HU', // Canada
    '3HG', '3CZ', '3H1', // Mexico
    'SHH', 'SHS', // UK (Swindon)
  }.contains(vin.substring(0, 3).toUpperCase());
}

/// What the generic scan should ask. Defaults are the public ISO 14229
/// identifiers plus the common UDS/KWP fault-memory requests.
class GenericScanOptions {
  const GenericScanOptions({
    this.targets = genericObdTargets,
    this.identDids = const [
      0xF190, // VIN
      0xF187, // spare-part number
      0xF189, // software version
      0xF191, // hardware number
      0xF197, // system name
      0xF18C, // serial number
      0xF194, // supplier software number
      0xF195, // supplier software version
    ],
    this.dtcChain = const [
      '1902AF', // UDS: all supported DTCs by status mask
      '1902AC',
      '190208', // UDS: confirmed
      '1902FF',
      '1800FF00', // KWP2000: read DTC by status
      '1802FF00',
      '13FF00', // KWP2000: read DTC
    ],
    this.presenceTimeout = const Duration(milliseconds: 800),
    this.identTimeout = const Duration(milliseconds: 900),
    this.dtcTimeout = const Duration(milliseconds: 1500),
    this.broadcastProbe = true,
    this.restore = true,
  });

  final List<GenericUdsTarget> targets;
  final List<int> identDids;
  final List<String> dtcChain;
  final Duration presenceTimeout;
  final Duration identTimeout;
  final Duration dtcTimeout;

  /// Send `3E 00` on 7DF first and add responders in 7E8–7EF. Costs one
  /// timeout on cars that ignore functional UDS.
  final bool broadcastProbe;

  /// Put the adapter back on 7DF with no filter when finished.
  final bool restore;
}

String _id3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');
String _id8(int id) => id.toRadixString(16).toUpperCase().padLeft(8, '0');
String _hex2(int b) => (b & 0xFF).toRadixString(16).toUpperCase().padLeft(2, '0');

/// Engine ECU: its fault codes are SAE P-codes even when read over KWP.
bool _isEngine(GenericUdsTarget t) => t.tx == 0x7E0 || t.normalFixedEcu == 0x10;

String _ascii(List<int> b) =>
    String.fromCharCodes([for (final x in b) if (x >= 0x20 && x < 0x7F) x]).trim();

/// Parse a fault-memory answer from either family: `59 …` (UDS), `58 …`
/// (KWP2000 readDTCByStatus) or `53 …` (KWP2000 readDTC).
List<UdsDtc> parseGenericDtcs(List<int> data, {required bool saeCodes}) {
  if (data.isEmpty) return const [];
  if (data[0] == 0x59) return parseUdsDtcs(data);
  if (data[0] == 0x58 || data[0] == 0x53) {
    final out = <UdsDtc>[];
    for (var i = 2; i + 2 < data.length; i += 3) {
      final raw = data[i] << 8 | data[i + 1];
      if (raw == 0 || raw == 0xFFFF) continue;
      out.add(UdsDtc.kwp(KwpDtc(raw, data[i + 2], sae: saeCodes)));
    }
    return out;
  }
  return const [];
}

/// True when [data] is a positive answer to a fault-memory request.
bool _isDtcAnswer(List<int> data) =>
    data.isNotEmpty && (data[0] == 0x59 || data[0] == 0x58 || data[0] == 0x53);

/// Read every target in [options] over UDS. Absent modules cost one
/// [GenericScanOptions.presenceTimeout] each. The adapter is restored to
/// functional OBD addressing at the end unless [GenericScanOptions.restore]
/// is false.
///
/// On a 29-bit CAN car only 29-bit targets are probed: when [options] still
/// holds the 11-bit defaults, [genericObd29Targets] is used instead. Targets
/// of the other width are skipped (an 11-bit header can't be sent on a
/// 29-bit bus through an ELM327, nor the other way round).
Future<List<ModuleResult>> scanGenericUdsModules(
  ElmSession s, {
  GenericScanOptions options = const GenericScanOptions(),
  void Function(int done, int total, ModuleResult latest)? onProgress,
}) async {
  requireCanBus(s);
  if (!s.protocol.isCan) {
    throw StateError('Generic UDS scan needs CAN; ${s.protocol.description} is not');
  }
  final wide = s.protocol.is29Bit;

  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  Future<void> all(List<String> cs) async {
    for (final c in cs) {
      await at(c);
    }
  }

  final wanted = wide && identical(options.targets, genericObdTargets) ? genericObd29Targets : options.targets;
  final targets = <int, GenericUdsTarget>{
    for (final t in wanted)
      if (t.is29Bit == wide) t.tx: t,
  };

  try {
    if (options.broadcastProbe) {
      try {
        await at('ATFCSD300000');
        await at('ATFCSM1');
        await all(functionalAddressing(is29Bit: wide));
        final msgs = await s.request('3E00', timeout: options.presenceTimeout);
        for (final m in msgs) {
          final src = int.tryParse(m.ecu, radix: 16);
          if (src == null) continue;
          if (wide) {
            // 18DAF1xx: module xx answering the tester (F1).
            if (m.ecu.length != 8 || src & 0xFFFFFF00 != 0x18DAF100) continue;
            final ecu = src & 0xFF;
            final t = GenericUdsTarget.normalFixed(ecu, ecu == 0x10 ? 'Engine control' : ecu == 0x18 ? 'Transmission control' : 'Control module ${_hex2(ecu)}');
            targets.putIfAbsent(t.tx, () => t);
          } else {
            if (src < 0x7E8 || src > 0x7EF) continue;
            final tx = src - 8;
            targets.putIfAbsent(
              tx,
              () => GenericUdsTarget(tx, src, tx == 0x7E0 ? 'Engine control' : tx == 0x7E1 ? 'Transmission control' : 'Control module ${_id3(tx)}'),
            );
          }
        }
      } on ElmException {
        // No functional UDS: fall back to the physical pairs.
      }
    }

    final list = targets.values.toList()..sort((a, b) => a.tx.compareTo(b.tx));
    final results = <ModuleResult>[];

    for (final t in list) {
      // 29-bit modules are labelled by their own byte ("10", "60"), like a
      // workshop address; the full ids stay in tx/rx.
      final label = switch (t.normalFixedEcu) { final e? => _hex2(e), null => t.txHex };
      final r = ModuleResult(UdsModule(label, t.name, t.tx, t.rx))
        ..note = null;
      var answered = false;

      try {
        await all(physicalAddressing(t));

        // Presence: tester-present is the cheapest request every UDS ECU knows.
        try {
          final msgs = await s.request('3E00', timeout: options.presenceTimeout);
          answered = msgs.any((m) => m.data.isNotEmpty && m.data[0] == 0x7E);
        } on ElmException {
          answered = false;
        }

        // Identification. A positive DID also proves the module is there.
        for (final did in options.identDids) {
          final req = '22${did.toRadixString(16).toUpperCase().padLeft(4, '0')}';
          try {
            final msgs = await s.request(req, timeout: options.identTimeout);
            for (final m in msgs) {
              if (m.data.length < 3 || m.data[0] != 0x62) continue;
              final echo = (m.data[1] << 8) | m.data[2];
              if (echo != did) continue;
              final value = m.data.sublist(3);
              if (value.isEmpty) continue;
              answered = true;
              switch (did) {
                case 0xF190:
                  r.vin = _ascii(value);
                case 0xF187:
                  r.partNumber = _ascii(value);
                case 0xF189:
                  r.softwareVersion = _ascii(value);
                case 0xF191:
                  r.hardwareNumber = _ascii(value);
                case 0xF197:
                  r.systemName = _ascii(value);
                case 0xF18C:
                  r.serialNumber = _ascii(value);
                case 0xF194:
                  r.supplierSoftware = _ascii(value);
              }
            }
          } on ElmException {
            // requestOutOfRange / no answer is normal per module
          }
        }

        if (answered && r.partNumber == null && r.systemName == null && r.vin == null) {
          r.note = 'Responds, but none of the standard identification DIDs are supported';
        }

        // Fault memory: first positive answer wins.
        if (answered) {
          for (final req in options.dtcChain) {
            try {
              final msgs = await s.request(req, timeout: options.dtcTimeout);
              List<int>? reply;
              for (final m in msgs) {
                if (_isDtcAnswer(m.data)) {
                  reply = m.data;
                  break;
                }
              }
              if (reply != null) {
                r.dtcs.addAll(parseGenericDtcs(reply, saeCodes: _isEngine(t)));
                break;
              }
            } on ElmException {
              // negative response / timeout: try the next request
            }
          }
          if (r.dtcs.isEmpty) r.note ??= 'No fault codes reported';
        }

        r.present = answered;
      } finally {
        results.add(r);
        _log.fine('generic ${t.txHex} ${t.name}: ${r.present ? 'found' : 'no answer'}');
        onProgress?.call(results.length, list.length, r);
      }
    }

    return results;
  } finally {
    if (options.restore) await all(restoreObdAddressing(is29Bit: wide));
  }
}
