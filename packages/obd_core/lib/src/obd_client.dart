import 'dart:async';
import 'dart:convert';

import 'dtc.dart';
import 'elm/elm_response.dart';
import 'handshake/connection_stages.dart';
import 'elm/elm_session.dart';
import 'elm/protocols.dart';
import 'log/rev_log.dart';
import 'monitors/service_05.dart';
import 'monitors/service_06.dart';
import 'pids/pid_table.dart';
import 'transport.dart';

final _log = RevLog.of('elm');

/// One decoded reading.
class PidReading {
  PidReading(this.pid, this.value, this.at, {this.ecu});
  final PidDef pid;
  final double value;
  final DateTime at;

  /// The module that answered ("7E8", "18DAF110", "10"…), when known.
  /// Set by [ObdClient.readPidAll]; null for readings from [ObdClient.readPids],
  /// which keep one value per PID.
  final String? ecu;
}

/// Orders ECU ids the way J1979 tools usually list them: shorter ids first
/// (11-bit CAN before 29-bit), then by value, so the engine ECU (7E8 /
/// 18DAF110) comes first.
int compareEcuIds(String a, String b) {
  final c = a.length.compareTo(b.length);
  return c != 0 ? c : a.compareTo(b);
}

/// A batch of readings from one polling cycle.
class LiveFrame {
  LiveFrame(this.readings, this.at, this.cycleMs);
  final Map<int, PidReading> readings;
  final DateTime at;

  /// Time the whole poll cycle took; shown as the "Hz" indicator.
  final int cycleMs;
}

class FreezeFrame {
  FreezeFrame(this.triggerDtc, this.values);
  final String? triggerDtc;
  final Map<PidDef, double> values;
}

/// High level OBD-II API on top of [ElmSession].
class ObdClient {
  ObdClient(this.transport) : session = ElmSession(transport);

  final ObdTransport transport;
  final ElmSession session;

  Set<int> supportedPids = {};
  bool _multiPidOk = true;

  bool get isCan => session.protocol.isCan;
  ObdProtocol get protocol => session.protocol;

  /// The adapter answered during bring-up; false until [connect] got that far.
  bool get adapterReady => session.info != null;

  /// The car answered Mode 01 (ignition on, bus found).
  bool get carConnected => session.info?.carConnected ?? false;

