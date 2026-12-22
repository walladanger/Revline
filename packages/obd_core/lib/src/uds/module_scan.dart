/// Read-only control-module scan on 11-bit CAN, driven through an ELM327.
///
/// First UDS (ISO 14229): set the request header, receive filter and ISO-TP
/// flow control per module, then read identification, coding and fault
/// memory. Then, for every address that didn't answer and has a known VW
/// TP2.0 address, a TP2.0 channel (KWP2000): identification `1A 9B` (or the
/// UDS-style `22 F187` newer modules want) and the fault list `18`. That is
/// the order the iCarsoft VCI uses, and on the owner's 2014 cars most modules
/// only answer over TP2.0.
///
/// Addresses are the widely published VW-group UDS CAN pairs plus the ones
/// seen answering on the owner's cars ([vagUdsModules], [vagTp20Modules]).
library;

import 'dart:convert';

import '../dtc.dart';
import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../elm/protocols.dart';
import '../log/rev_log.dart';
import '../tp20/can_port.dart';
import '../tp20/elm_can_port.dart';
import '../tp20/kwp2000.dart';
import '../tp20/tp20_channel.dart';

final _log = RevLog.of('modules');

/// A CAN module scan was started on a car whose OBD bus isn't CAN (J1850,
/// ISO 9141-2 or KWP2000 K-line, as on most pre-2008 cars). Nothing was sent.
class NotCanBusException implements Exception {
  NotCanBusException(this.protocol);
  final ObdProtocol protocol;

  String get message => 'No CAN modules to scan: this car uses ${protocol.description}, not CAN. '
      'Module scanning needs a CAN car (most 2008 and later models).';

  @override
  String toString() => message;
}

/// Throws [NotCanBusException] when the session's bus is known and isn't CAN.
void requireCanBus(ElmSession s) {
  if (s.protocol != ObdProtocol.auto && !s.protocol.isCan) throw NotCanBusException(s.protocol);
}

class UdsModule {
  const UdsModule(this.address, this.name, this.tx, this.rx);

  /// VW diagnostic address as shown in workshop tools ("01", "17" …).
  final String address;
  final String name;
  final int tx;
  final int rx;

  String get txHex => tx.toRadixString(16).toUpperCase().padLeft(tx > 0x7FF ? 8 : 3, '0');
  String get rxHex => rx.toRadixString(16).toUpperCase().padLeft(rx > 0x7FF ? 8 : 3, '0');
}

/// Common VW-group UDS addresses (request → response CAN id).
///
/// 37, 53, 55, 65, 75 and 77 were added from iCarsoft traces of the owner's
/// cars (2014 Audi A5 8T and 2014 VW CC); every entry the cars answered is
/// checked against `test/fixtures/vag_module_map.json`. The answer always
/// comes back on the request id + 0x6A (+ 8 for 0x7E0 / 0x7E1).
const vagUdsModules = <UdsModule>[
  UdsModule('01', 'Engine electronics', 0x7E0, 0x7E8),
  UdsModule('02', 'Transmission electronics', 0x7E1, 0x7E9),
  UdsModule('03', 'Brake electronics (ABS/ESC)', 0x713, 0x77D),
  UdsModule('08', 'Climate control', 0x746, 0x7B0),
  UdsModule('09', 'Central electrics', 0x70E, 0x778),
  UdsModule('15', 'Airbag', 0x715, 0x77F),
  UdsModule('16', 'Steering column electronics', 0x70C, 0x776),
  UdsModule('17', 'Instrument cluster', 0x714, 0x77E),
  UdsModule('19', 'Diagnostic gateway', 0x710, 0x77A),
  UdsModule('37', 'Navigation', 0x76C, 0x7D6),
  UdsModule('42', 'Driver door', 0x74A, 0x7B4),
  UdsModule('44', 'Power steering', 0x712, 0x77C),
  UdsModule('52', 'Passenger door', 0x74B, 0x7B5),
  UdsModule('53', 'Parking brake', 0x752, 0x7BC),
  UdsModule('55', 'Headlamp range control', 0x754, 0x7BE),
  UdsModule('5F', 'Infotainment', 0x773, 0x7DD),
  UdsModule('65', 'Tyre pressure monitoring', 0x70B, 0x775),
  UdsModule('75', 'Emergency call / telematics', 0x767, 0x7D1),
  UdsModule('77', 'Telephone', 0x76B, 0x7D5),
];

