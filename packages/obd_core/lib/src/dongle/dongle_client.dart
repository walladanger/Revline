import 'dart:async';
import 'dart:convert';

import '../dtc.dart';
import '../handshake/connection_stages.dart';
import '../obd_client.dart' show PidReading;
import '../pids/pid_table.dart';
import '../transport.dart';
import '../uds/module_scan.dart';
import '../uds/service_function.dart'
    show GateCheck, ServiceConditions, ServiceRequirements, checkGates, gatesPass;
import 'dongle_session.dart';
import 'vag_uds.dart';

/// A write to the car refused before anything was sent: the conditions in
/// [gates] were not all met (unknown readings count as not met).
class WriteRefused implements Exception {
  WriteRefused(this.gates);
  final List<GateCheck> gates;

  List<GateCheck> get failed => [for (final g in gates) if (g.ok != true) g];

  @override
  String toString() => 'Not written, conditions not met: '
      '${failed.map((g) => '${g.label} (${g.detail})').join(', ')}. Nothing was sent to the car.';
}

/// High-level client over a binary-framed dongle, shaped like [ObdClient]
/// so Revline's `VehicleRepository` can swap one for the other.
///
/// Two faces:
/// - **VAG UDS** (long coding, DTC, security access, module scan) — the dongle's
///   primary purpose, recovered from the wire protocol; see [vag].
/// - **Generic OBD-II** (Mode 01/03/04/09 PIDs, VIN, monitor status) over the
///   dongle's `IsoTpObd2` transport with the standard functional broadcast id
///   (request 0x7DF, response 0x7E8).
enum _Mode { none, vag, obd2 }

class DongleClient {
  DongleClient(this.transport) : session = DongleSession(transport);

  final ObdTransport transport;
  final DongleSession session;
  late final DongleVag vag = DongleVag(session);

  Set<int> supportedPids = {};
  /// True only after a complete positive Mode 01 PID 00 reply from the car.
  bool carConnected = false;
  bool _multiPidOk = true;

  /// Standard OBD-II CAN ids (ISO 15765-4 functional addressing).
  static const int obd2RequestCanId = 0x7DF;
  static const int obd2ResponseCanId = 0x7E8; // engine ECU
  static const int obd2RequestCanId29 = 0x18DB33F1;
  static const int obd2ResponseCanId29 = 0x18DAF110;

  _Mode _mode = _Mode.none;

  /// Attach to the byte stream and select the native transport.
  ///
  /// With [onStage], stage events are emitted at the real transport connect,
  /// SetProtocol ACK and (for [DongleProtocol.isoTpObd2]) CAN-id configuration
  /// boundaries. No ELM firmware string is ever invented for a native dongle.
  Future<void> connect({
    DongleProtocol protocol = DongleProtocol.isoTp,
    HandshakeStageObserver? onStage,
    int attemptId = 0,
  }) async {
    final sw = Stopwatch()..start();
    void emit(
      HandshakeStageId stage,
      HandshakeStageStatus? status, {
      String? summary,
      String? error,
      String? recovery,
      String? evidence,
      HandshakeEvidenceDirection direction = HandshakeEvidenceDirection.info,
    }) {
      onStage?.call(HandshakeStageEvent(
        attemptId: attemptId,
        stage: stage,
        status: status,
        at: sw.elapsed,
        summary: summary,
        error: error,
        recovery: recovery,
        evidence: evidence == null ? null : HandshakeEvidenceLine(direction, evidence, at: sw.elapsed),
      ));
    }

    emit(HandshakeStageId.establishTransport, HandshakeStageStatus.running,
        summary: 'Opening ${transport.kind.label} transport (${transport.name})…');
    try {
      await transport.connect();
      emit(HandshakeStageId.establishTransport, HandshakeStageStatus.passed,
          summary: '${transport.kind.label} transport connected (${transport.name}).');
    } catch (e) {
      emit(HandshakeStageId.establishTransport, HandshakeStageStatus.failed,
          summary: 'Could not open ${transport.kind.label} transport.',
          error: '$e',
          recovery: 'Check the dongle is powered, in range, and not used by another app, then retry.');
      rethrow;
    }
    try {
      emit(HandshakeStageId.identifyAdapter, HandshakeStageStatus.running,
          summary: 'Attaching to binary-framed native dongle and requesting protocol ACK…',
          direction: HandshakeEvidenceDirection.tx,
          evidence: 'SetProtocol(${protocol.id})');
      session.attach();
      await session.setProtocol(protocol);
      _mode = protocol == DongleProtocol.isoTpObd2 ? _Mode.obd2 : _Mode.vag;
      emit(
        HandshakeStageId.identifyAdapter,
        HandshakeStageStatus.passed,
        summary: 'Binary-framed native dongle — protocol ACK; no AT firmware string',
        direction: HandshakeEvidenceDirection.rx,
        evidence: 'SetProtocol(${protocol.id}) ACK status 0',
      );
    } catch (e) {
      emit(HandshakeStageId.identifyAdapter, HandshakeStageStatus.failed,
          summary: 'Native dongle did not acknowledge SetProtocol.',
          error: '$e',
          recovery: 'Make sure this is a supported binary-framed native dongle and retry.');
      rethrow;
    }
    try {
      emit(HandshakeStageId.testAdapterCommands, HandshakeStageStatus.running,
          summary: protocol == DongleProtocol.isoTpObd2
              ? 'Configuring native OBD-II CAN IDs (0x7DF / 0x7E8)…'
              : 'Selecting native transport (${protocol.name})…');
      if (protocol == DongleProtocol.isoTpObd2) {
        await vag.setCanIds(obd2RequestCanId, obd2ResponseCanId);
      }
      emit(
        HandshakeStageId.testAdapterCommands,
        HandshakeStageStatus.passed,
        summary: protocol == DongleProtocol.isoTpObd2
            ? 'Native OBD-II CAN IDs configured (0x7DF / 0x7E8).'
            : 'Native transport ${protocol.name} configured.',
        direction: HandshakeEvidenceDirection.info,
        evidence: protocol == DongleProtocol.isoTpObd2
            ? 'IoControl set CAN IDs 0x7DF / 0x7E8'
            : 'SetProtocol(${protocol.id}) ACK status 0',
      );
    } catch (e) {
      emit(HandshakeStageId.testAdapterCommands, HandshakeStageStatus.failed,
          summary: 'Native dongle command configuration failed.',
          error: '$e',
          recovery: 'Check the dongle supports this native OBD-II transport and retry.');
      rethrow;
    }
  }

