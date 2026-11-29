import 'dart:convert';

import '../uds/module_scan.dart';
import 'dongle_session.dart';

/// High-level VAG UDS operations over a binary-framed dongle.
///
/// The dongle runs ISO-TP itself; before talking to a specific control module
/// you select the IsoTp protocol and tell the dongle the request/response CAN
/// ids (see [setCanIds]). VAG modules use the well-known id pairs listed in
/// [vagUdsModules].
///
/// Identifiers (DIDs) are 2 bytes, big-endian on the wire (`22 06 00` reads
/// long coding 0x0600). CAN ids in [setCanIds] are 4 bytes, little-endian,
/// with bit 31 set for 29-bit ids.
class DongleVag {
  DongleVag(this.session);

  final DongleSession session;

  static const int didLongCoding = 0x0600;
  static const int didPartNumber = 0xF187;
  static const int didSoftwareVersion = 0xF189;
  static const int didHardwareNumber = 0xF191;
  static const int didSystemName = 0xF197;

  /// 29-bit extended id flag OR'd into the CAN id before encoding.
  static const int _extendedFlag = 0x80000000;

  static List<int> _did(int id) => [id >> 8 & 0xFF, id & 0xFF];

  static List<int> _canId(int id, bool extended) {
    final v = id | (extended ? _extendedFlag : 0);
    return [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
  }

  /// Throws [DongleNegativeResponse] when [data] is `7F <sid> <nrc>`.
  static void _rejectNegative(List<int> data) {
    if (data.length >= 3 && data[0] == 0x7F) {
      throw DongleNegativeResponse(data[1], data[2]);
    }
  }

  static String _ascii(List<int> b) =>
      latin1.decode([for (final x in b) if (x >= 0x20 && x < 0x7F) x]).trim();

  /// Point the dongle at a specific control module.
  ///
  /// Sends IoControl `0x22 0x00` (response CAN id) then `0x22 0x01` (request
  /// CAN id). For VAG UDS the request id is the tester->ECU id (e.g. 0x7E0)
  /// and the response id is the ECU->tester id (e.g. 0x7E8).
  Future<void> setCanIds(int requestCanId, int responseCanId, {bool extended = false}) async {
    await session.ioControl(0x00, _canId(responseCanId, extended));
    await session.ioControl(0x01, _canId(requestCanId, extended));
  }

  Future<void> connect({DongleProtocol protocol = DongleProtocol.isoTp}) =>
      session.setProtocol(protocol);

  /// `10 <type>` — diagnostic session control. Returns true on `50 <type>`.
  Future<bool> sessionControl(int type) async {
    final data = await session.sendRequest([0x10, type]);
    _rejectNegative(data);
    return data.isNotEmpty && data[0] == 0x50;
  }

  Future<void> testerPresent() async {
    final data = await session.sendRequest([0x3E, 0x00]);
    _rejectNegative(data);
  }

  /// `22 <did_hi> <did_lo>` — read data by identifier. Returns the payload
  /// after the `62 <did>` echo.
  Future<List<int>> readDid(int did) async {
    final data = await session.sendRequest([0x22, ..._did(did)]);
    _rejectNegative(data);
    if (data.length >= 3 && data[0] == 0x62) return data.sublist(3);
    return data;
  }

  /// `2E <did> <bytes>` — write data by identifier. Returns true on `6E <did>`.
  Future<bool> writeDid(int did, List<int> bytes) async {
    final data = await session.sendRequest([0x2E, ..._did(did), ...bytes]);
    _rejectNegative(data);
    return data.length >= 3 && data[0] == 0x6E;
  }

  /// Read VW long coding (DID 0x0600).
  Future<List<int>> readLongCoding() => readDid(didLongCoding);

  /// Write VW long coding (DID 0x0600).
  Future<bool> writeLongCoding(List<int> bytes) => writeDid(didLongCoding, bytes);

  /// `19 02 <mask>` — read DTC information by status mask.
  Future<List<UdsDtc>> readDtcs({int statusMask = 0x0C}) async {
    final data = await session.sendRequest([0x19, 0x02, statusMask]);
    _rejectNegative(data);
    return parseUdsDtcs(data);
  }

  /// `14 FF FF FF` — clear diagnostic information.
  Future<bool> clearDtcs() async {
    final data = await session.sendRequest([0x14, 0xFF, 0xFF, 0xFF]);
    _rejectNegative(data);
    return data.isNotEmpty && data[0] == 0x54;
  }

  /// `27 <level>` — request a security-access seed.
  Future<List<int>> requestSeed([int level = 0x01]) async {
    final data = await session.sendRequest([0x27, level]);
    _rejectNegative(data);
    if (data.length >= 3 && data[0] == 0x67) return data.sublist(2);
    return data;
  }

  /// `27 <level+1> <key>` — send the security-access key.
  Future<bool> sendKey(List<int> key, [int level = 0x01]) async {
    final data = await session.sendRequest([0x27, level + 1, ...key]);
    _rejectNegative(data);
    return data.isNotEmpty && data[0] == 0x67;
  }

  /// Best-effort DID read: returns null on any error (negative response or
  /// link error) so optional identifiers never abort a scan.
  Future<List<int>?> _readDidOptional(int did) async {
    try {
      return await readDid(did);
    } on DongleNegativeResponse {
      return null;
    } on DongleException {
      return null;
    }
  }

  /// Scan one control module: set its CAN ids, then read identification,
  /// long coding and fault memory. Never throws for a missing module.
  Future<ModuleResult> scanModule(UdsModule module) async {
    final result = ModuleResult(module);
    try {
      await setCanIds(module.tx, module.rx);
      final pn = await readDid(didPartNumber);
      result.present = true;
      result.partNumber = _ascii(pn);

      final sw = await _readDidOptional(didSoftwareVersion);
      result.softwareVersion = sw == null ? null : _ascii(sw);
      final hw = await _readDidOptional(didHardwareNumber);
      result.hardwareNumber = hw == null ? null : _ascii(hw);
      final name = await _readDidOptional(didSystemName);
      result.systemName = name == null ? null : _ascii(name);

      final coding = await _readDidOptional(didLongCoding);
      result.codingHex = coding == null || coding.isEmpty
          ? null
          : coding.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();

      try {
        result.dtcs.addAll(await readDtcs());
      } on DongleNegativeResponse {
        result.note = 'Fault memory not readable';
      } on DongleException {
        result.note = 'Fault memory not readable';
      }
    } on DongleNegativeResponse {
      result.note = 'Module did not respond';
    } on DongleException {
      result.note = 'Module did not respond';
    }
    return result;
  }
}

/// Scan the common VW-group control modules over a binary-framed dongle.
///
/// The session must already be attached. [connect] sets the IsoTp protocol.
Future<List<ModuleResult>> scanVagModules(
  DongleSession session, {
  List<UdsModule> modules = vagUdsModules,
  bool connect = true,
  void Function(int done, int total, ModuleResult latest)? onProgress,
}) async {
  final vag = DongleVag(session);
  if (connect) await vag.connect();
  final results = <ModuleResult>[];
  for (final m in modules) {
    final r = await vag.scanModule(m);
    results.add(r);
    onProgress?.call(results.length, modules.length, r);
  }
  return results;
}