/// VW control-module designations (Jxxx / Gxx / Exx / Rxxx) to their
/// conventional names. Recovered from the `libVag.so` symbol catalogue
/// (module prefixes of 63,638 exported functions); "known" entries are the
/// well-established VW designations, "inferred" ones are best-effort and may
/// need verification against a workshop manual.
const vagModuleNames = <String, String>{
  'J104': 'Brake electronics (ABS/ESC)',
  'J136': 'Seat/mirror memory',
  'J197': 'Level control (suspension)',
  'J217': 'Automatic transmission',
  'J255': 'A/C control',
  'J285': 'Instrument cluster',
  'J338': 'Throttle valve control',
  'J364': 'Auxiliary heater',
  'J500': 'Power steering',
  'J518': 'Access/start authorisation (KESSY)',
  'J519': 'Body control module (BCM)',
  'J527': 'Steering column electronics',
  'J533': 'Diagnostic gateway',
  'J539': 'Brake booster',
  'J623': 'Engine control unit',
  'J743': 'Mechatronic (DSG gearbox)',
  'J745': 'Headlight range control',
  'J775': 'Head-up display / systems',
  'J794': 'Infotainment display/control',
  'J840': 'Battery control',
  'J979': 'Sensor electronics',
  'G85': 'Steering angle sensor',
  'E87': 'A/C operating display',
  'R242': 'Tyre pressure monitor antenna',
};

/// A VW-group module reached over VW TP2.0 (KWP2000 on CAN): the tester opens
/// a channel by sending `<logical> C0 …` on 0x200, the module answers on
/// 0x200 + [logical] with the channel ids to use.
class Tp20Module {
  const Tp20Module(this.address, this.name, this.logical);

  /// VW diagnostic address as shown in workshop tools ("01", "53" …).
  final String address;
  final String name;

  /// TP2.0 destination byte in the channel setup frame. Not always the
  /// workshop address: airbag 15 is 0x05, parking brake 53 is 0x19.
  final int logical;

  String get logicalHex => logical.toRadixString(16).toUpperCase().padLeft(2, '0');
}

/// TP2.0 addresses seen answering on the owner's cars (iCarsoft traces of the
/// 2014 Audi A5 8T and 2014 VW CC, `test/fixtures/vag_module_map.json`).
/// One address can be UDS on one car and TP2.0 on another (17 and 53 are),
/// so a scan tries UDS first and then TP2.0, the way the iCarsoft VCI does.
const vagTp20Modules = <Tp20Module>[
  Tp20Module('01', 'Engine electronics', 0x01),
  Tp20Module('02', 'Transmission electronics', 0x02),
  Tp20Module('03', 'Brake electronics (ABS/ESC)', 0x03),
  Tp20Module('08', 'Climate control', 0x2C),
  Tp20Module('09', 'Central electrics', 0x20),
  Tp20Module('15', 'Airbag', 0x05),
  Tp20Module('16', 'Steering column electronics', 0x2A),
  Tp20Module('17', 'Instrument cluster', 0x07),
  Tp20Module('19', 'Diagnostic gateway', 0x1F),
  Tp20Module('25', 'Immobiliser', 0x14),
  Tp20Module('36', 'Driver seat adjustment', 0x26),
  Tp20Module('42', 'Driver door', 0x22),
  Tp20Module('44', 'Power steering', 0x09),
  Tp20Module('46', 'Comfort system central module', 0x21),
  Tp20Module('47', 'Sound system', 0x53),
  Tp20Module('4F', 'Central electrics 2', 0x28),
  Tp20Module('52', 'Passenger door', 0x23),
  Tp20Module('53', 'Parking brake', 0x19),
  Tp20Module('56', 'Radio', 0x52),
  Tp20Module('5F', 'Infotainment', 0x4D),
  Tp20Module('61', 'Battery regulation', 0x33),
  Tp20Module('6C', 'Rear view camera', 0x49),
];