  Future<void> disconnect() async {
    try {
      await transport.disconnect();
    } finally {
      await session.dispose();
    }
  }

  Future<void> _ensureVag() async {
    if (_mode == _Mode.vag) return;
    await session.setProtocol(DongleProtocol.isoTp);
    _mode = _Mode.vag;
  }

  Future<void> _ensureObd2({
    bool extended = false,
    HandshakeStageObserver? onStage,
    int attemptId = 0,
    Stopwatch? clock,
  }) async {
    if (_mode == _Mode.obd2) return;
    await session.setProtocol(DongleProtocol.isoTpObd2);
    await vag.setCanIds(
      extended ? obd2RequestCanId29 : obd2RequestCanId,
      extended ? obd2ResponseCanId29 : obd2ResponseCanId,
      extended: extended,
    );
    _mode = _Mode.obd2;
    onStage?.call(HandshakeStageEvent(
      attemptId: attemptId,
      stage: HandshakeStageId.testAdapterCommands,
      status: HandshakeStageStatus.passed,
      at: clock?.elapsed ?? Duration.zero,
      summary: 'Native OBD-II CAN IDs configured (${extended ? '0x18DB33F1 / 0x18DAF110' : '0x7DF / 0x7E8'}).',
      evidence: HandshakeEvidenceLine(
        HandshakeEvidenceDirection.info,
        'IsoTpObd2 ACK and CAN IDs configured',
        at: clock?.elapsed ?? Duration.zero,
      ),
    ));
  }

  // ── VAG UDS ──────────────────────────────────────────────────────────────

  /// Scan the common VW-group control modules. Must be connected first.
  Future<List<ModuleResult>> scanModules({
    List<UdsModule> modules = vagUdsModules,
    void Function(int done, int total, ModuleResult latest)? onProgress,
  }) async {
    await _ensureVag();
    return scanVagModules(session, modules: modules, connect: false, onProgress: onProgress);
  }

  /// Read long coding (DID 0x0600) from the module at request/response CAN ids.
  Future<List<int>> readLongCoding({int tx = 0x7E0, int rx = 0x7E8}) async {
    await _ensureVag();
    await vag.setCanIds(tx, rx);
    return vag.readLongCoding();
  }

  /// RPM, speed and battery voltage for the write gates, read fresh from the
  /// engine ECU over OBD-II. The dongle has no `ATRV`, so the voltage is
  /// PID 0x42 (control module voltage); a car without it reads as unknown,
  /// which fails safe.
  Future<ServiceConditions> readConditions() async {
    final r = await readPids([pidById[0x0C]!, pidById[0x0D]!, pidById[0x42]!]);
    return ServiceConditions(
      rpm: r[0x0C]?.value,
      kmh: r[0x0D]?.value,
      volts: r[0x42]?.value,
      at: DateTime.now(),
    );
  }

