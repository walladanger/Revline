import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('pack UDS profile', () {
    test('modules, DTC chain, ident DIDs and live DIDs parse from a pack', () {
      final p = DataPack.parse(jsonEncode({
        'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'x', 'make': 'Example', 'version': '1'},
        'modules': [
          ['J623', 'Engine', '01', '7E0', '7E8', 'verified'],
          ['J217', 'Transmission', '02', '7E1', null, 'guess'],
          ['J104', 'ABS', '03', '713', '77D', 'verified'],
          ['J533', 'Gateway', '19', '710', '77A', 'verified'],
        ],
        'uds': {
          'dtc_read_chain': ['1902AF', '1800FF00'],
          'ident_dids': ['F190', 'F187', 'F189'],
          'live': [
            ['F40D', 'Coolant temperature', '°C', 1, 1, -40],
            {'did': 'F40E', 'name': 'Oil temperature', 'unit': '°C', 'bytes': 1, 'offset': -40},
          ],
        },
      }));

      final u = p.uds!;
      expect(u.isEmpty, isFalse);
      expect(u.targets.map((t) => t.txHex), ['7E0', '7E1', '713', '710']);
      expect(u.targets[1].rxHex, '7E9', reason: 'rx defaults to tx + 8');
      expect(u.targets[2].rxHex, '77D');
      expect(u.dtcChain, ['1902AF', '1800FF00']);
      expect(u.identDids, [0xF190, 0xF187, 0xF189]);
      expect(u.livePids.first.decode([0x75]), 77);
      expect(u.livePids.last.decode([0x50]), 40);
      expect(u.livePids.first.decode(const []), isNull);
    });

    test('scan options use pack values and keep the generic defaults elsewhere', () {
      const u = UdsProfile(
        targets: [GenericUdsTarget(0x7E0, 0x7E8, 'Engine')],
        dtcChain: ['1902AF'],
      );
      final o = u.scanOptions(presenceTimeout: const Duration(milliseconds: 10));
      expect(o.targets.single.name, 'Engine');
      expect(o.dtcChain, ['1902AF']);
      expect(o.identDids, contains(0xF190), reason: 'defaults fill the gap');
      expect(o.presenceTimeout, const Duration(milliseconds: 10));
    });

    test('a pack with neither modules nor uds has no profile', () {
      final p = DataPack.parse(jsonEncode({
        'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'y', 'make': 'Example', 'version': '1'},
        'dtc': [
          ['P0171', 'Lean'],
        ],
      }));
      expect(p.uds, isNull);
    });

    test('a real scan seeds a pack profile and it round-trips through JSON', () async {
      final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
      await client.connect();
      final scan = await scanGenericUdsModules(
        client.session,
        options: const GenericScanOptions(
          presenceTimeout: Duration(milliseconds: 100),
          identTimeout: Duration(milliseconds: 150),
          dtcTimeout: Duration(milliseconds: 200),
        ),
      );
      final prof = UdsProfile.fromScan(scan)!;
      expect(prof.targets.map((t) => t.txHex), ['7E0', '7E1']);
      expect(prof.identDids, containsAll([0xF187, 0xF189, 0xF197]));
      expect(prof.identDids, isNot(contains(0xF190)), reason: 'the demo modules have no VIN');

      final back = UdsProfile.parse(prof.toJson())!;
      expect(back.targets.map((t) => '${t.txHex}>${t.rxHex}'), ['7E0>7E8', '7E1>7E9']);
      expect(back.identDids, prof.identDids);
      await client.disconnect();
    });

    test('live PIDs with a models list only apply to that VIN model code', () {
      final p = DataPack.parse(jsonEncode({
        'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'x', 'make': 'Example', 'version': '1'},
        'uds': {
          'live': [
            {'did': '1626', 'name': 'Radiator output coolant T', 'unit': 'celsius', 'bytes': 2, 'scale': 0.1, 'offset': -273.1, 'models': ['AN']},
            {'did': 'F190', 'name': 'Generic signal', 'unit': ''},
          ],
        },
      }));

      final u = p.uds!;
      const ccVin = 'WVWBN7AN7EE512345';
      const otherVin = 'WAULFAFR4EA054648';
      final cc = u.livePidsFor(ccVin);
      final other = u.livePidsFor(otherVin);

      expect(cc.map((e) => e.name), containsAll(['Radiator output coolant T', 'Generic signal']));
      expect(other.map((e) => e.name), ['Generic signal'], reason: 'CC-only signal stays off another VW-group car');

      final ccOnly = u.livePids.firstWhere((e) => e.name == 'Radiator output coolant T');
      expect(ccOnly.appliesToVin(ccVin), isTrue);
      expect(ccOnly.appliesToVin(otherVin), isFalse);
      expect(ccOnly.appliesToVin(null), isFalse);
      expect(ccOnly.models, ['AN']);
    });

    test('BrandLivePid.toJson round-trips including models', () {
      const p = BrandLivePid(
        did: 0x1626,
        name: 'Radiator output coolant T',
        unit: 'celsius',
        bytes: 2,
        scale: 0.1,
        offset: -273.1,
        models: ['AN'],
      );
      final back = BrandLivePid.parse(p.toJson())!;
      expect(back.did, p.did);
      expect(back.models, ['AN']);
      expect(back.decode([0x0B, 0xB8]), closeTo(p.decode([0x0B, 0xB8])!, 0.0001));
    });

    test('absent modules and K-line results are left out of a seeded profile', () {
      final prof = UdsProfile.fromScan([
        ModuleResult(UdsModule('01', 'Engine', 0x7E0, 0x7E8))
          ..present = true
          ..partNumber = 'X',
        ModuleResult(UdsModule('02', 'Absent', 0x7E1, 0x7E9)),
        ModuleResult(UdsModule('17', 'Cluster', 0, 0))
          ..present = true
          ..partNumber = 'Y',
      ])!;
      expect(prof.targets.map((t) => t.txHex), ['7E0']);
      expect(prof.identDids, [0xF187]);
    });
  });
}