/// Every address [scanUdsModules] tries by default, in scan-result order.
List<String> vagScanAddresses({bool tp20 = true}) =>
    {for (final m in vagUdsModules) m.address, if (tp20) for (final m in vagTp20Modules) m.address}.toList()..sort();

/// The TP2.0 entry for a workshop [address], if one is known.
Tp20Module? vagTp20Module(String address) {
  for (final m in vagTp20Modules) {
    if (m.address == address) return m;
  }
  return null;
}

/// ISO 15031-6 / SAE J2012 failure-type byte (the 3rd byte of a UDS DTC).
String failureTypeText(int ftb) => switch (ftb) {
      0x00 => 'No sub-type information',
      0x01 => 'General electrical failure',
      0x02 => 'General signal failure',
      0x03 => 'FM/PWM failure',
      0x04 => 'System internal failure',
      0x05 => 'System programming failure',
      0x06 => 'Algorithm-based failure',
      0x07 => 'Mechanical failure',
      0x08 => 'Bus signal / message failure',
      0x09 => 'Component failure',
      0x11 => 'Circuit short to ground',
      0x12 => 'Circuit short to battery',
      0x13 => 'Circuit open',
      0x14 => 'Circuit short to ground or open',
      0x15 => 'Circuit short to battery or open',
      0x16 => 'Circuit voltage below threshold',
      0x17 => 'Circuit voltage above threshold',
      0x1C => 'Circuit voltage out of range',
      0x1F => 'Circuit intermittent',
      0x21 => 'Signal amplitude < minimum',
      0x22 => 'Signal amplitude > maximum',
      0x29 => 'Signal invalid',
      0x31 => 'No signal',
      0x62 => 'Signal compare failure',
      0x64 => 'Signal plausibility failure',
      0x71 => 'Actuator stuck',
      0x72 => 'Actuator stuck open',
      0x73 => 'Actuator stuck closed',
      0x81 => 'Invalid serial data received',
      0x87 => 'Missing message',
      0x88 => 'Bus off',
      0x92 => 'Performance or incorrect operation',
      0x96 => 'Component internal failure',
      0x98 => 'Component or system over temperature',
      _ => 'Failure type 0x${ftb.toRadixString(16).toUpperCase().padLeft(2, '0')}',
    };

class UdsDtc {
  UdsDtc(this.code, this.ftb, this.status, {this.kwp = false, this.kw1281 = false});

  /// A KW1281 fault (K-line): [status] is the elaboration byte (bit 7 =
  /// intermittent, the rest = VW fault type).
  factory UdsDtc.kw1281(String code, int elaboration) => UdsDtc(code, 0, elaboration, kw1281: true);

  /// A KWP2000 fault (TP2.0 or K-line): [status] is the ISO 14230 status
  /// byte, there is no failure-type byte, and [code] may be a VW five-digit
  /// code ("01314") instead of an SAE one.
  factory UdsDtc.kwp(KwpDtc d) => UdsDtc(d.code, 0, d.status, kwp: true);

  final String code;
  final int ftb;
  final int status;
  final bool kwp;
  final bool kw1281;

  bool get confirmed => kw1281 || (kwp ? (status >> 5) & 1 == 1 : status & 0x08 != 0);
  bool get pending => !kw1281 && (kwp ? (status >> 5) & 3 == 2 : status & 0x04 != 0);
  bool get activeNow => kw1281 ? status & 0x80 == 0 : (kwp ? (status >> 6) & 1 == 1 : status & 0x01 != 0);
  bool get warningLamp => !kw1281 && status & 0x80 != 0;
  String get description => describeDtc(code);
  String get failureType => kw1281
      ? 'Fault type ${status & 0x7F}'
      : kwp
          ? (status & 0x0F == 0 ? 'No fault type' : 'Fault type ${status & 0x0F}')
          : failureTypeText(ftb);
  String get statusText => kw1281
      ? '${status & 0x80 != 0 ? 'Intermittent' : 'Stored'} · elaboration 0x${status.toRadixString(16).toUpperCase().padLeft(2, '0')}'
      : kwp
      ? KwpDtc(0, status, sae: true).statusText
      : [
          if (activeNow) 'Active',
          if (confirmed) 'Confirmed',
          if (pending) 'Pending',
          if (!activeNow && !confirmed && !pending) 'Stored (not current)',
          if (warningLamp) 'Warning lamp',
        ].join(' · ');
}

