import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('synthetic profile and emulator', () {
    test('initial profile is explicitly synthetic and editable', () {
      final sim = VehicleSimulator();
      expect(sim.profile.name, '2014 VW CC 2.0T');
      expect(sim.profile.synthetic, isTrue);
      expect(sim.profile.hardwareVerified, isFalse);
      expect(sim.profile.enabledModules.map((m) => m.id), containsAll(['ecm', 'tcm']));
      expect(sim.profile.modules.where((m) => !m.enabled).map((m) => m.id), containsAll(['abs', 'bcm']));
      expect(sim.supportedPids, contains(0x0C));
      expect(sim.supportedPids, contains(0xA6));

      sim.updateProfile(name: 'Edited synthetic car', vin: 'WVWZZZ1KZEW000002');
      expect(sim.profile.name, 'Edited synthetic car');
      expect(sim.profile.vin, 'WVWZZZ1KZEW000002');
      expect(sim.profile.hardwareVerified, isFalse);

      sim.setModuleEnabled('tcm', false);
      expect(sim.profile.enabledModules.length, 1);
      sim.setSensor(0x0C, 1500);
      expect(sim.profile.sensors[0x0C], 1500);
      sim.setBatteryVoltage(12.4);
      expect(sim.batteryVoltage, 12.4);
      expect(sim.profile.sensors[0x42], 12.4);
      expect(sim.handleCommand('ATRV').reply, contains('12.4V'));

      sim.setIgnition(false);
      expect(sim.handleCommand('0100').reply, contains('UNABLE TO CONNECT'));
      sim.setIgnition(true);
      expect(sim.handleCommand('0100').reply, contains('41 00'));
    });

    test('ELM commands, multi-frame VIN, DTCs, freeze frame and read-only clears work', () async {
      final sim = VehicleSimulator();
      final transport = InProcessSimulatorTransport(sim, latency: Duration.zero);
      final client = ObdClient(transport);
      addTearDown(client.disconnect);

      final info = await client.connect();
      expect(info.version, contains('SIMULATOR'));
      expect(info.description, contains('synthetic'));
      expect(info.carConnected, isTrue);
      expect(client.supportedPids, containsAll([0x0C, 0x0D, 0x05, 0xA6]));
      expect(sim.adapterState['Firmware'], contains('SIMULATOR'));

      final messages = await client.session.request('0902');
      expect(messages, isNotEmpty);
      expect(await client.readVin(), sim.profile.vin);
      expect(await client.readEcuName(), contains('SIMULATED'));

      final dtcs = await client.readDtcs();
      expect(dtcs.map((d) => d.code), containsAll(['P0171', 'P0420']));
      final freeze = await client.readFreezeFrame([pidById[0x0C]!, pidById[0x05]!]);
      expect(freeze, isNotNull);
      expect(freeze!.values[pidById[0x0C]], closeTo(780, 0.1));
      expect(freeze.values[pidById[0x05]], closeTo(86, 0.1));

      sim.setDtcs(stored: ['P0300'], pending: [], permanent: ['P0420']);
      expect((await client.readDtcs()).map((d) => d.code), containsAll(['P0300', 'P0420']));
      expect(await client.clearDtcs(), isTrue);
      expect(sim.profile.storedDtcs, isEmpty);
      expect(await client.session.sendRaw('ATBAD'), '?');
    });

    test('tracks editable ECU modules, sensors and freeze frame values', () {
      final sim = VehicleSimulator();
      sim.addModule(id: 'new', name: 'Added synthetic module', requestId: '7E2', responseId: '7EA');
      sim.updateModule('new', name: 'Renamed module', supportedPids: const [0x0C, 0x0D, 0x11]);
      expect(sim.profile.modules.last.name, 'Renamed module');
      expect(sim.profile.modules.last.supportedPids, [0x0C, 0x0D, 0x11]);
      sim.setFreezeFrameValue(0x0D, 33);
      expect(sim.profile.freezeFrame[0x0D], 33);
      sim.removeFreezeFrameValue(0x0D);
      expect(sim.profile.freezeFrame.containsKey(0x0D), isFalse);
      sim.removeModule('new');
      expect(sim.profile.modules.any((m) => m.id == 'new'), isFalse);

      sim.addSyntheticProfile('Second synthetic car');
      expect(sim.profileList.length, 2);
      expect(sim.profile.name, 'Second synthetic car');
      expect(sim.profile.synthetic, isTrue);
      sim.setProfile(1);
      sim.removeSelectedProfile();
      expect(sim.profileList.length, 1);
      expect(sim.profile.name, '2014 VW CC 2.0T');
      expect(sim.profile.hardwareVerified, isFalse);
    });

    test('disabling all ECM modules produces NO DATA', () async {
      final sim = VehicleSimulator();
      for (final m in sim.profile.modules) {
        sim.setModuleEnabled(m.id, false);
      }
      expect(sim.handleCommand('0100').reply, contains('NO DATA'));
      final snap = await sim.runConnectionTest(latency: Duration.zero);
      expect(snap!.isSimulated, isTrue);
      expect(snap.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, isNot(HandshakeStageStatus.passed));
    });
  });

  group('scripted faults', () {
    test('timeout returns no response and times out the real ELM client', () async {
      final sim = VehicleSimulator();
      final transport = InProcessSimulatorTransport(sim, latency: Duration.zero);
      final session = ElmSession(transport, defaultTimeout: const Duration(milliseconds: 120));
      addTearDown(session.dispose);
      await transport.connect();
      await session.initialize();
      sim.addFault(SimFault(kind: SimFaultKind.timeout, commandPattern: '010C', remaining: 1));
      await expectLater(session.send('010C'), throwsA(isA<ElmException>()));
      expect(sim.traffic.any((e) => e.direction == 'RX' && e.text == '<timeout>'), isTrue);
      expect(sim.faults.single.enabled, isFalse);
      await transport.disconnect();
    });

    test('malformed and NO DATA fail validation, then reconnect passes fresh stages', () async {
      for (final kind in [SimFaultKind.malformed, SimFaultKind.noData]) {
        final sim = VehicleSimulator();
        sim.addFault(SimFault(kind: kind, commandPattern: '0100', remaining: 1));
        final failed = await sim.runConnectionTest(latency: Duration.zero);
        expect(failed!.stage(HandshakeStageId.validateEcuResponse).status, HandshakeStageStatus.failed,
            reason: kind.name);
        expect(failed.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
        expect(failed.isSimulated, isTrue);
        final firstAttempt = failed.attemptId;

        sim.clearFaults();
        final reconnected = await sim.runConnectionTest(reconnect: true, latency: Duration.zero);
        expect(reconnected!.isReconnect, isTrue);
        expect(reconnected.attemptId, greaterThan(firstAttempt));
        expect(reconnected.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
        expect(reconnected.failedCount, 0);
        expect(reconnected.passedCount, 8);
      }
    });

    test('unsupported optional command is non-fatal and recorded', () async {
      final sim = VehicleSimulator();
      sim.addFault(SimFault(kind: SimFaultKind.unsupportedCommand, commandPattern: 'AT@1', remaining: 1));
      final snap = await sim.runConnectionTest(latency: Duration.zero);
      expect(snap!.stage(HandshakeStageId.testAdapterCommands).status, HandshakeStageStatus.passed);
      expect(snap.stage(HandshakeStageId.testAdapterCommands).unsupportedOptional, contains('AT@1'));
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
    });

    test('multi-frame and disconnect faults behave as scripted', () async {
      final sim = VehicleSimulator();
      sim.addFault(SimFault(kind: SimFaultKind.multiFrame, commandPattern: '0100', remaining: 1));
      final multi = sim.handleCommand('0100');
      expect(multi.reply, contains('014'));
      expect(multi.reply, contains('0:'));
      expect(multi.reply, contains('57 56 57')); // synthetic VIN starts WVW

      sim.clearFaults();
      sim.addFault(SimFault(kind: SimFaultKind.disconnect, commandPattern: '0100', remaining: 1));
      final transport = InProcessSimulatorTransport(sim, latency: Duration.zero);
      await transport.connect();
      final done = transport.done;
      await transport.write(Uint8List.fromList('0100\r'.codeUnits));
      await done.timeout(const Duration(seconds: 1));
      expect(transport.isConnected, isFalse);
    });

    test('one-shot and unlimited fault counters behave correctly', () {
      final sim = VehicleSimulator();
      sim.addFault(SimFault(kind: SimFaultKind.noData, commandPattern: '0100', remaining: 2));
      expect(sim.handleCommand('0100').reply, contains('NO DATA'));
      expect(sim.handleCommand('0100').reply, contains('NO DATA'));
      expect(sim.handleCommand('0100').reply, contains('41 00'));
      expect(sim.faults.single.enabled, isFalse);

      sim.clearFaults();
      sim.addFault(SimFault(kind: SimFaultKind.multiFrame, commandPattern: '*'));
      expect(sim.handleCommand('010C').reply, contains('014'));
      expect(sim.handleCommand('010C').reply, contains('014'));
      expect(sim.faults.single.enabled, isTrue);
    });
  });

  group('deterministic scenarios, runner and history', () {
    test('same seed yields the same malformed reply and scenario results', () {
      String malformed(int seed) {
        final sim = VehicleSimulator(seed: seed);
        sim.addFault(SimFault(kind: SimFaultKind.malformed, commandPattern: '0100'));
        return sim.handleCommand('0100').reply ?? '';
      }

      expect(malformed(7), malformed(7));
      expect(malformed(7), isNot(malformed(99)));

      final a = VehicleSimulator(seed: 7);
      final b = VehicleSimulator(seed: 7);
      final runA = a.runScenario(a.exportScenario());
      final runB = b.runScenario(b.exportScenario());
      expect(runA.seed, 7);
      expect(runA.passed, isTrue, reason: runA.results.where((r) => !r.passed).map((r) => '${r.name}: ${r.detail}').join('; '));
      expect(runA.results.length, 6);
      expect([for (final r in runA.results) '${r.name}:${r.passed}:${r.detail}'],
          [for (final r in runB.results) '${r.name}:${r.passed}:${r.detail}']);
    });

    test('scenario JSON import/export round-trips without claiming hardware validation', () {
      final sim = VehicleSimulator(seed: 11);
      sim.setBatteryVoltage(13.1);
      sim.addFault(SimFault(kind: SimFaultKind.unsupportedCommand, commandPattern: 'AT@1', remaining: 1));
      final exported = sim.exportScenario();
      final jsonText = exported.toPrettyJson();
      expect(jsonText, contains('"hardwareVerified": false'));
      expect(jsonText, contains('"synthetic": true'));

      final other = VehicleSimulator();
      final imported = other.importScenarioJson(jsonText);
      expect(imported.seed, 11);
      expect(other.profile.hardwareVerified, isFalse);
      expect(other.profile.synthetic, isTrue);
      expect(other.batteryVoltage, 13.1);
      expect(other.faults.single.kind, SimFaultKind.unsupportedCommand);

      final run = other.runScenario(imported);
      expect(run.passed, isTrue);
      final report = run.toPrettyJson();
      expect(report, contains('"hardwareVerified": false'));
      expect(report, contains('"passed": true'));
      expect(other.history.where((h) => h.kind == 'scenario'), isNotEmpty);
    });

    test('malformed scenario JSON is rejected cleanly', () {
      final sim = VehicleSimulator();
      expect(() => sim.importScenarioJson('{not json'), throwsFormatException);
      expect(() => sim.importScenarioJson('{"schemaVersion":99}'), throwsFormatException);
    });

    test('emergency stop, reset and history are safe and deterministic', () async {
      final sim = VehicleSimulator(seed: 5);
      sim.startSession();
      sim.handleCommand('ATI', source: 'console');
      expect(sim.sessionActive, isTrue);
      await sim.emergencyStop();
      expect(sim.sessionActive, isFalse);
      expect(sim.history.single.kind, 'session');
      expect(sim.history.single.summary, contains('Emergency stop'));
      expect(sim.traffic, isNotEmpty);

      sim.resetSimulator();
      expect(sim.sessionActive, isFalse);
      expect(sim.profile.name, '2014 VW CC 2.0T');
      expect(sim.profile.hardwareVerified, isFalse);
      expect(sim.seed, 42);
      expect(sim.faults, isEmpty);
      expect(sim.traffic, isEmpty);
      expect(sim.history, isEmpty);
    });
  });

  group('in-process handshake, cancellation, reconnection and bind safety', () {
    test('real ObdClient handshake produces all 8 simulated stages and timestamped events', () async {
      final sim = VehicleSimulator();
      final snap = await sim.runConnectionTest(latency: Duration.zero);
      expect(snap, isNotNull);
      expect(snap!.isSimulated, isTrue);
      expect(snap.stages.length, 8);
      expect(snap.passedCount, 8);
      expect(snap.failedCount, 0);
      expect(snap.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
      expect(snap.confirmedProtocol, contains('ISO 15765-4'));
      expect(sim.stageLog, isNotEmpty);
      expect(sim.stageLog.every((e) => e.attemptId == snap.attemptId), isTrue);
      expect(sim.stageLog.any((e) => e.stageId == HandshakeStageId.vehicleReady), isTrue);
      expect(sim.traffic.any((e) => e.direction == 'TX' && e.text == '0100' && e.source == 'in-process'), isTrue);
      expect(sim.traffic.any((e) => e.direction == 'RX' && e.text.contains('41')), isTrue);
      expect(sim.history.single.kind, 'connection');
      expect(sim.history.single.passed, isTrue);
    });

    test('cancel fences late completion and a new reconnect attempt starts cleanly', () async {
      final sim = VehicleSimulator();
      final pending = sim.runConnectionTest(latency: const Duration(milliseconds: 40));
      await Future<void>.delayed(const Duration(milliseconds: 8));
      expect(sim.connectionRunning, isTrue);
      await sim.cancelConnectionTest();
      final cancelled = await pending.timeout(const Duration(seconds: 2));
      expect(sim.connectionRunning, isFalse);
      expect(cancelled, isNotNull);
      final cancelledAttempt = cancelled!.attemptId;
      expect(sim.stageLog.any((e) => e.status == HandshakeStageStatus.failed && e.summary.contains('cancelled')), isTrue);

      final reconnected = await sim.runConnectionTest(reconnect: true, latency: Duration.zero);
      expect(reconnected!.attemptId, greaterThan(cancelledAttempt));
      expect(reconnected.isReconnect, isTrue);
      expect(reconnected.passedCount, 8);
      expect(reconnected.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
      expect(sim.stageLog.where((e) => e.attemptId == cancelledAttempt && e.summary.contains('passed') && e.stageId == HandshakeStageId.vehicleReady), isEmpty);
    });

    test('bind validation defaults to loopback and warns only for private LAN', () {
      expect(validateSimBindAddress('127.0.0.1'), isNull);
      expect(isLoopbackSimAddress('127.0.0.1'), isTrue);
      expect(simLanExposureWarning('127.0.0.1'), isFalse);
      expect(validateSimBindAddress('localhost'), isNull);
      expect(simLanExposureWarning('localhost'), isFalse);
      expect(validateSimBindAddress('::1'), isNull);
      expect(validateSimBindAddress('192.168.1.20'), isNull);
      expect(simLanExposureWarning('192.168.1.20'), isTrue);
      expect(validateSimBindAddress('10.0.0.5'), isNull);
      expect(validateSimBindAddress('172.20.1.5'), isNull);
      expect(validateSimBindAddress('0.0.0.0'), isNotNull);
      expect(validateSimBindAddress('8.8.8.8'), isNotNull);
      expect(validateSimBindAddress('simulator.example.com'), isNotNull);
    });
  });
}
