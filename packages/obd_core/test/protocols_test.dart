// Every ELM327 protocol, end to end through ElmSession + ObdClient, against a
// fake adapter that answers in each protocol's wire format
// (test/support/multi_protocol_elm.dart). Each run does what the app does on
// connect and on the Codes, Vehicle and Readiness screens: bring-up, protocol
// detection, supported PIDs, live data, codes, VIN / calibration ID / ECU
// name, readiness, freeze frame, then Clear codes and a re-read.
import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/multi_protocol_elm.dart';

const _expectedPids = {0x01, 0x04, 0x05, 0x0B, 0x0C, 0x0D, 0x0F, 0x10, 0x11, 0x20, 0x21, 0x2F, 0x40, 0x42, 0x46};
const _expectedLive = {
  0x04: 25.098,
  0x05: 90.0,
  0x0B: 35.0,
  0x0C: 812.5,
  0x0D: 60.0,
  0x0F: 25.0,
  0x10: 4.5,
  0x11: 20.0,
  0x21: 16.0,
  0x2F: 50.196,
  0x42: 14.2,
  0x46: 20.0,
};

ObdProtocol _byCode(String code) => ObdProtocol.values.firstWhere((p) => p.code == code);

/// Bring-up exactly as VehicleRepository does it.
Future<ObdClient> _bringUp(MultiProtocolElm t, {ObdProtocol? force}) async {
  final c = ObdClient(t);
  await t.connect();
  await c.session.initialize(forceProtocol: force);
  c.supportedPids = await c.discoverSupportedPids();
  return c;
}

Future<void> _fullRun(String code, {bool forced = false, bool pad = true, bool squeezed = false}) async {
  final t = MultiProtocolElm(testCar(code), padCan: pad, ignoreSpacesOn: squeezed);
  final c = await _bringUp(t, force: forced ? _byCode(code) : null);

  expect(c.session.info!.protocol.code, code, reason: 'detected protocol');
  expect(c.session.info!.protocolText, contains(elmProtocolNames[code]!));
  expect(c.supportedPids, _expectedPids, reason: 'union of both modules, bitmap chain followed');

  final live = await c.readPids([for (final p in _expectedLive.keys) pidById[p]!]);
  for (final e in _expectedLive.entries) {
    expect(live[e.key]?.value, closeTo(e.value, 0.01), reason: 'PID ${e.key.toRadixString(16)}');
  }

  final dtcs = await c.readDtcs();
  Set<String> of(DtcKind k) => {
    for (final d in dtcs)
      if (d.kind == k) d.code,
  };
  expect(of(DtcKind.stored), {'P0301', 'P0171', 'P0420', 'U0100', 'P0700'});
  expect(of(DtcKind.pending), {'P0300'});
  expect(of(DtcKind.permanent), isCanCode(code) ? {'P0420'} : <String>{}, reason: 'Mode 0A is answered on CAN only');
  expect(dtcs.where((d) => d.code == 'P0700').single.ecu, isNotEmpty);

  expect(await c.readVin(), testVin);
  expect(await c.readCalibrationId(), 'JMB*36761500');
  expect(await c.readEcuName(), 'ECM-EngineControl');

  final mon = await c.readMonitorStatus();
  expect(mon, isNotNull);
  expect(mon!.milOn, isTrue);
  expect(mon.dtcCount, 4);

  final ff = await c.readFreezeFrame([pidById[0x0C]!, pidById[0x05]!]);
  expect(ff?.triggerDtc, 'P0301');
  expect(ff?.values[pidById[0x0C]!], 750);
  expect(ff?.values[pidById[0x05]!], 88);

  expect(await c.clearDtcs(), isTrue, reason: 'Mode 04 answered with 44');
  expect(await c.readDtcs(), isEmpty, reason: 'codes gone after clear');
  expect((await c.readMonitorStatus())!.milOn, isFalse);

  await c.disconnect();
}