  Future<AdapterInfo> connect({
    ObdProtocol? forceProtocol,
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
          recovery: 'Check the adapter is powered, in range, and not used by another app, then retry.');
      rethrow;
    }
    final info = await session.initialize(
      forceProtocol: forceProtocol,
      onStage: onStage,
      attemptId: attemptId,
    );
    if (info.carConnected) {
      emit(HandshakeStageId.identifyVehicleCapabilities, HandshakeStageStatus.running,
          summary: 'Reading supported PIDs and vehicle identity (read-only)…');
      supportedPids = await discoverSupportedPids();
      emit(HandshakeStageId.identifyVehicleCapabilities, HandshakeStageStatus.passed,
          summary: '${supportedPids.length} supported PIDs discovered (read-only).');
      emit(HandshakeStageId.vehicleReady, HandshakeStageStatus.passed,
          summary: 'Validated ECU response and capability discovery complete.');
    }
    return info;
  }

  /// Retry the car while only the adapter is up (ignition was off). Returns
  /// true once the car answers and its supported PIDs are known.
  Future<bool> waitForCar({
    Duration timeout = const Duration(seconds: 10),
    HandshakeStageObserver? onStage,
    int attemptId = 0,
  }) async {
    final sw = Stopwatch()..start();
    void emit(
      HandshakeStageId stage,
      HandshakeStageStatus? status, {
      String? summary,
    }) {
      onStage?.call(HandshakeStageEvent(
        attemptId: attemptId,
        stage: stage,
        status: status,
        at: sw.elapsed,
        summary: summary,
      ));
    }

    if (!await session.probeCar(timeout: timeout, onStage: onStage, attemptId: attemptId)) {
      return false;
    }
    emit(HandshakeStageId.identifyVehicleCapabilities, HandshakeStageStatus.running,
        summary: 'Reading supported PIDs and vehicle identity (read-only)…');
    supportedPids = await discoverSupportedPids();
    emit(HandshakeStageId.identifyVehicleCapabilities, HandshakeStageStatus.passed,
        summary: '${supportedPids.length} supported PIDs discovered (read-only).');
    emit(HandshakeStageId.vehicleReady, HandshakeStageStatus.passed,
        summary: 'Validated ECU response and capability discovery complete.');
    return true;
  }

  Future<void> disconnect() async {
    try {
      await transport.disconnect();
    } finally {
      await session.dispose();
    }
  }

  /// Walk the 0x00/0x20/0x40... bitmask chain, union across ECUs.
  Future<Set<int>> discoverSupportedPids() async {
    final out = <int>{};
    for (var base = 0; base <= 0xC0; base += 0x20) {
      if (base != 0 && !out.contains(base)) break;
      try {
        final msgs = await session.request('01${base.toRadixString(16).padLeft(2, '0').toUpperCase()}');
        for (final m in msgs) {
          final parts = splitMode01(m.data);
          final d = parts[base];
          if (d != null) {
            final found = decodeSupportedPids(base, d);
            out.addAll(found);
            _log.fine('ECU ${m.ecu} PIDs ${_hex2(base + 1)}-${_hex2(base + 0x20)}: ${found.length} supported');
          }
        }
      } on ElmException catch (e) {
        if (!e.isBenign) rethrow;
        break;
      }
    }
    _log.fine('supported PIDs: ${out.length}');
    return out;
  }

  static String _hex2(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();

  List<PidDef> get supportedDefs => [
        for (final p in pidTable)
          if (supportedPids.isEmpty || supportedPids.contains(p.pid)) p,
      ];

  /// Read the given PIDs once. On CAN, batches up to 6 PIDs per request
  /// and falls back to single requests if the ECU/adapter rejects batching.
  Future<Map<int, PidReading>> readPids(List<PidDef> requested) async {
    // Computed values are derived locally and must never be sent to the car.
    final pids = [for (final p in requested) if (p.pid <= 0xFF) p];
    final now = DateTime.now();
    final out = <int, PidReading>{};
    void absorb(List<ObdMessage> msgs) {
      for (final m in msgs) {
        splitMode01(m.data).forEach((pid, data) {
          final def = pidById[pid];
          if (def == null || out.containsKey(pid)) return;
          try {
            out[pid] = PidReading(def, def.decode(data), now);
          } catch (_) {/* malformed frame; skip */}
        });
      }
    }

    if (isCan && _multiPidOk && pids.length > 1) {
      for (var i = 0; i < pids.length; i += 6) {
        final chunk = pids.sublist(i, i + 6 > pids.length ? pids.length : i + 6);
        final req = '01${chunk.map((p) => p.hex).join()}';
        try {
          absorb(await session.request(req));
        } on ElmException catch (e) {
          // Some adapters silently ignore a multi-PID request even though
          // individual PIDs work. Retry those PIDs below in this same cycle;
          // repeating the batch would make polling close a healthy link after
          // three timeouts. A truly dead link still fails the single request.
          if (!transport.isConnected ||
              (!e.isBenign && e.kind != ElmErrorKind.timeout && e.kind != ElmErrorKind.unknownCommand)) {
            rethrow;
          }
          _multiPidOk = false;
          _log.info('multi-PID request $req failed (${e.kind.name}); switching to single PIDs');
          break;
        }
      }
      // If batching silently returned only the first PID, switch it off.
      if (out.length <= 1 && pids.length > 1) _multiPidOk = false;
      if (out.length == pids.length) return out;
    }
    for (final p in pids) {
      if (out.containsKey(p.pid)) continue;
      try {
        absorb(await session.request(p.request));
      } on ElmException catch (e) {
        if (!e.isBenign) rethrow;
      }
    }
    return out;
  }

  /// Reads Mode 01 [pid] once and returns one reading per ECU that answered,
  /// in [compareEcuIds] order (engine ECU first).
  ///
  /// [readPids] keeps only the first answer for each PID, which hides the
  /// others when several modules report the same PID (for example vehicle
  /// speed from both the engine and the transmission). Use this when you
  /// need to see every module's value.
  ///
  /// Returns an empty map when no ECU supports the PID (`NO DATA`). An ECU
  /// whose reply is malformed is left out. Other adapter errors are thrown
  /// as [ElmException].
  Future<Map<String, PidReading>> readPidAll(PidDef pid) async {
    if (pid.pid > 0xFF) {
      throw ArgumentError.value(pid.pid, 'pid', 'computed PIDs are derived locally and cannot be requested');
    }
    List<ObdMessage> msgs;
    try {
      msgs = await session.request(pid.request);
    } on ElmException catch (e) {
      if (e.isBenign) return {};
      rethrow;
    }
    final now = DateTime.now();
    final byEcu = <String, PidReading>{};
    for (final m in msgs) {
      if (byEcu.containsKey(m.ecu)) continue;
      final data = splitMode01(m.data)[pid.pid];
      if (data == null) continue;
      try {
        byEcu[m.ecu] = PidReading(pid, pid.decode(data), now, ecu: m.ecu);
      } catch (_) {/* malformed frame from this ECU; skip it */}
    }
    final ids = byEcu.keys.toList()..sort(compareEcuIds);
    return {for (final id in ids) id: byEcu[id]!};
  }

  /// Continuous polling. Fast PIDs every cycle, others every [slowEvery] cycles.
  Stream<LiveFrame> poll(List<PidDef> pids, {int slowEvery = 5, Duration minCycle = Duration.zero}) async* {
    var cycle = 0;
    const fast = {0x0C, 0x0D, 0x11, 0x04, 0x0B, 0x10, 0x0E, 0x45, 0x49, 0x4C, 0x06, 0x14, 0x44, 0x62};
    final last = <int, PidReading>{};
    while (transport.isConnected) {
      final sw = Stopwatch()..start();
      final due = [
        for (final p in pids)
          if (fast.contains(p.pid) || cycle % slowEvery == 0 || !last.containsKey(p.pid)) p,
      ];
      try {
        last.addAll(await readPids(due));
      } on ElmException catch (e) {
        if (session.consecutiveTimeouts >= 3) rethrow;
        if (e.kind == ElmErrorKind.stopped || e.kind == ElmErrorKind.bufferFull) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      sw.stop();
      yield LiveFrame(Map.of(last), DateTime.now(), sw.elapsedMilliseconds);
      cycle++;
      final rest = minCycle - sw.elapsed;
      if (rest > Duration.zero) await Future<void>.delayed(rest);
    }
  }

  Future<List<Dtc>> readDtcs() async {
    final out = <Dtc>[];
    for (final kind in DtcKind.values) {
      try {
        final msgs = await session.request(kind.mode);
        for (final m in msgs) {
          for (final d in parseDtcPayload(m.data, kind, isCan: isCan, ecu: m.ecu)) {
            if (!out.contains(d)) out.add(d);
          }
        }
      } on ElmException catch (e) {
        if (!e.isBenign && e.kind != ElmErrorKind.unknownCommand) rethrow;
      }
    }
    return out;
  }

  /// Mode 04. Also turns off the MIL and resets readiness monitors.
  Future<bool> clearDtcs() async {
    final msgs = await session.request('04', timeout: const Duration(seconds: 8));
    return msgs.any((m) => m.data.isNotEmpty && m.data[0] == 0x44);
  }

  Future<MonitorStatus?> readMonitorStatus() async {
    try {
      final msgs = await session.request('0101');
      for (final m in msgs) {
        final d = splitMode01(m.data)[0x01];
        if (d != null) return MonitorStatus.decode(d);
      }
    } on ElmException catch (e) {
      if (!e.isBenign) rethrow;
    }
    return null;
  }

  Future<String?> readVin() => _readMode09String('02', 17);
  Future<String?> readCalibrationId() => _readMode09String('04', null);
  Future<String?> readEcuName() => _readMode09String('0A', null);

  /// Read the supported Mode 09 information types, preserving ECU identity.
  /// Only request the next bitmap when at least one ECU advertises it.
  Future<Map<String, Set<int>>> discoverVehicleInfoTypes() async {
    final result = <String, Set<int>>{};
    var more = true;
    for (var base = 0; base <= 0xE0 && more; base += 0x20) {
      final List<ObdMessage> messages;
      try {
        messages = await session.request('09${_hex2(base)}');
      } on ElmException catch (e) {
        if (e.isBenign) break;
        rethrow;
      }
      more = false;
      for (final m in messages) {
        if (m.data.length < 6 || m.data[0] != 0x49 || m.data[1] != base) continue;
        final types = decodeSupportedPids(base, m.data.sublist(2, 6));
        result.putIfAbsent(m.ecu, () => <int>{}).addAll(types);
        if (types.contains(base + 0x20)) more = true;
      }
    }
    return result;
  }

  /// Mode 09 info type 06: Calibration Verification Number (CVN). Used with
  /// the VIN for emissions and recall lookups.
  Future<String?> readCvn() => _readMode09String('06', null);

  /// Mode 09 info type 08: In-Use Performance Tracker (IPT) for this ECU.
  Future<String?> readInUsePerformanceTracker() => _readMode09String('08', null);

  /// Mode 09 text (VIN, calibration ID, ECU name, CVN, IPT).
  ///
  /// CAN: each module sends one reassembled message `49 <type> <count> <data…>`.
  /// J1850 / ISO 9141 / KWP: each module sends one message per 4 bytes,
  /// `49 <type> <seq> b b b b`, and when two modules answer (common on GM VPW
  /// and K-line cars) their messages arrive interleaved. So the answers are
  /// grouped by module, put in sequence order, and the first module that
  /// gives a complete string wins; a module that sends only 00 bytes is skipped.
  Future<String?> _readMode09String(String infoType, int? expectedLen) async {
    final type = int.parse(infoType, radix: 16);
    try {
      final msgs = await session.request('09$infoType', timeout: const Duration(seconds: 6));
      final byModule = <String, List<ObdMessage>>{};
      for (final m in msgs) {
        if (m.data.length < 3 || m.data[0] != 0x49 || m.data[1] != type) continue;
        (byModule[m.ecu] ??= []).add(m);
      }
      String? partial;
      for (final parts in byModule.values) {
        final bytes = <int>[];
        if (isCan) {
          bytes.addAll(parts.first.data.sublist(3));
        } else {
          final seen = <int>{};
          parts.sort((a, b) => a.data[2].compareTo(b.data[2]));
          for (final m in parts) {
            if (seen.add(m.data[2])) bytes.addAll(m.data.sublist(3));
          }
        }
        var s = latin1.decode(bytes.where((b) => b >= 0x20 && b < 0x7F).toList()).trim();
        if (expectedLen != null && s.length > expectedLen) {
          s = s.substring(s.length - expectedLen);
        }
        if (s.isEmpty) continue;
        if (expectedLen == null || s.length == expectedLen) return s;
        partial ??= s;
      }
      return partial;
    } on ElmException catch (e) {
      if (e.isBenign) return null;
      rethrow;
    }
  }

  /// Mode 02 frame 0 for the given PIDs.
  Future<FreezeFrame?> readFreezeFrame(List<PidDef> pids) async {
    String? trigger;
    try {
      final t = await session.request('020200');
      for (final m in t) {
        if (m.data.length >= 5 && m.data[0] == 0x42) {
          final code = decodeDtcBytes(m.data[3], m.data[4]);
          if (code != 'P0000') trigger = code;
        }
      }
    } on ElmException catch (e) {
      if (!e.isBenign) rethrow;
    }
    if (trigger == null) return null;
    final values = <PidDef, double>{};
    for (final p in pids) {
      try {
        final msgs = await session.request('02${p.hex}00');
        for (final m in msgs) {
          if (m.data.length >= 3 + p.bytes && m.data[0] == 0x42 && m.data[1] == p.pid) {
            values[p] = p.decode(m.data.sublist(3, 3 + p.bytes));
          }
        }
      } on ElmException catch (e) {
        if (!e.isBenign) rethrow;
      }
    }
    return FreezeFrame(trigger, values);
  }

  /// Mode 06: which monitors (CAN) or test ids (K-line/J1850) the car reports.
  Future<Set<int>> discoverMode06Monitors({Duration timeout = const Duration(milliseconds: 700)}) =>
      readSupportedMonitors(session, timeout: timeout);

  /// Mode 06: every test record for one monitor id, both wire layouts.
  Future<List<Mode06TestResult>> readMode06Records(
    int monitorId, {
    Duration timeout = const Duration(seconds: 2),
  }) =>
      readMode06Raw(session, monitorId, timeout: timeout);

  /// Mode 05: the supported test ids for one oxygen sensor (non-CAN only).
  Future<Set<int>> readMode05Tids(int sensor, {Duration timeout = const Duration(seconds: 2)}) =>
      readMode05SupportedTids(session, sensor, timeout: timeout);

  /// Mode 05: one oxygen-sensor test result (non-CAN only).
  Future<List<Mode05Record>> readMode05Results(
    int testId,
    int sensor, {
    Duration timeout = const Duration(seconds: 2),
  }) =>
      readMode05(session, testId, sensor, timeout: timeout);
}

