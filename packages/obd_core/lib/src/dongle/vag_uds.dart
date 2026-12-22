import 'dart:convert';

import '../uds/module_scan.dart';
import 'data_object.dart';
import 'dongle_session.dart';

/// Routine-control subfunctions (`0x31 <sub>`).
enum RoutineAction {
  start(0x01),
  stop(0x02),
  requestResults(0x03);

  const RoutineAction(this.sub);
  final int sub;
}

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

  /// VW diagnostic-session types (`10 <type>`). "Control" and the two
  /// programming variants are VW-specific; the others are the plain UDS ones.
  static const int sessionDefault = 0x01;
  static const int sessionProgramming = 0x02;
  static const int sessionExtended = 0x03;
  static const int sessionVwControl = 0x04;
  static const int sessionDevel = 0x40;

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

  /// `10 03` — extended diagnostic session, the usual prerequisite for
  /// coding and adaptation writes.
  Future<bool> enterExtendedSession() => sessionControl(sessionExtended);

  /// `10 01` — back to the default session.
  Future<bool> enterDefaultSession() => sessionControl(sessionDefault);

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

  /// Read a data object by identifier.
  ///
  /// Adaptation channels and measuring values are ordinary data identifiers on
  /// UDS modules, so the request is the same `22 <did>` as [readDid]; this
  /// name only records intent.
  Future<List<int>> readDataObject(int did) => readDid(did);

  /// Write a data object by identifier (`2E <did> <bytes>`).
  ///
  /// Most modules require an extended session ([enterExtendedSession]) and,
  /// on newer cars, a successful [securityAccess] before they accept the
  /// write.
  Future<bool> writeDataObject(int did, List<int> bytes) =>
      writeDid(did, bytes);

  /// `2F <did> <control>` — IO control by identifier (VW "Stellglieddiagnose"
  /// actuator test): activates or deactivates one actuator output.
  ///
  /// VW keeps the control record to a single byte rather than the generic
  /// ISO 14229 controlOptionRecord/controlEnableMaskRecord pair: `on` sends
  /// `0x01` (activate) or `0x00` (deactivate, return control to the ECU).
  /// Returns true on the `6F <did> ...` echo.
  Future<bool> ioControl(int did, bool on) async {
    final data = await session.sendRequest([0x2F, ..._did(did), on ? 0x01 : 0x00]);
    _rejectNegative(data);
    return data.isNotEmpty && data[0] == 0x6F;
  }

  /// Read one adaptation channel: the `did` payload plus the [entry]'s field
  /// decoded out of it.
  Future<AdaptationValue> readAdaptation(AdaptationEntry entry) async {
    final bytes = await readDid(entry.did);
    return AdaptationValue(entry, bytes, entry.spec.decode(bytes));
  }

  /// Read many channels, fetching each distinct `did` only once.
  ///
  /// Channels whose field does not fit the returned payload are skipped rather
  /// than failing the batch, since a module may answer with a shorter block
  /// than the description expects.
  Future<List<AdaptationValue>> readAdaptations(
    List<AdaptationEntry> entries,
  ) async {
    final byDid = <int, List<AdaptationEntry>>{};
    for (final e in entries) {
      byDid.putIfAbsent(e.did, () => []).add(e);
    }
    final out = <AdaptationValue>[];
    for (final group in byDid.entries) {
      final bytes = await readDid(group.key);
      for (final entry in group.value) {
        if (!entry.spec.fitsIn(bytes.length)) continue;
        out.add(AdaptationValue(entry, bytes, entry.spec.decode(bytes)));
      }
    }
    return out;
  }

  /// Write one field of an adaptation channel.
  ///
  /// Reads the current payload first and changes only the bits belonging to
  /// [entry], so other fields packed into the same identifier survive.
  Future<bool> writeAdaptation(AdaptationEntry entry, num value) async {
    if (entry.spec.readOnly) {
      throw StateError('${entry.spec.name} is read-only');
    }
    final bytes = await readDid(entry.did);
    if (!entry.spec.fitsIn(bytes.length)) {
      throw RangeError(
        '${entry.spec.name} needs ${entry.spec.byteLength} bytes, '
        'module returned ${bytes.length}',
      );
    }
    final updated = List<int>.of(bytes);
    entry.spec.writeInto(updated, value);
    return writeDid(entry.did, updated);
  }

  /// Probe a range of data identifiers and return the payloads that answered.
  ///
  /// Read-only: sends `22 <did>` for each id and keeps the positive
  /// `62 <did> ...` replies. This is how a data pack is bootstrapped for a
  /// module before any labels are known — absent identifiers are rejected
  /// almost immediately, and a per-identifier [timeout] stops a silent module
  /// from stalling the sweep.
  ///
  /// The default window starts at the long-coding identifier; adaptation
  /// identifiers are module-specific, so widen [to] (or narrow [from]) as
  /// needed. A sweep of a whole module is a slow, bus-heavy operation: prefer
  /// small ranges and an ignition-on car.
  Future<Map<int, List<int>>> scanDataIdentifiers({
    int from = 0x0600,
    int to = 0x06FF,
    Duration timeout = const Duration(milliseconds: 800),
    bool Function(int did)? include,
    void Function(int done, int total)? onProgress,
  }) async {
    final found = <int, List<int>>{};
    final total = to - from + 1;
    var done = 0;
    for (var did = from; did <= to; did++) {
      done++;
      if (include != null && !include(did)) {
        onProgress?.call(done, total);
        continue;
      }
      try {
        final data =
            await session.sendRequest([0x22, ..._did(did)], timeout: timeout);
        if (data.length >= 3 &&
            data[0] == 0x62 &&
            data[1] == (did >> 8) &&
            data[2] == (did & 0xFF)) {
          found[did] = data.sublist(3);
        }
      } on DongleNegativeResponse {
        // Identifier not supported on this module.
      } on DongleException {
        // Timeout or link hiccup: keep sweeping.
      }
      onProgress?.call(done, total);
    }
    return found;
  }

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

  /// Open a security-access level, computing the key from the seed.
  ///
  /// VAG modules use several seed/key algorithms and some are vehicle
  /// specific, so the mapping is supplied by the caller. Returns true when
  /// access is granted, including when the module answers with an all-zero
  /// seed because the level is already unlocked.
  Future<bool> securityAccess(
    List<int> Function(List<int> seed) keyFor, {
    int level = 0x01,
  }) async {
    final seed = await requestSeed(level);
    if (seed.isEmpty || seed.every((b) => b == 0)) return true;
    return sendKey(keyFor(seed), level);
  }

  /// `31 <action> <routineId> <params...>` — routine control: VW's "dojob"
  /// guided functions (basic settings, calibration, service resets) are each
  /// a named routine rather than a plain adaptation channel on UDS modules.
  ///
  /// A pending reply (`NRC 0x78`) is already retried by
  /// [DongleSession.sendRequest], so a long-running routine (e.g. throttle
  /// adaptation) is simply awaited rather than polled here. [params] is the
  /// optional record VW sends with [RoutineAction.start]; returns the
  /// routine's status/result record after the `71 <action> <routineId>` echo.
  Future<List<int>> routineControl(
    int routineId,
    RoutineAction action, [
    List<int> params = const [],
  ]) async {
    final data = await session.sendRequest(
      [0x31, action.sub, ..._did(routineId), ...params],
    );
    _rejectNegative(data);
    if (data.length >= 4 && data[0] == 0x71) return data.sublist(4);
    return data;
  }

  /// `31 01 <routineId> <params>` — start a routine.
  Future<List<int>> startRoutine(int routineId, [List<int> params = const []]) =>
      routineControl(routineId, RoutineAction.start, params);

  /// `31 02 <routineId>` — stop a routine.
  Future<List<int>> stopRoutine(int routineId) =>
      routineControl(routineId, RoutineAction.stop);

  /// `31 03 <routineId>` — request a (possibly still-running) routine's results.
  Future<List<int>> routineResults(int routineId) =>
      routineControl(routineId, RoutineAction.requestResults);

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
