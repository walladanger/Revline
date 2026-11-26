import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('response parsing', () {
    test('CAN 11-bit single frame, headers + spaces', () {
      final m = parseMessages(['7E8 04 41 0C 1A F8 AA AA AA'],
          protocol: ObdProtocol.can11_500, headers: true);
      expect(m, hasLength(1));
      expect(m.first.ecu, '7E8');
      expect(m.first.data, [0x41, 0x0C, 0x1A, 0xF8]);
    });

    test('CAN 11-bit, spaces off', () {
      final m = parseMessages(['7E804410C1AF8AAAAAA'],
          protocol: ObdProtocol.can11_500, headers: true);
      expect(m.first.data, [0x41, 0x0C, 0x1A, 0xF8]);
    });

    test('ISO-TP multi-frame VIN reassembly with two ECUs interleaved', () {
      final lines = [
        '7E8 10 14 49 02 01 57 56 57',
        '7E9 03 41 00 98 AA AA AA AA',
        '7E8 21 42 4E 37 41 4E 37 45',
        '7E8 22 45 35 31 32 33 34 35',
      ];
      final m = parseMessages(lines, protocol: ObdProtocol.can11_500, headers: true);
      final vin = m.firstWhere((x) => x.ecu == '7E8');
      expect(String.fromCharCodes(vin.data.sublist(3)), 'WVWBN7AN7EE512345');
      expect(m.any((x) => x.ecu == '7E9'), isTrue);
    });

    test('headerless CAN auto-format multi-frame', () {
      final m = parseMessages(['014', '0: 49 02 01 57 56 57', '1: 42 4E 37 41 4E 37 45', '2: 45 35 31 32 33 34 35'],
          protocol: ObdProtocol.can11_500, headers: false);
      expect(String.fromCharCodes(m.single.data.sublist(3)), 'WVWBN7AN7EE512345');
    });

    test('K-line frame strips header and checksum', () {
      final m = parseMessages(['48 6B 10 41 0D 3C C1'], protocol: ObdProtocol.iso9141, headers: true);
      expect(m.single.ecu, '10');
      expect(m.single.data, [0x41, 0x0D, 0x3C]);
    });

    test('error detection', () {
      expect(() => throwIfError(['NO DATA'], '0142'),
          throwsA(isA<ElmException>().having((e) => e.isBenign, 'benign', true)));
      expect(() => throwIfError(['CAN ERROR'], '0100'),
          throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.canError)));
      expect(cleanLines('0100\rSEARCHING...\r7E8 06 41 00 BE 3F A8 13\r\r', echo: '0100'),
          ['7E8 06 41 00 BE 3F A8 13']);
    });

    test('protocol from ATDPN', () {
      expect(ObdProtocol.fromDpn('A6'), ObdProtocol.can11_500);
      expect(ObdProtocol.fromDpn('7'), ObdProtocol.can29_500);
      expect(ObdProtocol.fromDpn('A3'), ObdProtocol.iso9141);
    });
  });

  group('PID decoding', () {
    test('supported PIDs bitmask', () {
      final s = decodeSupportedPids(0x00, [0xBE, 0x3F, 0xA8, 0x13]);
      expect(s, containsAll([0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x13, 0x15, 0x1C, 0x1F, 0x20]));
      expect(s.contains(0x02), isFalse);
    });

    test('multi-PID split and formulas', () {
      final parts = splitMode01([0x41, 0x0C, 0x1A, 0xF8, 0x0D, 0x3C, 0x05, 0x7B]);
      expect(pidById[0x0C]!.decode(parts[0x0C]!), 1726);
      expect(pidById[0x0D]!.decode(parts[0x0D]!), 60);
      expect(pidById[0x05]!.decode(parts[0x05]!), 83);
      expect(pidById[0xA6]!.decode([0x00, 0x1D, 0x4C, 0x0E]), closeTo(192001.4, 0.01));
    });

    test('monitor status', () {
      final s = MonitorStatus.decode([0x82, 0x07, 0xE5, 0x21]);
      expect(s.milOn, isTrue);
      expect(s.dtcCount, 2);
      expect(s.monitors['Catalyst']!.$2, isFalse); // incomplete (bit 0 of D set)
    });
  });

  group('DTCs', () {
    test('byte decoding', () {
      expect(decodeDtcBytes(0x01, 0x71), 'P0171');
      expect(decodeDtcBytes(0x04, 0x20), 'P0420');
      expect(decodeDtcBytes(0xC1, 0x00), 'U0100');
      expect(decodeDtcBytes(0x42, 0x34), 'C0234');
    });

    test('CAN payload with count byte', () {
      final d = parseDtcPayload([0x43, 0x02, 0x01, 0x71, 0x04, 0x20], DtcKind.stored, isCan: true);
      expect(d.map((x) => x.code), ['P0171', 'P0420']);
      expect(d.first.description, contains('lean'));
    });

    test('K-line payload padded with zeros', () {
      final d = parseDtcPayload([0x43, 0x03, 0x01, 0x00, 0x00, 0x00, 0x00], DtcKind.stored, isCan: false);
      expect(d.single.code, 'P0301');
      expect(d.single.description, 'Cylinder 1 misfire detected');
    });
  });

  group('VIN', () {
    test('demo VIN decodes', () {
      final v = decodeVin(DemoElm327.vin, now: DateTime(2026, 11, 19));
      expect(v.valid, isTrue);
      expect(v.checkDigitOk, isTrue);
      expect(v.manufacturer, 'Volkswagen');
      expect(v.modelYear, 2014);
      expect(v.region, 'Europe');
    });
  });

  group('Care schedule', () {
    final now = DateTime(2026, 11, 19);
    test('fresh service shows full interval', () {
      final s = evaluateService(
          ServiceItem(id: 'oil', name: 'Oil', intervalKm: 10000, intervalMonths: 12, lastKm: 192015, lastDate: now),
          odometerKm: 192015, now: now);
      expect(s.state, ServiceState.ok);
      expect(s.kmLeft, 10000);
      expect(s.remainingFraction, closeTo(1, 0.001));
      expect(s.describe(DistanceUnit.km), contains('10 000 km left'));
      expect(s.describe(DistanceUnit.km), contains('12 months left'));
    });

    test('whichever comes first: time wins', () {
      final s = evaluateService(
          ServiceItem(id: 'oil', name: 'Oil', intervalKm: 10000, intervalMonths: 12, lastKm: 190000, lastDate: DateTime(2025, 12, 1)),
          odometerKm: 191000, now: now);
      expect(s.state, ServiceState.dueSoon);
    });

    test('overdue by distance, miles display', () {
      final s = evaluateService(
          ServiceItem(id: 'air', name: 'Air', intervalKm: 20000, lastKm: 170000),
          odometerKm: 192015, now: now);
      expect(s.state, ServiceState.overdue);
      expect(s.describe(DistanceUnit.mi), contains('mi overdue'));
    });

    test('no history => unknown', () {
      final s = evaluateService(const ServiceItem(id: 'x', name: 'X', intervalKm: 1000), odometerKm: 5, now: now);
      expect(s.state, ServiceState.unknown);
      expect(s.describe(DistanceUnit.km), 'Tap to record the last service');
    });

    test('addMonths clamps', () {
      expect(addMonths(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 28));
    });
  });

  group('end to end against the demo ECU', () {
    test('connect, discover, read, codes, VIN, clear', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      final info = await client.connect();
      expect(info.protocol, ObdProtocol.can11_500);
      expect(info.version, contains('ELM327'));
      expect(client.supportedPids, containsAll([0x0C, 0x0D, 0x05, 0xA6]));

      final r = await client.readPids([pidById[0x0C]!, pidById[0x0D]!, pidById[0x05]!, pidById[0xA6]!]);
      expect(r.keys, containsAll([0x0C, 0x0D, 0x05, 0xA6]));
      expect(r[0x0C]!.value, greaterThan(500));
      expect(r[0xA6]!.value, greaterThan(192000));

      final dtcs = await client.readDtcs();
      expect(dtcs.map((d) => d.code), containsAll(['P0171', 'P0420', 'P0301']));
      expect((await client.readMonitorStatus())!.milOn, isTrue);
      expect(await client.readVin(), DemoElm327.vin);
      expect(await client.readEcuName(), contains('ECM'));

      final ff = await client.readFreezeFrame([pidById[0x0C]!, pidById[0x05]!]);
      expect(ff!.triggerDtc, 'P0171');
      expect(ff.values[pidById[0x0C]!], 750);

      expect(await client.clearDtcs(), isTrue);
      expect(await client.readDtcs(), isEmpty);
      await client.disconnect();
    });
  });
}
