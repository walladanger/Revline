import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Tiny synthetic pack (real packs are personal data and never live in the repo).
String samplePack({String version = '2026.11.25'}) => jsonEncode({
      'meta': {
        'format': 'revline-pack',
        'schema': 1,
        'id': 'vag',
        'make': 'VAG',
        'title': 'Volkswagen Group',
        'version': version,
        'brands': ['Volkswagen'],
        'wmi': ['WVW', '3VW'],
        'counts': {'dtc': 2},
        'built': '2026-11-25T23:00:00Z',
      },
      'dtc': [
        ['P0171', 'Fuel Trim,Bank1:System Too Lean'],
        ['P0171', 'duplicate ignored'],
        ['U0121', 'Lost Communication With ABS Control Module'],
      ],
      'obd_dtc': [
        ['P0420', 'Catalyst System Efficiency Below Threshold (Bank 1)'],
      ],
      'models': [
        ['AN', 'CC (USA/CAN)', 2012],
        ['35', 'Passat CC', 2009],
      ],
      'adaptation': [
        ['0x026006c4', 'Production Mode', 4075],
        ['0x02600ccc', 'Activation Of Start/Stop Function', 2527],
      ],
      'actuator': [
        ['0x02600ca5', 'Fan 1 Control Circuit', 2891],
      ],
      'coding': [
        ['Param_Regio', 'Region code'],
      ],
      'formulas': [
        [65538, 'Y = ASCII(X1,X2)'],
      ],
    });

