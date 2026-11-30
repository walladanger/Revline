import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('PackScreen schema', () {
    test('round-trips a screen through JSON', () {
      const screen = PackScreen(
        id: 'measuring_blocks',
        cols: 2,
        rows: [
          PackRow([
            PackCell(
              PackBlock(
                kind: PackBlockKind.value,
                binding: PackBinding('pid', '010C'),
                style: 'arc',
                min: 0,
                max: 8000,
                warnAbove: 6500,
                redline: 7200,
                label: 'RPM',
              ),
            ),
            PackCell(
              PackBlock(
                kind: PackBlockKind.text,
                runs: [
                  PackTextRun(text: 'Engine speed '),
                  PackTextRun(binding: PackBinding('pid', '010C')),
                  PackTextRun(text: ' rpm'),
                ],
              ),
              colSpan: 1,
            ),
          ]),
        ],
      );

      final decoded = PackScreen.fromJson(
          jsonDecode(jsonEncode(screen.toJson())) as Map<String, dynamic>);

      expect(decoded.id, 'measuring_blocks');
      expect(decoded.cols, 2);
      expect(decoded.rows, hasLength(1));
      expect(decoded.rows.first.cells, hasLength(2));

      final gauge = decoded.rows.first.cells.first.block;
      expect(gauge.kind, PackBlockKind.value);
      expect(gauge.binding!.kind, 'pid');
      expect(gauge.binding!.ref, '010C');
      expect(gauge.min, 0);
      expect(gauge.max, 8000);

      final text = decoded.rows.first.cells.last.block;
      expect(text.kind, PackBlockKind.text);
      expect(text.runs, hasLength(3));
      expect(text.runs[1].binding!.ref, '010C');
    });

    test('parses every block kind', () {
      final j = jsonDecode('''
        {"id":"s","cols":3,"rows":[[
          {"block":{"kind":"value","binding":["pid","010C"],"style":"needle"},"colSpan":1},
          {"block":{"kind":"bar","binding":["pid","010D"]},"colSpan":1},
          {"block":{"kind":"button","label":"Oil reset","action":"oil_reset"},"colSpan":1}
        ]]}
      ''') as Map<String, dynamic>;
      final s = PackScreen.fromJson(j);
      final kinds = [for (final c in s.rows.first.cells) c.block.kind];
      expect(kinds, [PackBlockKind.value, PackBlockKind.bar, PackBlockKind.button]);
      expect(s.rows.first.cells.last.block.action, 'oil_reset');
    });
  });
}