  /// Write long coding to the module at request/response CAN ids.
  ///
  /// Gated like a service function: ignition on, engine off, car stationary
  /// and battery at or above [ServiceRequirements.minVolts], all read fresh
  /// first. Throws [WriteRefused] (nothing sent) when any is not met or
  /// cannot be read.
  Future<bool> writeLongCoding(List<int> bytes,
      {int tx = 0x7E0, int rx = 0x7E8, ServiceRequirements requires = const ServiceRequirements()}) async {
    final gates = checkGates(requires, await readConditions());
    if (!gatesPass(gates)) throw WriteRefused(gates);
    await _ensureVag();
    await vag.setCanIds(tx, rx);
    return vag.writeLongCoding(bytes);
  }

  /// Read UDS fault memory from a specific module.
  Future<List<UdsDtc>> readVagDtcs({int tx = 0x7E0, int rx = 0x7E8}) async {
    await _ensureVag();
    await vag.setCanIds(tx, rx);
    return vag.readDtcs();
  }

  Future<bool> clearVagDtcs({int tx = 0x7E0, int rx = 0x7E8}) async {
    await _ensureVag();
    await vag.setCanIds(tx, rx);
    return vag.clearDtcs();
  }

  // ── Generic OBD-II ───────────────────────────────────────────────────────

  /// Walk the 0x00/0x20/0x40… bitmask chain over the OBD-II transport.
  ///
  /// Stage 5/6 events are emitted only from real request/response boundaries:
  /// a valid parsed Mode 01 PID 00 frame is required to confirm the protocol
  /// and pass stage 6.
  Future<Set<int>> discoverSupportedPids({
    HandshakeStageObserver? onStage,
    int attemptId = 0,
  }) async {
    final sw = Stopwatch()..start();
    void emit(
      HandshakeStageId stage,
      HandshakeStageStatus? status, {
      String? summary,
      String? error,
      String? recovery,
      String? evidence,
      HandshakeEvidenceDirection direction = HandshakeEvidenceDirection.info,
      String? attemptedProtocol,
      String? confirmedProtocol,
    }) {
      onStage?.call(HandshakeStageEvent(
        attemptId: attemptId,
        stage: stage,
        status: status,
        at: sw.elapsed,
        summary: summary,
        error: error,
        recovery: recovery,
        attemptedProtocol: attemptedProtocol,
        confirmedProtocol: confirmedProtocol,
        evidence: evidence == null ? null : HandshakeEvidenceLine(direction, evidence, at: sw.elapsed),
      ));
    }

    const attempted = 'ISO-TP OBD-II (CAN 11-bit, 0x7DF / 0x7E8)';
    carConnected = false;
    emit(HandshakeStageId.detectProtocol, HandshakeStageStatus.running,
        summary: 'Detecting native vehicle protocol (attempted: $attempted)…',
        attemptedProtocol: attempted);
    await _ensureObd2(onStage: onStage, attemptId: attemptId, clock: sw);
    emit(HandshakeStageId.validateEcuResponse, HandshakeStageStatus.running,
        summary: 'Requesting Mode 01 PID 00 (01 00) over native dongle…',
        direction: HandshakeEvidenceDirection.tx,
        evidence: '01 00');
    final out = <int>{};
    String? failure;
    var malformed = false;
    for (var base = 0; base <= 0xC0; base += 0x20) {
      if (base != 0 && !out.contains(base)) break;
      final request = [0x01, base];
      try {
        final data = await session.sendRequest(request);
        final hex = data.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
        emit(HandshakeStageId.validateEcuResponse, null,
            direction: HandshakeEvidenceDirection.rx,
            evidence: hex.isEmpty ? '(empty)' : hex);
        if (data.length < 6 || data[0] != 0x41 || data[1] != base) {
          if (base == 0) {
            malformed = true;
            failure = data.isEmpty
                ? 'Empty or echo-only ECU response.'
                : 'Malformed or invalid ECU response: $hex';
          }
          break;
        }
        if (base == 0) {
          carConnected = true;
          emit(
            HandshakeStageId.detectProtocol,
            HandshakeStageStatus.passed,
            summary: 'Confirmed protocol: $attempted',
            attemptedProtocol: attempted,
            confirmedProtocol: attempted,
          );
          emit(
            HandshakeStageId.validateEcuResponse,
            HandshakeStageStatus.passed,
            summary: 'Valid Mode 01 PID 00 (41 00) ECU response parsed over native dongle.',
            confirmedProtocol: attempted,
          );
        }
        final d = splitMode01(data)[base];
        if (d != null) out.addAll(decodeSupportedPids(base, d));
      } on DongleException catch (e) {
        failure = '$e';
        break;
      } on DongleNegativeResponse catch (e) {
        failure = '$e';
        break;
      }
    }
    if (!carConnected) {
      emit(HandshakeStageId.detectProtocol, HandshakeStageStatus.retrying,
          summary: 'Native protocol not confirmed; waiting for a valid ECU response…',
          attemptedProtocol: attempted);
      emit(
        HandshakeStageId.validateEcuResponse,
        HandshakeStageStatus.failed,
        summary: malformed
            ? 'No valid Mode 01 PID 00 (41 00) frame was parsed.'
            : 'ECU response timed out or was not received over the native dongle.',
        error: failure ?? 'No valid Mode 01 PID 00 response received.',
        recovery: 'Turn the ignition on and check the dongle is fully seated, then retry.',
      );
    }
    return out;
  }

