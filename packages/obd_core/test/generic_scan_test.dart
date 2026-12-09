import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('parseGenericDtcs', () {
    test('UDS 59 02 records', () {
      final d = parseGenericDtcs([0x59, 0x02, 0xFF, 0x01, 0x71, 0x00, 0x09], saeCodes: true);
      expect(d.single.code, 'P0171');
      expect(d.single.confirmed, isTrue);
    });

    test('KWP2000 58 readDTCByStatus', () {
      final d = parseGenericDtcs([0x58, 0x01, 0x02, 0x99, 0x23], saeCodes: true);
      expect(d.single.code, 'P0299');
      expect(d.single.status, 0x23);
    });

    test('KWP2000 53 readDTC uses the same record layout', () {
      final d = parseGenericDtcs([0x53, 0x01, 0x05, 0x22, 0x01], saeCodes: false);
      expect(d.single.code, '01314');
    });

    test('negative response / empty gives nothing', () {
      expect(parseGenericDtcs([0x7F, 0x19, 0x11], saeCodes: true), isEmpty);
      expect(parseGenericDtcs(const [], saeCodes: true), isEmpty);
    });
  });

  group('generic scan', () {
    test('finds engine + transmission on the demo car, no VAG address table', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      final progress = <int>[];
      final res = await scanGenericUdsModules(
        client.session,
        options: const GenericScanOptions(
          presenceTimeout: Duration(milliseconds: 150),
          identTimeout: Duration(milliseconds: 200),
          dtcTimeout: Duration(milliseconds: 300),
        ),
        onProgress: (done, total, _) => progress.add(done),
      );

      expect(res, hasLength(genericObdTargets.length));
      expect(progress.last, genericObdTargets.length);
      final by = {for (final r in res) r.module.address: r};
      expect(by.keys, ['7E0', '7E1', '7E2', '7E3', '7E4', '7E5', '7E6', '7E7']);

      final engine = by['7E0']!;
      expect(engine.present, isTrue);
      expect(engine.transport, 'UDS');
      expect(engine.partNumber, '06J906027DN');
      expect(engine.softwareVersion, '8270');
      expect(engine.systemName, 'MED17.5.2');
      expect(engine.dtcs.map((d) => d.code), ['P0171', 'P0420']);

      final trans = by['7E1']!;
      expect(trans.present, isTrue);
      expect(trans.partNumber, '02E300051T');
      expect(trans.dtcs, isEmpty);

      expect(by['7E2']!.present, isFalse);
      expect(by['7E7']!.present, isFalse);

      // Normal Mode 01 polling still works after the scan restored 7DF.
      final r = await client.readPids([pidById[0x0C]!]);
      expect(r[0x0C], isNotNull);
      await client.disconnect();
    });

    test('a custom single target that answers nothing is reported absent', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      final res = await scanGenericUdsModules(
        client.session,
        options: const GenericScanOptions(
          targets: [GenericUdsTarget(0x7E5, 0x7ED, 'Auxiliary')],
          broadcastProbe: false,
          presenceTimeout: Duration(milliseconds: 100),
          identTimeout: Duration(milliseconds: 100),
        ),
      );
      expect(res.single.module.name, 'Auxiliary');
      expect(res.single.present, isFalse);
      await client.disconnect();
    });
  });
}