class ModuleResult {
  ModuleResult(this.module);
  final UdsModule module;

  /// How the module answered: 'UDS' or 'TP2.0'.
  String transport = 'UDS';

  /// The TP2.0 address tried / used, when there is one.
  Tp20Module? tp20;

  /// TP2.0 channel ids, "740 → 300" (tester sends → module sends).
  String? channel;
  bool present = false;
  String? vin; // F190
  String? partNumber; // F187
  String? softwareVersion; // F189
  String? hardwareNumber; // F191
  String? systemName; // F197
  String? serialNumber; // F18C
  String? supplierSoftware; // F194
  String? codingHex; // 0600 (VW long coding)
  final dtcs = <UdsDtc>[];
  String? note;
}

String _ascii(List<int> b) =>
    latin1.decode([for (final x in b) if (x >= 0x20 && x < 0x7F) x]).trim();

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join();

/// Positive answer to [request] from the module, skipping "response pending" (7F xx 78).
List<int>? _positive(List<ObdMessage> msgs, int sid) {
  for (final m in msgs) {
    if (m.data.isNotEmpty && m.data[0] == sid + 0x40) return m.data;
  }
  return null;
}

/// Parse a `59 02 <mask> (DTC_H DTC_M FTB STATUS)*` response.
List<UdsDtc> parseUdsDtcs(List<int> data) {
  final out = <UdsDtc>[];
  if (data.length < 3 || data[0] != 0x59) return out;
  for (var i = 3; i + 3 < data.length; i += 4) {
    if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 0) continue;
    out.add(UdsDtc(decodeDtcBytes(data[i], data[i + 1]), data[i + 2], data[i + 3]));
  }
  return out;
}

/// Scan [modules] over UDS, then [tp20Modules] over TP2.0 for every address
/// that didn't answer (pass [tp20] false for UDS only). The session must be
/// initialised on an 11-bit CAN car. Results come back in address order;
/// normal OBD addressing (7DF broadcast, ISO-TP formatting) is restored.
Future<List<ModuleResult>> scanUdsModules(
  ElmSession s, {
  List<UdsModule> modules = vagUdsModules,
  List<Tp20Module> tp20Modules = vagTp20Modules,
  bool tp20 = true,
  void Function(int done, int total, ModuleResult latest)? onProgress,
  CanPort Function(ElmSession s)? canPort,
}) async {
  requireCanBus(s);
  if (s.protocol.isCan && s.protocol.is29Bit) {
    throw StateError('Module scan supports 11-bit CAN cars only');
  }
  final uds = {for (final m in modules) m.address: m};
  final tp = {if (tp20) for (final m in tp20Modules) m.address: m};
  final addresses = {...uds.keys, ...tp.keys}.toList()..sort();
  final results = <String, ModuleResult>{};
  void done(ModuleResult r) {
    results[r.module.address] = r;
    _log.fine('${r.module.address} ${r.module.name}: ${r.present ? 'found (${r.transport})' : 'no answer'}');
    onProgress?.call(results.length, addresses.length, r);
  }

  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  Future<List<int>?> did(int id) async {
    final req = '22${id.toRadixString(16).padLeft(4, '0').toUpperCase()}';
    try {
      final data = _positive(await s.request(req, timeout: const Duration(milliseconds: 1500)), 0x22);
      if (data == null || data.length < 3) return null;
      return data.sublist(3);
    } on ElmException {
      return null;
    }
  }

  // ── pass 1: UDS ──
  final later = <ModuleResult>[];
  try {
    await at('ATFCSD300000'); // flow control: clear-to-send, no block limit, no gap
    await at('ATFCSM1');
    for (final a in addresses) {
      final m = uds[a];
      if (m == null) continue;
      final r = ModuleResult(m)..tp20 = tp[a];
      await at('ATSH${m.txHex}');
      await at('ATCRA${m.rxHex}');
      await at('ATFCSH${m.txHex}');
      final pn = await did(0xF187);
      if (pn != null) {
        r.present = true;
        r.partNumber = _ascii(pn);
        final sw = await did(0xF189);
        r.softwareVersion = sw == null ? null : _ascii(sw);
        final hw = await did(0xF191);
        r.hardwareNumber = hw == null ? null : _ascii(hw);
        final name = await did(0xF197);
        r.systemName = name == null ? null : _ascii(name);
        final coding = await did(0x0600);
        r.codingHex = coding == null || coding.isEmpty ? null : _hex(coding);
        for (final req in const ['19020C', '1902FF']) {
          try {
            final data = _positive(await s.request(req, timeout: const Duration(seconds: 2)), 0x19);
            if (data != null) {
              r.dtcs.addAll(parseUdsDtcs(data));
              break;
            }
          } on ElmException catch (e) {
            if (!e.isBenign) r.note = 'Fault memory not readable (${e.kind.name})';
          }
        }
      }
      if (r.present || r.tp20 == null) {
        done(r);
      } else {
        later.add(r);
      }
    }
  } finally {
    // Back to functional OBD addressing so live data keeps working.
    await at('ATSH7DF');
    await at('ATCRA');
    await at('ATFCSM0');
    await at('ATAR');
  }

  // ── pass 2: TP2.0 for the rest ──
  for (final a in addresses) {
    if (!uds.containsKey(a) && tp.containsKey(a)) {
      later.add(ModuleResult(UdsModule(a, tp[a]!.name, 0, 0))..tp20 = tp[a]);
    }
  }
  later.sort((x, y) => x.module.address.compareTo(y.module.address));
  if (later.isNotEmpty) {
    final port = canPort?.call(s) ?? ElmCanPort(s);
    try {
      String? adapterProblem;
      for (final r in later) {
        if (adapterProblem != null) {
          r.note = 'TP2.0 not tried: $adapterProblem';
        } else {
          try {
            await scanTp20Module(port, r);
          } on Tp20Exception catch (e) {
            // the adapter can't do raw CAN: no point asking the other modules
            adapterProblem = e.message;
            r.note = 'TP2.0: ${e.message}';
            _log.warning('TP2.0 pass stopped: ${e.message}');
          }
        }
        done(r);
      }
    } finally {
      await port.release();
      await at('ATSH7DF');
      await at('ATAR');
    }
  }
  return [for (final a in addresses) results[a]!];
}

