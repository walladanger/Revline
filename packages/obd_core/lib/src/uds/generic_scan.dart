/// Brand-agnostic UDS scan over 11-bit CAN.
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
  final int tx;
  final int rx;
  final String name;

  String get txHex => _id3(tx);
  String get rxHex => _id3(rx);
}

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
Future<List<ModuleResult>> scanGenericUdsModules(
  ElmSession s, {
  GenericScanOptions options = const GenericScanOptions(),
  void Function(int done, int total, ModuleResult latest)? onProgress,
}) async {
  if (!s.protocol.isCan) {
    throw StateError('Generic UDS scan needs CAN; ${s.protocol.description} is not');
  }
  if (s.protocol.is29Bit) {
    throw StateError('Generic UDS scan supports 11-bit CAN cars only');
  }

  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));

  final targets = <int, GenericUdsTarget>{
    for (final t in options.targets) t.tx: t,
  };

  try {
    if (options.broadcastProbe) {
      try {
        await at('ATFCSD300000');
        await at('ATFCSM1');
        await at('ATSH7DF');
        await at('ATCRA');
        await at('ATFCSH7DF');
        final msgs = await s.request('3E00', timeout: options.presenceTimeout);
        for (final m in msgs) {
          final src = int.tryParse(m.ecu, radix: 16);
          if (src == null || src < 0x7E8 || src > 0x7EF) continue;
          final tx = src - 8;
          targets.putIfAbsent(
            tx,
            () => GenericUdsTarget(tx, src, tx == 0x7E0 ? 'Engine control' : tx == 0x7E1 ? 'Transmission control' : 'Control module ${_id3(tx)}'),
          );
        }
      } on ElmException {
        // No functional UDS: fall back to the physical pairs.
      }
    }

    final list = targets.values.toList()..sort((a, b) => a.tx.compareTo(b.tx));
    final results = <ModuleResult>[];

    for (final t in list) {
      final r = ModuleResult(UdsModule(t.txHex, t.name, t.tx, t.rx))
        ..note = null;
      var answered = false;

      try {
        await at('ATSH${t.txHex}');
        await at('ATCRA${t.rxHex}');
        await at('ATFCSH${t.txHex}');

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
                r.dtcs.addAll(parseGenericDtcs(reply, saeCodes: t.tx == 0x7E0));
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
    if (options.restore) {
      await at('ATSH7DF');
      await at('ATCRA');
      await at('ATFCSM0');
      await at('ATAR');
    }
  }
}