void main() {
  group('fake adapter', () {
    test('J1850 CRC matches the CRC-8/SAE-J1850 check value', () {
      expect(crcJ1850('123456789'.codeUnits), 0x4B);
    });

    test('wire layout per protocol family', () async {
      Future<List<String>> lines(String code, String cmd) async {
        final t = MultiProtocolElm(testCar(code));
        final s = ElmSession(t);
        await t.connect();
        s.attach();
        await s.send('ATE0', checkErrors: false);
        await s.send('ATH1', checkErrors: false);
        final out = await s.send(cmd);
        await s.dispose();
        return out;
      }

      expect(
        (await lines('2', '010D')).first,
        '48 6B 10 41 0D 3C ${crcJ1850([0x48, 0x6B, 0x10, 0x41, 0x0D, 0x3C]).toRadixString(16).padLeft(2, '0').toUpperCase()}',
      );
      expect((await lines('3', '010D')).first, '48 6B 10 41 0D 3C 4D');
      expect((await lines('5', '010D')).first, '83 F1 10 41 0D 3C 0E');
      expect((await lines('6', '010D')).first, '7E8 03 41 0D 3C 00 00 00 00');
      expect((await lines('7', '010D')).first, '18 DA F1 10 03 41 0D 3C 00 00 00 00');
    });
  });

  group('SAE J1979 protocols 1-9 (found by Detect)', () {
    for (final code in ['1', '2', '3', '4', '5', '6', '7', '8', '9']) {
      final name = '$code ${elmProtocolNames[code]}';
      test('$name: Detect', () => _fullRun(code));
      test('$name: forced', () => _fullRun(code, forced: true));
      test('$name: adapter squeezes out spaces', () => _fullRun(code, squeezed: true));
      if (isCanCode(code)) test('$name: CAN frames not padded', () => _fullRun(code, pad: false));
    }
  });

  group('user CAN protocols (B, C): only when chosen', () {
    for (final code in ['B', 'C']) {
      final name = '$code ${elmProtocolNames[code]}';
      test('$name: Detect does not find it (the ELM search covers 1-9)', () async {
        final t = MultiProtocolElm(testCar(code));
        await expectLater(
          _bringUp(t),
          throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.unableToConnect)),
        );
      });
      test('$name: forced', () => _fullRun(code, forced: true));
    }
  });

  group('SAE J1939 (A): not supported yet', () {
    // Revline speaks SAE J1979 (Modes 01-0A). A J1939 truck answers PGN
    // requests instead, so bring-up stops at 0100. These pin today's
    // behaviour; they change when J1939 support lands.
    test('Detect does not find it', () async {
      final t = MultiProtocolElm(testCar('A'));
      await expectLater(
        _bringUp(t),
        throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.unableToConnect)),
      );
    });
    test('forced: the truck does not answer Mode 01, so it looks like ignition off', () async {
      // Since the just-works bring-up (S2), a silent car is "adapter
      // connected, turn the ignition on" rather than an error. The J1939
      // plan (section 6) has the truck probe run before that state.
      final c = await _bringUp(MultiProtocolElm(testCar('A')), force: ObdProtocol.j1939);
      expect(c.session.info!.carConnected, isFalse);
      expect(c.supportedPids, isEmpty);
    });
  });

  group('VIN when more than one module answers 09 02', () {
    for (final code in ['1', '2', '3', '4', '5', '6', '7', '8', '9']) {
      final name = '$code ${elmProtocolNames[code]}';
      test('$name: both send the VIN', () async {
        final c = await _bringUp(MultiProtocolElm(testCar(code, transVin: testVin)));
        expect(await c.readVin(), testVin);
      });
      test('$name: second module answers first', () async {
        final c = await _bringUp(MultiProtocolElm(testCar(code, transVin: testVin, transFirst: true)));
        expect(await c.readVin(), testVin);
      });
      test('$name: one module sends only 00 bytes', () async {
        final c = await _bringUp(MultiProtocolElm(testCar(code, transVin: '\u0000' * 17, transFirst: true)));
        expect(await c.readVin(), testVin);
      });
    }
  });
}
