/// Read-only control-module scan over UDS (ISO 14229) on 11-bit CAN, driven
/// through an ELM327: set the request header, receive filter and ISO-TP flow
/// control per module, then read identification, coding and fault memory.
///
/// Addresses are the widely published VW-group UDS CAN pairs plus the ones
/// seen answering on the owner's cars. Modules that still use the older
/// TP2.0/KWP2000 transport (common on pre-MQB cars) will not answer here and
/// are reported as "not found"; their TP2.0 addresses are in
/// [vagTp20Modules] for the TP2.0 transport.
library;

import 'dart:convert';

import '../dtc.dart';
import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../log/rev_log.dart';

final _log = RevLog.of('modules');

class UdsModule {
  const UdsModule(this.address, this.name, this.tx, this.rx);

  /// VW diagnostic address as shown in workshop tools ("01", "17" …).
  final String address;
  final String name;
  final int tx;
  final int rx;

  String get txHex => tx.toRadixString(16).toUpperCase().padLeft(3, '0');
  String get rxHex => rx.toRadixString(16).toUpperCase().padLeft(3, '0');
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
  UdsDtc(this.code, this.ftb, this.status);
  final String code;
  final int ftb;
  final int status;

  bool get confirmed => status & 0x08 != 0;
  bool get pending => status & 0x04 != 0;
  bool get activeNow => status & 0x01 != 0;
  bool get warningLamp => status & 0x80 != 0;
  String get description => describeDtc(code);
  String get failureType => failureTypeText(ftb);
  String get statusText => [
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
  bool present = false;
  String? partNumber; // F187
  String? softwareVersion; // F189
  String? hardwareNumber; // F191
  String? systemName; // F197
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

/// Scan [modules]. The session must be initialised on an 11-bit CAN car.
/// Restores normal OBD addressing (7DF broadcast) afterwards.
Future<List<ModuleResult>> scanUdsModules(
  ElmSession s, {
  List<UdsModule> modules = vagUdsModules,
  void Function(int done, int total, ModuleResult latest)? onProgress,
}) async {
  if (s.protocol.isCan && s.protocol.is29Bit) {
    throw StateError('Module scan supports 11-bit CAN cars only');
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

  final results = <ModuleResult>[];
  try {
    await at('ATFCSD300000'); // flow control: clear-to-send, no block limit, no gap
    await at('ATFCSM1');
    for (final m in modules) {
      final r = ModuleResult(m);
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
      _log.fine('${m.address} ${m.name}: ${r.present ? 'found' : 'no answer'}');
      results.add(r);
      onProgress?.call(results.length, modules.length, r);
    }
  } finally {
    // Back to functional OBD addressing so live data keeps working.
    await at('ATSH7DF');
    await at('ATCRA');
    await at('ATFCSM0');
    await at('ATAR');
  }
  return results;
}