/// Read one TP2.0 module into [r] (read-only: identification and fault list,
/// no session change). Leaves [r] not present when nothing answers.
Future<void> scanTp20Module(CanPort port, ModuleResult r) async {
  final t = r.tp20!;
  final ch = Tp20Channel(port, t.logical);
  try {
    if (!await ch.open()) return;
    r
      ..present = true
      ..transport = 'TP2.0'
      ..channel = '${_id3(ch.txId!)} → ${_id3(ch.rxId!)}';
    final ident = KwpIdent.parse(await ch.request(const [0x1A, 0x9B]));
    if (ident != null) {
      r
        ..partNumber = ident.partNumber
        ..softwareVersion = ident.softwareVersion
        ..systemName = ident.component;
    } else {
      // newer modules on TP2.0 want the UDS identifiers
      Future<String?> did(int id) async {
        final a = await ch.request([0x22, id >> 8, id & 0xFF]);
        return a.length > 3 && a[0] == 0x62 ? _ascii(a.sublist(3)) : null;
      }

      r.partNumber = await did(0xF187);
      r.softwareVersion = await did(0xF189);
      r.systemName = await did(0xF197);
    }
    // the fault list: "all stored" first, then "all" (the CC engine wanted 00, the A5 modules 02)
    for (final req in const [
      [0x18, 0x00, 0xFF, 0x00],
      [0x18, 0x02, 0xFF, 0x00],
    ]) {
      final a = await ch.request(req);
      if (kwpPositive(a, 0x18)) {
        r.dtcs.addAll(parseKwpDtcs(a, sae: t.address == '01').map(UdsDtc.kwp));
        break;
      }
    }
  } on Tp20Exception catch (e) {
    if (e.kind == Tp20Error.adapter) rethrow;
    r.note = 'TP2.0: ${e.message}';
  } finally {
    try {
      await ch.close();
    } on Tp20Exception {
      // the channel times out on the module's side anyway
    }
  }
}

String _id3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');
