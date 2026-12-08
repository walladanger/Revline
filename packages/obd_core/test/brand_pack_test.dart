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
  });
}
