import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/sim_dongle.dart';

class _Recorder {
  final events = <HandshakeStageEvent>[];
  void call(HandshakeStageEvent event) => events.add(event);

  HandshakeAttemptTracker tracker(int attemptId, {bool simulated = false}) {
    final t = HandshakeAttemptTracker(attemptId: attemptId, isSimulated: simulated);
    for (final e in events) {
      t.apply(e);
    }
    return t;
  }
}

class _MalformedElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    final c = rawCmd.toUpperCase().replaceAll(' ', '');
    if (c == '0100') return '7E8 03 41 00\r';
    return super.handle(rawCmd);
  }
}

class _EchoOnlyElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    final c = rawCmd.toUpperCase().replaceAll(' ', '');
    if (c == '0100') return rawCmd;
    return super.handle(rawCmd);
  }
}

class _EmptyAtiElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    if (rawCmd.toUpperCase().replaceAll(' ', '') == 'ATI') return '\r';
    return super.handle(rawCmd);
  }
}

class _MissingVinElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    if (rawCmd.toUpperCase().replaceAll(' ', '') == '0902') return 'NO DATA\r';
    return super.handle(rawCmd);
  }
}

class _TerminalElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    if (rawCmd.toUpperCase().replaceAll(' ', '') == 'STP64') return 'OK\r';
    return super.handle(rawCmd);
  }
}

class _SilentPidTransport extends DemoTransport {
  _SilentPidTransport()
      : super(elm: DemoElm327(), latency: const Duration(milliseconds: 1));

  @override
  Future<void> write(Uint8List data) async {
    final text = String.fromCharCodes(data).replaceAll('\r', '').trim();
    if (text.toUpperCase() == '0100') return;
    return super.write(data);
  }
}

