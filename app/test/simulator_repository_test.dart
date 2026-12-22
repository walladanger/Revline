import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/simulator_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/platform/io_bits.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('actual TCP socket + Revline app handshake is simulated, monitored and one-client', () async {
    final sim = SimulatorRepository();
    final vehicle = VehicleRepository();
    addTearDown(() async {
      await vehicle.disconnect();
      await sim.shutdown();
    });

    expect(sim.serverBind, '127.0.0.1');
    expect(sim.currentPort, 35000);
    expect(sim.lanExposureWarning, isFalse);
    expect(sim.serverRunning, isFalse);
    expect(await sim.startServer(port: 0), isTrue);
    expect(sim.serverRunning, isTrue);
    expect(sim.sessionActive, isTrue);
    expect(sim.currentBind, '127.0.0.1');
    final port = sim.currentPort;
    expect(port, greaterThan(0));

    await vehicle.connect(TransportSpec(
      'Simulator TCP 127.0.0.1:$port',
      () => createWifiTransport('127.0.0.1', port),
      isSimulated: true,
    ));
    for (var i = 0; i < 400 && !vehicle.isConnected && vehicle.state != ConnState.failed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(vehicle.state, ConnState.connected,
        reason: '${vehicle.error} ${vehicle.status} ${vehicle.handshake?.formatDiagnosticsReport()}');
    expect(vehicle.isConnected, isTrue);
    expect(vehicle.handshake!.isSimulated, isTrue);
    expect(vehicle.handshake!.passedCount, 8);
    expect(vehicle.handshake!.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
    for (var i = 0; i < 100 && !vehicle.identityRead; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(vehicle.identityRead, isTrue);
    expect(vehicle.vin, sim.profile.vin);
    expect(vehicle.handshake!.formatDiagnosticsReport(), contains('SIMULATED: YES'));
    expect(vehicle.handshake!.formatDiagnosticsReport(), isNot(contains(sim.profile.vin)));
    expect(sim.clients.where((c) => c.active).length, 1);
    expect(sim.clients.first.commands, greaterThan(0));
    expect(sim.clients.first.lastCommand, isNotEmpty);
    expect(sim.traffic.any((e) => e.source == 'tcp' && e.direction == 'TX'), isTrue);
    expect(sim.traffic.any((e) => e.source == 'tcp' && e.direction == 'RX'), isTrue);

    // One-client default: a second client is rejected with SIMULATOR BUSY.
    final second = await Socket.connect('127.0.0.1', port);
    final bytes = await second.first.timeout(const Duration(seconds: 2));
    expect(String.fromCharCodes(bytes), contains('SIMULATOR BUSY'));
    await second.close();
    expect(sim.rejectedClients, 1);

    await sim.stopServer();
    expect(sim.serverRunning, isFalse);
    await vehicle.disconnect();
  });

  test('TCP handshake failure reports simulated failed stage and reconnect passes', () async {
    final sim = SimulatorRepository();
    final vehicle = VehicleRepository();
    addTearDown(() async {
      await vehicle.disconnect();
      await sim.shutdown();
    });
    sim.addFault(SimFault(kind: SimFaultKind.malformed, commandPattern: '0100', remaining: 1));
    expect(await sim.startServer(port: 0), isTrue);
    final port = sim.currentPort;
    final spec = TransportSpec(
      'Simulator TCP 127.0.0.1:$port',
      () => createWifiTransport('127.0.0.1', port),
      isSimulated: true,
    );
    await vehicle.connect(spec);
    for (var i = 0; i < 400 && vehicle.state == ConnState.connecting; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(vehicle.isConnected, isFalse);
    expect(vehicle.state, isNot(ConnState.connecting));
    expect(vehicle.handshake!.isSimulated, isTrue);
    expect(vehicle.handshake!.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
    await vehicle.disconnect();

    sim.clearFaults();
    await vehicle.connect(spec);
    for (var i = 0; i < 400 && !vehicle.isConnected && vehicle.state != ConnState.failed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(vehicle.state, ConnState.connected,
        reason: '${vehicle.error} ${vehicle.status} ${vehicle.handshake?.formatDiagnosticsReport()}');
    expect(vehicle.handshake!.passedCount, 8);
    await vehicle.disconnect();
  });

  test('server rejects WAN/all-interface binds while warning for private LAN', () async {
    final sim = SimulatorRepository();
    addTearDown(sim.shutdown);

    sim.setServerConfig(bindAddress: '192.168.1.50', port: 0);
    expect(sim.lanExposureWarning, isTrue);
    expect(sim.bindProblem, isNull);
    sim.setServerConfig(bindAddress: '10.0.0.8', port: 0);
    expect(sim.lanExposureWarning, isTrue);
    expect(sim.bindProblem, isNull);

    sim.setServerConfig(bindAddress: '0.0.0.0', port: 0);
    expect(sim.bindProblem, isNotNull);
    expect(sim.lanExposureWarning, isTrue);
    expect(await sim.startServer(), isFalse);
    expect(sim.serverRunning, isFalse);
    expect(sim.serverError, contains('private LAN'));

    sim.setServerConfig(bindAddress: '8.8.8.8', port: 0);
    expect(sim.bindProblem, isNotNull);
    expect(await sim.startServer(), isFalse);
    expect(sim.serverRunning, isFalse);

    sim.setServerConfig(bindAddress: '127.0.0.1', port: 0);
    expect(sim.lanExposureWarning, isFalse);
    expect(sim.bindProblem, isNull);
  });

  test('scenario import/export, emergency stop and shutdown clean up', () async {
    final sim = SimulatorRepository();
    expect(await sim.startServer(port: 0), isTrue);
    expect(sim.sessionActive, isTrue);
    expect(sim.hasActiveWork, isTrue);

    final context = sim.exportScenarioJson();
    expect(context, contains('"hardwareVerified": false'));
    final run = sim.runScenario();
    expect(run.passed, isTrue, reason: run.results.map((r) => '${r.name}: ${r.detail}').join('; '));
    expect(sim.exportResultsJson(), contains('"passed": true'));
    expect(sim.history, isNotEmpty);

    final importedName = sim.importScenarioJson(context);
    expect(importedName, contains('synthetic scenario'));
    expect(sim.profile.hardwareVerified, isFalse);

    await sim.stopSession(emergency: true);
    expect(sim.sessionActive, isFalse);
    expect(sim.serverRunning, isFalse);
    expect(sim.hasActiveWork, isFalse);
    expect(sim.history.any((h) => h.summary.contains('Emergency stop')), isTrue);

    sim.startSession();
    final snap = await sim.runConnectionTest();
    expect(snap!.passedCount, 8);
    final reconnect = await sim.runConnectionTest(reconnect: true);
    expect(reconnect!.isReconnect, isTrue);
    expect(reconnect.attemptId, greaterThan(snap.attemptId));
    expect(reconnect.passedCount, 8);

    await sim.shutdown();
    expect(sim.serverRunning, isFalse);
    expect(sim.sessionActive, isFalse);
  });
}
