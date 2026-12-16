import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/multi_protocol_elm.dart';
import 'support/uds29_elm.dart';

const _fast = GenericScanOptions(
  presenceTimeout: Duration(milliseconds: 150),
  identTimeout: Duration(milliseconds: 200),
  dtcTimeout: Duration(milliseconds: 300),
);

/// A CAN-era Honda: PGM-FI (10), combination meter (60) and, found only by
/// the functional broadcast, a module at 0x53.
List<Uds29Module> _honda() => [
      Uds29Module(0x10,
          obd: true,
          dids: {0xF190: '1HGCV1F30LA000001', 0xF187: '37805-6A0-A530', 0xF197: 'PGM-FI'},
          dtcs: [
            [0x01, 0x71, 0x00, 0x09], // P0171 confirmed
          ]),
      Uds29Module(0x60, dids: {0xF187: '78100-TVA-A110'}),
      Uds29Module(0x53, dids: {0xF197: 'EPS'}),
    ];

void main() {
  group('29-bit addressing', () {
    test('normal-fixed pair and hex labels', () {
      const t = GenericUdsTarget.normalFixed(0x10, 'PGM-FI');
      expect(t.tx, 0x18DA10F1);
      expect(t.rx, 0x18DAF110);
      expect(t.is29Bit, isTrue);
      expect(t.normalFixedEcu, 0x10);
      expect(t.txHex, '18DA10F1');
      expect(t.rxHex, '18DAF110');
      const old = GenericUdsTarget(0x7E0, 0x7E8, 'Engine');
      expect(old.is29Bit, isFalse);
      expect(old.normalFixedEcu, isNull);
      expect(old.txHex, '7E0');
    });

    test('29-bit header goes out as ATCP + 3-byte ATSH (works on ELM327 v1.x)', () {
      expect(physicalAddressing(const GenericUdsTarget.normalFixed(0x60, 'Meter')),
          ['ATCP18', 'ATSHDA60F1', 'ATCRA18DAF160', 'ATFCSH18DA60F1']);
      expect(physicalAddressing(const GenericUdsTarget(0x7E0, 0x7E8, 'Engine')), ['ATSH7E0', 'ATCRA7E8', 'ATFCSH7E0']);
      expect(restoreObdAddressing(is29Bit: true), ['ATCP18', 'ATSHDB33F1', 'ATCRA', 'ATFCSM0', 'ATAR']);
      expect(restoreObdAddressing(is29Bit: false), ['ATSH7DF', 'ATCRA', 'ATFCSM0', 'ATAR']);
    });

    test('Honda VIN detection', () {
      expect(isHondaVin('1HGCV1F30LA000001'), isTrue);
      expect(isHondaVin('JHMGK5H70HX000001'), isTrue);
      expect(isHondaVin('19UUB1F50FA000001'), isTrue); // Acura
      expect(isHondaVin('WAUZZZ8T0EA000001'), isFalse);
      expect(isHondaVin(null), isFalse);
      expect(isHondaVin('1H'), isFalse);
    });
  });

  group('29-bit generic scan', () {
    test('scans a Honda on a genuine ELM327 v1.5 and restores 18DB33F1', () async {
      final elm = Uds29Elm(_honda());
      final client = ObdClient(elm);
      await client.connect();
      expect(client.session.protocol.is29Bit, isTrue);

      final res = await scanGenericUdsModules(
        client.session,
        options: GenericScanOptions(
          targets: hondaUdsTargets,
          presenceTimeout: _fast.presenceTimeout,
          identTimeout: _fast.identTimeout,
          dtcTimeout: _fast.dtcTimeout,
        ),
      );
      final by = {for (final r in res) r.module.address: r};
      // Honda list (10, 18, 60, B0, B3) plus 53 from the broadcast.
      expect(by.keys, ['10', '18', '53', '60', 'B0', 'B3']);

      final engine = by['10']!;
      expect(engine.present, isTrue);
      expect(engine.module.name, 'PGM-FI (engine)');
      expect(engine.module.txHex, '18DA10F1');
      expect(engine.vin, '1HGCV1F30LA000001');
      expect(engine.partNumber, '37805-6A0-A530');
      expect(engine.systemName, 'PGM-FI');
      expect(engine.dtcs.map((d) => d.code), ['P0171']);
      expect(engine.dtcs.single.confirmed, isTrue);

      expect(by['60']!.present, isTrue);
      expect(by['60']!.partNumber, '78100-TVA-A110');
      expect(by['53']!.present, isTrue);
      expect(by['53']!.module.name, 'Control module 53');
      expect(by['53']!.systemName, 'EPS');
      expect(by['18']!.present, isFalse);
      expect(by['B0']!.present, isFalse);

      // Never a 4-byte ATSH (genuine v1.x would answer "?") and never an 11-bit header.
      expect(elm.log.where((c) => c.startsWith('ATSH')).every((c) => c.length == 10), isTrue);
      // Back on the functional OBD header, so Mode 01 still works.
      expect(elm.fullHeader, 0x18DB33F1);
      expect(elm.filter, isNull);
      final r = await client.readPids([pidById[0x0C]!]);
      expect(r[0x0C], isNotNull);
      await client.disconnect();
    });

    test('the 11-bit default targets become the 29-bit defaults on a 29-bit car', () async {
      final client = ObdClient(Uds29Elm(_honda()));
      await client.connect();
      final res = await scanGenericUdsModules(
        client.session,
        options: const GenericScanOptions(
          broadcastProbe: false,
          presenceTimeout: Duration(milliseconds: 150),
          identTimeout: Duration(milliseconds: 200),
          dtcTimeout: Duration(milliseconds: 300),
        ),
      );
      expect([for (final r in res) r.module.address], ['10', '18']);
      expect(res.first.present, isTrue);
      expect(res.first.module.name, 'Engine control');
      await client.disconnect();
    });

    test('11-bit targets are skipped on a 29-bit car', () async {
      final client = ObdClient(Uds29Elm(_honda()));
      await client.connect();
      final res = await scanGenericUdsModules(
        client.session,
        options: const GenericScanOptions(
          targets: [GenericUdsTarget(0x7E0, 0x7E8, 'Engine'), GenericUdsTarget.normalFixed(0x60, 'Meter')],
          broadcastProbe: false,
          presenceTimeout: Duration(milliseconds: 150),
          identTimeout: Duration(milliseconds: 200),
        ),
      );
      expect([for (final r in res) r.module.address], ['60']);
      expect(res.single.present, isTrue);
      await client.disconnect();
    });

    test('a pack built from a 29-bit scan keeps the 29-bit pairs', () async {
      final client = ObdClient(Uds29Elm(_honda()));
      await client.connect();
      final res = await scanGenericUdsModules(client.session,
          options: const GenericScanOptions(
            targets: hondaUdsTargets,
            presenceTimeout: Duration(milliseconds: 150),
            identTimeout: Duration(milliseconds: 200),
            dtcTimeout: Duration(milliseconds: 300),
          ));
      await client.disconnect();
      final profile = UdsProfile.fromScan(res)!;
      final json = profile.toJson();
      expect((json['targets'] as List).first, ['18DA10F1', '18DAF110', 'PGM-FI (engine)']);
      final back = UdsProfile.parse(json)!;
      expect(back.targets.map((t) => t.tx), [0x18DA10F1, 0x18DA53F1, 0x18DA60F1]);
      expect(back.targets.every((t) => t.is29Bit), isTrue);
    });
  });

  group('non-CAN car', () {
    for (final code in ['1', '2', '3', '4', '5']) {
      test('protocol $code: both module scans report "no CAN" and send nothing', () async {
        final t = MultiProtocolElm(testCar(code));
        final c = ObdClient(t);
        await c.connect();
        expect(c.session.protocol.isCan, isFalse);
        final before = t.log.length;
        await expectLater(scanUdsModules(c.session), throwsA(isA<NotCanBusException>()));
        await expectLater(scanGenericUdsModules(c.session), throwsA(isA<NotCanBusException>()));
        expect(t.log.length, before);
        try {
          await scanUdsModules(c.session);
        } on NotCanBusException catch (e) {
          expect(e.message, startsWith('No CAN modules to scan: this car uses ${c.session.protocol.description}, not CAN.'));
        }
        await c.disconnect();
      });
    }
  });
}