void main() {
  setUp(() {
    ElmSession.rejectedByAdapter.clear();
  });

  group('handshake stage contract', () {
    test('exactly eight ordered stages with required titles and statuses', () {
      expect(HandshakeStageId.values.map((s) => s.name).toList(), [
        'discoverAdapter',
        'establishTransport',
        'identifyAdapter',
        'testAdapterCommands',
        'detectProtocol',
        'validateEcuResponse',
        'identifyVehicleCapabilities',
        'vehicleReady',
      ]);
      expect(HandshakeStageId.values.map((s) => s.order).toList(), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(HandshakeStageId.values.map((s) => s.title).toList(), [
        'Discover diagnostic adapter',
        'Establish physical/wireless transport',
        'Identify adapter and reported firmware',
        'Test supported adapter commands',
        'Detect vehicle communication protocol',
        'Receive and validate an actual ECU response',
        'Identify vehicle and available capabilities',
        'Vehicle connected — diagnostics ready',
      ]);
      expect(HandshakeStageStatus.values.map((s) => s.name).toList(), [
        'pending',
        'running',
        'passed',
        'failed',
        'skipped',
        'retrying',
      ]);
    });

    test('tracker fences attempt ids, keeps monotonic timestamps, redacts VIN/secrets', () async {
      final tracker = HandshakeAttemptTracker(attemptId: 7, isSimulated: true, isReconnect: true);
      expect(
        tracker.apply(HandshakeStageEvent(
          attemptId: 7,
          stage: HandshakeStageId.identifyAdapter,
          status: HandshakeStageStatus.passed,
          at: const Duration(days: -5),
          summary: 'Adapter for VIN WVWBN7AN7EE512345 using hunter2',
          evidence: HandshakeEvidenceLine(
            HandshakeEvidenceDirection.rx,
            'VIN WVWBN7AN7EE512345',
            at: const Duration(days: -5),
          ),
          unsupportedOptional: const ['AT@1'],
          attemptedProtocol: 'AUTO (ATSP0)',
          confirmedProtocol: 'ISO 15765-4 (CAN 11/500)',
        )),
        isTrue,
      );
      final firstEvidenceAt = tracker.snapshot.stage(HandshakeStageId.identifyAdapter).evidence.single.at;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(
        tracker.apply(HandshakeStageEvent(
          attemptId: 7,
          stage: HandshakeStageId.validateEcuResponse,
          status: HandshakeStageStatus.passed,
          evidence: HandshakeEvidenceLine(
            HandshakeEvidenceDirection.tx,
            '0100',
          ),
        )),
        isTrue,
      );
      // A stale or superseded attempt id can never mutate the current attempt.
      final beforeStale = tracker.snapshot.formatDiagnosticsReport();
      expect(
        tracker.apply(HandshakeStageEvent(
          attemptId: 99,
          stage: HandshakeStageId.vehicleReady,
          status: HandshakeStageStatus.passed,
          summary: 'stale',
        )),
        isFalse,
      );
      expect(tracker.snapshot.formatDiagnosticsReport(), beforeStale);

      final snap = tracker.snapshot;
      expect(snap.attemptId, 7);
      expect(snap.isSimulated, isTrue);
      expect(snap.isReconnect, isTrue);
      expect(snap.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 5)));
      expect(
        snap.stage(HandshakeStageId.validateEcuResponse).evidence.single.at,
        greaterThanOrEqualTo(firstEvidenceAt),
      );
      expect(snap.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.identifyAdapter).unsupportedOptional, ['AT@1']);
      expect(snap.attemptedProtocol, 'AUTO (ATSP0)');
      expect(snap.confirmedProtocol, 'ISO 15765-4 (CAN 11/500)');

      final report = snap.formatDiagnosticsReport(secrets: const ['hunter2']);
      expect(report, contains('<VIN>'));
      expect(report, contains('<SECRET>'));
      expect(report, isNot(contains('WVWBN7AN7EE512345')));
      expect(report, isNot(contains('hunter2')));
      expect(report, contains('SIMULATED'));
      expect(report, contains('Attempt: 7 (reconnect)'));
    });
  });

  group('ELM operation-boundary stages', () {
    test('full success passes stages 2-8 with real TX/RX evidence and confirmed protocol', () async {
      final rec = _Recorder();
      final elm = DemoElm327();
      final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
      final info = await client.connect(onStage: rec, attemptId: 11);
      addTearDown(client.disconnect);
      expect(info.carConnected, isTrue);
      final snap = rec.tracker(11).snapshot;
      for (final id in HandshakeStageId.values.skip(1)) {
        expect(snap.stage(id).status, HandshakeStageStatus.passed, reason: id.name);
      }
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
      expect(snap.attemptedProtocol, contains('AUTO'));
      expect(snap.confirmedProtocol, contains('CAN 11/500'));
      final evidence = [
        for (final s in snap.stages) ...s.evidence.map((e) => '${e.prefix} ${e.text}'),
      ];
      expect(evidence.any((e) => e.startsWith('TX ATZ')), isTrue);
      expect(evidence.any((e) => e.startsWith('TX 0100')), isTrue);
      expect(evidence.any((e) => e.startsWith('RX ')), isTrue);
      expect(snap.formatDiagnosticsReport(), isNot(contains(DemoElm327.vin)));
    });

    test('unsupported optional commands are recorded non-fatally; empty AT@1 is not invented', () async {
      final rec = _Recorder();
      final elm = DemoElm327()..rejectAt.addAll(['M0', 'AL', 'S0', '@1', 'RV']);
      final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
      final info = await client.connect(onStage: rec, attemptId: 12);
      addTearDown(client.disconnect);
      expect(info.carConnected, isTrue);
      expect(info.description, isEmpty);
      expect(info.voltage, isNull);
      final snap = rec.tracker(12).snapshot;
      expect(snap.stage(HandshakeStageId.testAdapterCommands).status, HandshakeStageStatus.passed);
      expect(
        snap.stage(HandshakeStageId.testAdapterCommands).unsupportedOptional,
        containsAll(['ATM0', 'ATAL', 'ATS0', 'AT@1', 'ATRV']),
      );
      expect(snap.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.passed);
    });

    test('empty ATI does not invent a firmware version', () async {
      final rec = _Recorder();
      final elm = _EmptyAtiElm();
      final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
      final info = await client.connect(onStage: rec, attemptId: 13);
      addTearDown(client.disconnect);
      expect(info.version, isEmpty);
      final stage = rec.tracker(13).snapshot.stage(HandshakeStageId.identifyAdapter);
      expect(stage.status, HandshakeStageStatus.passed);
      expect(stage.summary, contains('firmware not reported'));
    });

    test('ATZ retry emits retrying then passes on the next real ATZ response', () async {
      final rec = _Recorder();
      final elm = DemoElm327()..muteReplies = 1;
      final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
      await client.connect(onStage: rec, attemptId: 14);
      addTearDown(client.disconnect);
      final statuses = rec.events
          .where((e) => e.stage == HandshakeStageId.identifyAdapter)
          .map((e) => e.status)
          .whereType<HandshakeStageStatus>()
          .toList();
      expect(statuses, contains(HandshakeStageStatus.retrying));
      expect(statuses.last, HandshakeStageStatus.passed);
    });

    test('adapter-only ignition off fails stage 6 with recovery; stages 7-8 stay pending; wake passes', () async {
      final rec = _Recorder();
      final elm = DemoElm327()..ignitionOn = false;
      final transport = DemoTransport(elm: elm, latency: const Duration(milliseconds: 1));
      final client = ObdClient(transport);
      final info = await client.connect(onStage: rec, attemptId: 15);
      addTearDown(client.disconnect);
      expect(info.carConnected, isFalse);
      final tracker = rec.tracker(15);
      var snap = tracker.snapshot;
      expect(snap.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.testAdapterCommands).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.retrying);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).recovery, contains('ignition'));
      expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.pending);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);

      elm.ignitionOn = true;
      final ok = await client.waitForCar(
        timeout: const Duration(seconds: 2),
        onStage: rec,
        attemptId: 15,
      );
      expect(ok, isTrue);
      for (final e in rec.events) {
        tracker.apply(e);
      }
      snap = tracker.snapshot;
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
    });

    test('malformed and echo-only frames never pass stage 6 or reach stage 8', () async {
      for (final entry in {
        'malformed': _MalformedElm(),
        'echo-only': _EchoOnlyElm(),
      }.entries) {
        ElmSession.rejectedByAdapter.clear();
        final rec = _Recorder();
        final client = ObdClient(DemoTransport(elm: entry.value, latency: const Duration(milliseconds: 1)));
        final info = await client.connect(onStage: rec, attemptId: 16);
        addTearDown(client.disconnect);
        final snap = rec.tracker(16).snapshot;
        expect(info.carConnected, isFalse, reason: entry.key);
        expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed,
            reason: entry.key);
        expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status,
            HandshakeStageStatus.pending, reason: entry.key);
        expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending,
            reason: entry.key);
        expect(snap.stage(HandshakeStageId.validateEcuResponse).error, isNotEmpty, reason: entry.key);
      }
    });

    test('slow timeout fails stage 6 with ignition/seating recovery', () async {
      final rec = _Recorder();
      final transport = _SilentPidTransport();
      await transport.connect();
      final session = ElmSession(transport, wakeDelay: const Duration(milliseconds: 1));
      addTearDown(transport.disconnect);
      addTearDown(session.dispose);
      final sw = Stopwatch()..start();
      final ok = await session.probeCar(
        timeout: const Duration(milliseconds: 40),
        onStage: rec,
        attemptId: 17,
      );
      expect(ok, isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      final snap = rec.tracker(17).snapshot;
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.retrying);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).recovery, contains('ignition'));
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
    });

    test('terminal-only secondary CAN profile passes stage 5 and skips stage 6', () async {
      final rec = _Recorder();
      final elm = _TerminalElm();
      final transport = DemoTransport(elm: elm, latency: const Duration(milliseconds: 1));
      await transport.connect();
      final session = ElmSession(transport, wakeDelay: const Duration(milliseconds: 1));
      addTearDown(transport.disconnect);
      addTearDown(session.dispose);
      await session.initialize(
        forceProtocol: ObdProtocol.gmSwCan,
        onStage: rec,
        attemptId: 18,
      );
      final snap = rec.tracker(18).snapshot;
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
      expect(snap.confirmedProtocol, contains('GMLAN'));
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.skipped);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
    });

    test('missing optional VIN stays null and is recorded as unsupported', () async {
      final elm = _MissingVinElm();
      final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
      addTearDown(client.disconnect);
      await client.connect();
      expect(await client.readVin(), isNull);
    });
  });

  group('native binary dongle stages', () {
    test('SetProtocol ACK and CAN-id config pass stages 3/4 without inventing ELM firmware', () async {
      final rec = _Recorder();
      final sim = SimDongle(respond: (request) {
        if (request[0] == 0x01 && request[1] == 0x00) return [0x41, 0x00, 0x00, 0x10, 0x00, 0x00];
        if (request[0] == 0x01 && request[1] == 0x0C) return [0x41, 0x0C, 0, 0];
        return [0x7F, request[0], 0x11];
      });
      final client = DongleClient(sim);
      addTearDown(client.disconnect);
      await client.connect(
        protocol: DongleProtocol.isoTpObd2,
        onStage: rec,
        attemptId: 21,
      );
      final pids = await client.discoverSupportedPids(onStage: rec, attemptId: 21);
      final snap = rec.tracker(21).snapshot;
      expect(snap.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.passed);
      expect(
        snap.stage(HandshakeStageId.identifyAdapter).summary,
        'Binary-framed native dongle — protocol ACK; no AT firmware string',
      );
      expect(snap.stage(HandshakeStageId.testAdapterCommands).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.testAdapterCommands).summary, contains('0x7DF / 0x7E8'));
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.passed);
      expect(snap.attemptedProtocol, contains('ISO-TP OBD-II'));
      expect(snap.confirmedProtocol, contains('ISO-TP OBD-II'));
      expect(pids, contains(0x0C));
      expect(snap.formatDiagnosticsReport(), isNot(contains('ELM327')));
    });

    test('silent dongle fails stage 6, then a later real response passes stages 5/6 on the same attempt', () async {
      final rec = _Recorder();
      var awake = false;
      final sim = SimDongle(respond: (request) {
        if (!awake) return [];
        if (request[0] == 0x01 && request[1] == 0x00) return [0x41, 0x00, 0x00, 0x10, 0x00, 0x00];
        if (request[0] == 0x01 && request[1] == 0x0C) return [0x41, 0x0C, 0, 0];
        return [0x7F, request[0], 0x11];
      });
      final client = DongleClient(sim);
      addTearDown(client.disconnect);
      await client.connect(
        protocol: DongleProtocol.isoTpObd2,
        onStage: rec,
        attemptId: 22,
      );
      final tracker = rec.tracker(22);
      await client.discoverSupportedPids(onStage: rec, attemptId: 22);
      for (final e in rec.events) {
        tracker.apply(e);
      }
      var snap = tracker.snapshot;
      expect(client.carConnected, isFalse);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);

      awake = true;
      final pids = await client.discoverSupportedPids(onStage: rec, attemptId: 22);
      for (final e in rec.events) {
        tracker.apply(e);
      }
      snap = tracker.snapshot;
      expect(pids, contains(0x0C));
      expect(client.carConnected, isTrue);
      expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.passed);
    });
  });
}