  /// Read the given PIDs once. Batches up to 6 per request on the CAN-based
  /// OBD-II transport, falling back to single requests if batching is rejected.
  Future<Map<int, PidReading>> readPids(List<PidDef> requested) async {
    await _ensureObd2();
    final pids = [for (final p in requested) if (p.pid <= 0xFF) p];
    final now = DateTime.now();
    final out = <int, PidReading>{};
    void absorb(List<int> data) {
      splitMode01(data).forEach((pid, d) {
        final def = pidById[pid];
        if (def == null || out.containsKey(pid)) return;
        try {
          out[pid] = PidReading(def, def.decode(d), now);
        } catch (_) {/* malformed frame */}
      });
    }

    if (_multiPidOk && pids.length > 1) {
      for (var i = 0; i < pids.length; i += 6) {
        final chunk = pids.sublist(i, i + 6 > pids.length ? pids.length : i + 6);
        try {
          absorb(await session.sendRequest([0x01, ...chunk.map((p) => p.pid)]));
        } on DongleException {
          continue;
        } on DongleNegativeResponse {
          continue;
        }
      }
      if (out.length <= 1 && pids.length > 1) _multiPidOk = false;
      if (out.length == pids.length) return out;
    }
    for (final p in pids) {
      if (out.containsKey(p.pid)) continue;
      try {
        absorb(await session.sendRequest([0x01, p.pid]));
      } on DongleException {
        /* skip */
      } on DongleNegativeResponse {
        /* skip */
      }
    }
    return out;
  }

  Future<List<Dtc>> readDtcs() async {
    await _ensureObd2();
    final out = <Dtc>[];
    for (final kind in DtcKind.values) {
      try {
        final data = await session.sendRequest([int.parse(kind.mode, radix: 16)]);
        for (final d in parseDtcPayload(data, kind, isCan: true)) {
          if (!out.contains(d)) out.add(d);
        }
      } on DongleException {
        /* skip */
      } on DongleNegativeResponse {
        /* skip */
      }
    }
    return out;
  }

  Future<bool> clearDtcs() async {
    await _ensureObd2();
    final data = await session.sendRequest([0x04], timeout: const Duration(seconds: 8));
    return data.isNotEmpty && data[0] == 0x44;
  }

  Future<MonitorStatus?> readMonitorStatus() async {
    await _ensureObd2();
    try {
      final data = await session.sendRequest([0x01, 0x01]);
      final d = splitMode01(data)[0x01];
      return d == null ? null : MonitorStatus.decode(d);
    } on DongleException {
      return null;
    } on DongleNegativeResponse {
      return null;
    }
  }

  Future<String?> readVin() => _readMode09('02', 17);
  Future<String?> readCalibrationId() => _readMode09('04', null);
  Future<String?> readEcuName() => _readMode09('0A', null);

  Future<String?> _readMode09(String infoType, int? expectedLen) async {
    await _ensureObd2();
    try {
      final data = await session.sendRequest([0x09, int.parse(infoType, radix: 16)]);
      if (data.length < 3 || data[0] != 0x49) return null;
      final bytes = data.sublist(3);
      var s = latin1.decode(bytes.where((b) => b >= 0x20 && b < 0x7F).toList()).trim();
      if (expectedLen != null && s.length > expectedLen) {
        s = s.substring(s.length - expectedLen);
      }
      return s.isEmpty ? null : s;
    } on DongleException {
      return null;
    } on DongleNegativeResponse {
      return null;
    }
  }
}