void main() {
  tearDown(dtcTextLookups.clear);

  group('data packs', () {
    test('parse, lookups, VIN model, search', () {
      final p = DataPack.parse(samplePack());
      expect(p.meta.make, 'VAG');
      expect(p.meta.coversVin('WVWBN7AN7EE512345'), isTrue);
      expect(p.meta.coversVin('1HGCM82633A004352'), isFalse);
      expect(p.makeText('P0171'), 'Fuel Trim,Bank1:System Too Lean', reason: 'first text wins');
      expect(p.genericText('P0420'), contains('Catalyst'));
      expect(p.modelsForVin('WVWBN7AN7EE512345'), ['CC (USA/CAN) (2012 >)']);
      expect(p.modelsForVin('1HGCM82633A004352'), isEmpty);
      expect(p.search(RefKind.adaptations, 'start stop').single.title, contains('Start/Stop'));
      expect(p.search(RefKind.codes, 'abs').single.title, 'U0121');
      expect(p.count(RefKind.models), 2);
    });

    test('Audi model codes (4th column = brand) resolve from the VIN', () {
      final p = DataPack.parse(jsonEncode({
        'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'vag', 'make': 'VAG', 'version': '1', 'wmi': ['WVW', 'WAU', 'WA1']},
        'models': [
          ['AN', 'CC (USA/CAN)', 2012, 'Volkswagen'],
          ['FR', 'A5 / S5 (8T)', null, 'Audi'],
          ['8T', 'A5 / S5 (8T)', null, 'Audi'],
          ['FY', 'Q5 / SQ5 / Q5 Sportback (FY)', null, 'Audi'],
        ],
      }));
      expect(p.modelsForVin('WAULFAFR4EA054648'), ['A5 / S5 (8T)'], reason: "the owner's 2014 A5 (US code FR)");
      expect(p.modelsForVin('WAUZZZ8T9EA000000'), ['A5 / S5 (8T)'], reason: 'European VIN, ROW code 8T');
      expect(p.modelsForVin('WA1BNAFY0K2000000'), ['Q5 / SQ5 / Q5 Sportback (FY)']);
      expect(p.modelsForVin('WVWBN7AN7EE512345'), ['CC (USA/CAN) (2012 >)']);
      expect(p.search(RefKind.models, 'A5').first.detail, 'Model code FR · Audi');
    });

    test('rejects foreign or future files', () {
      expect(() => DataPack.parse('{"meta":{"format":"other"}}'), throwsA(isA<PackFormatException>()));
      expect(() => DataPack.parse('{"meta":{"format":"revline-pack","schema":99}}'), throwsA(isA<PackFormatException>()));
      expect(() => PackIndex.parse('{"format":"nope"}'), throwsA(isA<PackFormatException>()));
    });

    test('index entries and update detection', () {
      final idx = PackIndex.parse(jsonEncode({
        'format': 'revline-pack-index',
        'schema': 1,
        'name': 'Garage NAS',
        'packs': [
          {'id': 'vag', 'make': 'VAG', 'title': 'Volkswagen Group', 'version': '2026.12.01', 'url': 'revline-vag.pack', 'size': 861234, 'sha256': 'ab'},
        ],
      }));
      expect(idx.name, 'Garage NAS');
      final installed = DataPack.parse(samplePack()).meta;
      expect(installed.olderThan(idx.packs.single), isTrue);
      expect(idx.packs.single.olderThan(installed), isFalse);
    });

    test('fault-code text hook: pack wording beats the built-in table', () {
      final p = DataPack.parse(samplePack());
      expect(describeDtc('P0171'), contains('lean'));
      dtcTextLookups
        ..add(p.makeText)
        ..add(p.genericText);
      expect(describeDtc('P0171'), 'Fuel Trim,Bank1:System Too Lean');
      expect(describeDtc('P0420'), contains('Catalyst System Efficiency'));
      expect(describeDtc('P0300'), contains('misfire'), reason: 'falls back to built-ins');
    });
  });

  group('UDS', () {
    test('DTC response parsing and failure types', () {
      final d = parseUdsDtcs([0x59, 0x02, 0xFF, 0x01, 0x71, 0x00, 0x09, 0xC1, 0x00, 0x87, 0x28, 0, 0, 0, 0]);
      expect(d.map((x) => x.code), ['P0171', 'U0100']);
      expect(d.first.activeNow, isTrue);
      expect(d.first.confirmed, isTrue);
      expect(d.last.failureType, 'Missing message');
      expect(d.last.statusText, contains('Confirmed'));
    });

    test('scan the demo car: modules, identification, coding, faults; OBD still works after', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      final seen = <int>[];
      final res = await scanUdsModules(client.session, onProgress: (done, total, _) => seen.add(done));
      expect(seen.last, vagScanAddresses().length);
      expect(res.map((r) => r.module.address), vagScanAddresses(), reason: 'address order');
      final found = {for (final r in res.where((r) => r.present)) r.module.address: r};
      expect(found.keys, containsAll(['01', '02', '03', '09', '15', '17', '19']));
      expect(found.containsKey('5F'), isFalse);
      // the demo car's older modules answer over VW TP2.0 only
      expect([for (final r in found.values) if (r.transport == 'TP2.0') r.module.address], ['44', '46', '61']);
      expect(found['44']!.partNumber, '1K0909144M');
      expect(found['44']!.systemName, 'J500 APA-BS KL.070');
      expect(found['44']!.channel, '7A8 → 300');
      expect(found['61']!.partNumber, '7N0907534', reason: 'from 22 F187 after 1A 9B was refused');
      final comfort = found['46']!;
      expect(comfort.dtcs.single.code, '01504');
      expect(comfort.dtcs.single.kwp, isTrue);
      expect(comfort.dtcs.single.statusText, 'Stored, not present now · status 0x23');
      expect(comfort.dtcs.single.failureType, 'Fault type 3');
      final engine = found['01']!;
      expect(engine.partNumber, '06J906027DN');
      expect(engine.systemName, 'MED17.5.2');
      expect(engine.codingHex, '0100250A2D07600000');
      expect(engine.dtcs.map((d) => d.code), ['P0171', 'P0420']);
      expect(found['03']!.dtcs.single.code, 'U0100');
      expect(found['19']!.codingHex, isNull);

      // Header restored: normal Mode 01 polling still answers.
      final r = await client.readPids([pidById[0x0C]!]);
      expect(r[0x0C], isNotNull);
      await client.disconnect();
    });
  });
}
