import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/features/connect/connection_details.dart';

import 'sim_dongle.dart';

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _KindDemoTransport extends DemoTransport {
  _KindDemoTransport(this._kind, this._name, {this.failConnect = false})
      : super(latency: const Duration(milliseconds: 1));

  final TransportKind _kind;
  final String _name;
  final bool failConnect;

  @override
  TransportKind get kind => _kind;
  @override
  String get name => _name;

  @override
  Future<void> connect() async {
    if (failConnect) throw StateError('Radio refused connection');
    return super.connect();
  }
}

class _MalformedElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    if (rawCmd.toUpperCase().replaceAll(' ', '') == '0100') return '7E8 03 41 00\r';
    return super.handle(rawCmd);
  }
}

class _EchoOnlyElm extends DemoElm327 {
  @override
  String handle(String rawCmd) {
    if (rawCmd.toUpperCase().replaceAll(' ', '') == '0100') return rawCmd;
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

class _DelayedConnectTransport implements ObdTransport {
  _DelayedConnectTransport(this.inner);
  final ObdTransport inner;
  final started = Completer<void>();
  final release = Completer<void>();
  int disconnects = 0;

  @override
  TransportKind get kind => inner.kind;
  @override
  String get name => inner.name;
  @override
  Stream<Uint8List> get incoming => inner.incoming;
  @override
  bool get isConnected => inner.isConnected;
  @override
  Future<void> get done => inner.done;

  @override
  Future<void> connect() async {
    if (!started.isCompleted) started.complete();
    await release.future;
    await inner.connect();
  }

  @override
  Future<void> write(Uint8List data) => inner.write(data);

  @override
  Future<void> disconnect() async {
    disconnects++;
    await inner.disconnect();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Duration oldRetry;

  setUp(() {
    oldRetry = VehicleRepository.carRetryInterval;
    VehicleRepository.carRetryInterval = const Duration(milliseconds: 20);
    ElmSession.rejectedByAdapter.clear();
  });

  tearDown(() => VehicleRepository.carRetryInterval = oldRetry);

  test('full success drives all 8 stages from real boundaries and keeps VIN out of diagnostics', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final elm = DemoElm327();
    await repo.connect(TransportSpec('Demo car', () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))));
    expect(repo.state, ConnState.connected, reason: repo.error ?? '');
    var snap = repo.handshake!;
    expect(snap.attemptId, 1);
    expect(snap.isReconnect, isFalse);
    expect(snap.isSimulated, isTrue);
    for (final id in HandshakeStageId.values) {
      expect(snap.stage(id).status, HandshakeStageStatus.passed, reason: id.name);
    }
    expect(snap.attemptedProtocol, contains('AUTO'));
    expect(snap.confirmedProtocol, contains('CAN 11/500'));
    expect(snap.stage(HandshakeStageId.identifyAdapter).summary, contains('ELM327'));
    expect(
      snap.stage(HandshakeStageId.identifyAdapter).evidence.any((e) => e.prefix == 'TX' && e.text == 'ATZ'),
      isTrue,
    );
    expect(
      snap.stage(HandshakeStageId.validateEcuResponse).evidence.any((e) => e.prefix == 'RX'),
      isTrue,
    );
    await waitFor(() => repo.identityRead);
    expect(repo.vin, DemoElm327.vin);
    snap = repo.handshake!;
    final report = snap.formatDiagnosticsReport();
    expect(report, isNot(contains(DemoElm327.vin)));
    expect(report, contains('SIMULATED'));
    expect(report, contains('Read-only probes: 0902 VIN <redacted>'));
    expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).unsupportedOptional, isEmpty);
    final group = connectionDetails(repo).firstWhere((g) => g.title == 'Adapter');
    final handshake = group.rows.firstWhere((r) => r.$1 == 'Handshake').$2;
    expect(handshake, contains('SIMULATED / DEMO'));
    expect(handshake, contains('8/8 passed'));
  });

  test('each transport kind reaches stage 8 through its own transport boundary', () async {
    final cases = <TransportKind, String>{
      TransportKind.ble: 'BLE adapter',
      TransportKind.bluetoothClassic: 'Classic adapter',
      TransportKind.wifi: 'Wi-Fi adapter',
      TransportKind.usb: 'USB adapter',
      TransportKind.demo: 'Demo car',
    };
    for (final entry in cases.entries) {
      final repo = VehicleRepository();
      addTearDown(repo.disconnect);
      await repo.connect(TransportSpec(
        entry.value,
        () => _KindDemoTransport(entry.key, entry.value),
      ));
      expect(repo.state, ConnState.connected, reason: '${entry.key.name}: ${repo.error}');
      expect(repo.transportKind, entry.key);
      final snap = repo.handshake!;
      expect(snap.stage(HandshakeStageId.establishTransport).status, HandshakeStageStatus.passed,
          reason: entry.key.name);
      expect(snap.stage(HandshakeStageId.establishTransport).summary, contains(entry.key.label),
          reason: entry.key.name);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed,
          reason: entry.key.name);
      expect(snap.isSimulated, entry.key == TransportKind.demo, reason: entry.key.name);
      await repo.disconnect();
    }
  });

  test('adapter-only NO DATA keeps stages 7-8 pending and wake-up passes 5-8 in the same attempt', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final elm = DemoElm327()..ignitionOn = false;
    await repo.connect(TransportSpec('Adapter only', () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))));
    expect(repo.state, ConnState.waitingForCar);
    expect(repo.isConnected, isFalse);
    final attempt = repo.handshakeAttemptId;
    var snap = repo.handshake!;
    expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.retrying);
    expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
    expect(snap.stage(HandshakeStageId.validateEcuResponse).recovery, contains('ignition'));
    expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.pending);
    expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);

    elm.ignitionOn = true;
    await waitFor(() => repo.state == ConnState.connected);
    expect(repo.handshakeAttemptId, attempt);
    snap = repo.handshake!;
    for (final id in HandshakeStageId.values.skip(4)) {
      expect(snap.stage(id).status, HandshakeStageStatus.passed, reason: id.name);
    }
    await waitFor(() => repo.values.isNotEmpty);
  });

  test('malformed and echo-only ECU replies fail stage 6 and never reach stage 8', () async {
    for (final entry in {
      'malformed': _MalformedElm(),
      'echo-only': _EchoOnlyElm(),
    }.entries) {
      ElmSession.rejectedByAdapter.clear();
      final repo = VehicleRepository();
      addTearDown(repo.disconnect);
      await repo.connect(TransportSpec('Broken car', () => DemoTransport(elm: entry.value, latency: const Duration(milliseconds: 1))));
      expect(repo.state, ConnState.waitingForCar, reason: entry.key);
      expect(repo.isConnected, isFalse, reason: entry.key);
      final snap = repo.handshake!;
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed,
          reason: entry.key);
      expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.pending,
          reason: entry.key);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending,
          reason: entry.key);
      await repo.disconnect();
    }
  });

  test('unsupported optional commands are marked without failing the connection', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final elm = DemoElm327()..rejectAt.addAll(['M0', 'AL', '@1', 'RV']);
    await repo.connect(TransportSpec('Optional reject', () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))));
    expect(repo.state, ConnState.connected, reason: repo.error ?? '');
    final stage = repo.handshake!.stage(HandshakeStageId.testAdapterCommands);
    expect(stage.status, HandshakeStageStatus.passed);
    expect(stage.unsupportedOptional, containsAll(['ATM0', 'ATAL', 'AT@1', 'ATRV']));
    expect(repo.info!.description, isEmpty);
  });

  test('missing optional VIN is marked unsupported, never invented', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    await repo.connect(TransportSpec('No VIN', () => DemoTransport(elm: _MissingVinElm(), latency: const Duration(milliseconds: 1))));
    expect(repo.state, ConnState.connected, reason: repo.error ?? '');
    await waitFor(() => repo.identityRead);
    expect(repo.vin, isNull);
    final stage = repo.handshake!.stage(HandshakeStageId.identifyVehicleCapabilities);
    expect(stage.status, HandshakeStageStatus.passed);
    expect(stage.unsupportedOptional, contains('VIN (0902 optional)'));
    expect(repo.handshake!.formatDiagnosticsReport(), isNot(contains('WVWBN7AN7EE512345')));
  });

  test('terminal-only secondary CAN profile passes stage 5 and skips stages 6-8, never vehicleReady', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    await repo.connect(TransportSpec(
      'MS-CAN terminal',
      () => DemoTransport(elm: _TerminalElm(), latency: const Duration(milliseconds: 1)),
      forceProtocol: ObdProtocol.gmSwCan,
    ));
    expect(repo.state, ConnState.waitingForCar);
    expect(repo.terminalBus, isTrue);
    final snap = repo.handshake!;
    expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.skipped);
    expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.skipped);
    expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.skipped);
  });

  test('reconnect starts a new attempt id with isReconnect and revalidates stages 2-8', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    DemoTransport? current;
    await repo.connect(TransportSpec('Reconnectable', () {
      current = DemoTransport(latency: const Duration(milliseconds: 1));
      return current!;
    }));
    final firstAttempt = repo.handshakeAttemptId;
    expect(repo.state, ConnState.connected);
    expect(repo.handshake!.isReconnect, isFalse);
    await current!.disconnect();
    await waitFor(() => repo.handshakeAttemptId > firstAttempt && repo.state == ConnState.connected,
        timeout: const Duration(seconds: 12));
    expect(repo.reconnects, 1);
    final snap = repo.handshake!;
    expect(snap.attemptId, greaterThan(firstAttempt));
    expect(snap.isReconnect, isTrue);
    expect(snap.stage(HandshakeStageId.discoverAdapter).status, HandshakeStageStatus.passed);
    for (final id in HandshakeStageId.values.skip(1)) {
      expect(snap.stage(id).status, HandshakeStageStatus.passed, reason: id.name);
    }
  });

  test('failed connection can retry with a fresh attempt id and reach vehicleReady', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    var calls = 0;
    final spec = TransportSpec('Retry adapter', () {
      calls++;
      if (calls == 1) return _KindDemoTransport(TransportKind.usb, 'USB adapter', failConnect: true);
      return _KindDemoTransport(TransportKind.usb, 'USB adapter');
    });
    await repo.connect(spec);
    expect(repo.state, ConnState.failed);
    final first = repo.handshake!;
    expect(first.stage(HandshakeStageId.establishTransport).status, HandshakeStageStatus.failed);
    expect(first.stage(HandshakeStageId.establishTransport).recovery, isNotEmpty);
    expect(first.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
    await repo.retry();
    expect(repo.state, ConnState.connected, reason: repo.error ?? '');
    final second = repo.handshake!;
    expect(second.attemptId, greaterThan(first.attemptId));
    expect(second.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
  });

  test('missing adapter/port fails stage 1 with actionable recovery', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    await repo.connect(TransportSpec('Missing COM9', () => throw StateError('COM9 not found')));
    expect(repo.state, ConnState.failed);
    var stage = repo.handshake!.stage(HandshakeStageId.discoverAdapter);
    expect(stage.status, HandshakeStageStatus.failed);
    expect(stage.error, contains('COM9'));
    expect(stage.recovery, isNotEmpty);

    final repo2 = VehicleRepository();
    repo2.recordDiscoveryFailure('The saved adapter is not plugged in.');
    stage = repo2.handshake!.stage(HandshakeStageId.discoverAdapter);
    expect(stage.status, HandshakeStageStatus.failed);
    expect(stage.error, contains('not plugged in'));
    expect(repo2.state, ConnState.failed);
  });

  test('cancel during transport connect fences late completion from mutating stages', () async {
    final repo = VehicleRepository();
    final radio = _DelayedConnectTransport(DemoTransport(latency: const Duration(milliseconds: 1)));
    final opening = repo.connect(TransportSpec('Pending USB', () => radio));
    addTearDown(() async {
      if (!radio.release.isCompleted) radio.release.complete();
      await opening;
      await repo.disconnect();
    });
    await radio.started.future;
    expect(repo.state, ConnState.connecting);
    final attempt = repo.handshakeAttemptId;
    final before = repo.handshake!.formatDiagnosticsReport();
    expect(repo.handshake!.stage(HandshakeStageId.establishTransport).status, HandshakeStageStatus.running);
    await repo.disconnect();
    expect(radio.disconnects, greaterThan(0));
    radio.release.complete();
    await opening;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(repo.state, ConnState.idle);
    expect(repo.info, isNull);
    expect(repo.handshakeAttemptId, attempt);
    expect(repo.handshake!.formatDiagnosticsReport(), before);
    expect(repo.handshake!.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.pending);
    expect(repo.handshake!.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
  });

  test('disconnect mid-handshake freezes current attempt without late stage mutation', () async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final elm = DemoElm327();
    final opening = repo.connect(TransportSpec(
      'Slow handshake',
      () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 20)),
    ));
    await waitFor(() => repo.handshake?.stage(HandshakeStageId.identifyAdapter).status == HandshakeStageStatus.running);
    await repo.disconnect();
    await opening;
    expect(repo.state, ConnState.idle);
    final before = repo.handshake!.formatDiagnosticsReport();
    final attempt = repo.handshakeAttemptId;
    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(repo.state, ConnState.idle);
    expect(repo.handshakeAttemptId, attempt);
    expect(repo.handshake!.formatDiagnosticsReport(), before);
    expect(repo.handshake!.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
  });

  test('native dongle ACK/config passes 3-4, silent stage 6 waits, then wake-up reaches stage 8', () async {
    var awake = false;
    final transport = SimDongle(respond: (request) {
      if (!awake) return [];
      if (request[0] == 0x01 && request[1] == 0x00) return [0x41, 0x00, 0x00, 0x10, 0x00, 0x00];
      if (request[0] == 0x01 && request[1] == 0x0C) return [0x41, 0x0C, 0, 0];
      return [0x7F, request[0], 0x11];
    });
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    await repo.connect(TransportSpec('Native test', () => transport, isDongle: true));
    expect(repo.state, ConnState.waitingForCar);
    var snap = repo.handshake!;
    expect(snap.isSimulated, isTrue, reason: 'Sim dongle is labeled simulated');
    expect(snap.stage(HandshakeStageId.identifyAdapter).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.identifyAdapter).summary,
        contains('Binary-framed native dongle'));
    expect(snap.stage(HandshakeStageId.testAdapterCommands).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.testAdapterCommands).summary, contains('0x7DF / 0x7E8'));
    expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
    expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.pending);
    expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
    expect(snap.formatDiagnosticsReport(), isNot(contains('ELM327')));

    awake = true;
    await waitFor(() => repo.state == ConnState.connected);
    snap = repo.handshake!;
    expect(snap.stage(HandshakeStageId.detectProtocol).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.identifyVehicleCapabilities).status, HandshakeStageStatus.passed);
    expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
    await waitFor(() => repo.values[0x0C] != null);
  });
}
