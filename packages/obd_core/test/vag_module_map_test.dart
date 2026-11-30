import 'dart:convert';
import 'dart:io';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// The module tables against what really answered on the owner's two cars
/// (iCarsoft VCI traces → `tools/icarsoft_fixtures.py` → test/fixtures).
void main() {
  final map = jsonDecode(File('test/fixtures/vag_module_map.json').readAsStringSync()) as Map<String, dynamic>;
  final cars = (map['cars'] as List).cast<Map<String, dynamic>>();
  int hex(String s) => int.parse(s, radix: 16);

  test('fixture holds both cars', () {
    expect(cars.map((c) => c['car']), containsAll(['Audi A5 8T 2014 (US)', 'VW CC 2014 (US, PQ46)']));
    expect(cars.expand((c) => c['modules'] as List), hasLength(41));
  });

  for (final car in cars) {
    group(car['car'], () {
      for (final m in (car['modules'] as List).cast<Map<String, dynamic>>()) {
        final addr = m['address'] as String;
        if (m['protocol'] == 'uds') {
          test('$addr ${m['name']} is in the UDS scan list with the ids it answered on', () {
            final hit = vagUdsModules.where((u) => u.address == addr).toList();
            expect(hit, hasLength(1), reason: 'address $addr');
            expect(hit.single.tx, hex(m['tx'] as String));
            expect(hit.single.rx, hex(m['rx'] as String));
          });
        } else {
          test('$addr ${m['name']} is in the TP2.0 table at logical 0x${m['logical']}', () {
            final hit = vagTp20Modules.where((t) => t.address == addr).toList();
            expect(hit, hasLength(1), reason: 'address $addr');
            expect(hit.single.logical, hex(m['logical'] as String));
          });
        }
      }
    });
  }

  test('one entry per address in each table', () {
    final uds = vagUdsModules.map((m) => m.address).toList();
    final tp = vagTp20Modules.map((m) => m.address).toList();
    expect(uds.toSet(), hasLength(uds.length));
    expect(tp.toSet(), hasLength(tp.length));
    expect(tp.map((a) => vagTp20Modules.firstWhere((m) => m.address == a).logical).toSet(), hasLength(tp.length),
        reason: 'two VAG addresses on one TP2.0 logical address');
  });

  test('UDS answers come back on the request id + 0x6A (0x7E0 range: + 8)', () {
    for (final m in vagUdsModules) {
      expect(m.rx, m.tx >= 0x7E0 ? m.tx + 8 : m.tx + 0x6A, reason: m.address);
    }
  });

  test('a module can be UDS on one car and TP2.0 on the other', () {
    // 17: UDS 0x714 on the CC, TP2.0 0x07 on the A5. 53: UDS 0x752 on the A5, TP2.0 0x19 on the CC.
    for (final a in ['17', '53']) {
      expect(vagUdsModules.any((m) => m.address == a), isTrue);
      expect(vagTp20Modules.any((m) => m.address == a), isTrue);
    }
    expect(vagTp20Module('53')!.logical, 0x19);
    expect(vagTp20Module('17')!.logical, 0x07);
    expect(vagTp20Module('99'), isNull);
  });

  test('fixtures carry no real VIN', () {
    // A VW-group VIN: VAG WMI and a valid ISO 3779 check digit (both cars are US VINs).
    const wmis = ['WAU', 'WUA', 'WVW', 'WV1', 'WV2', '1VW', '3VW', 'TRU', 'WP0', 'WP1', 'TMB', 'VSS'];
    bool looksReal(String v) {
      if (!wmis.any(v.startsWith)) return false;
      const map = '0123456789.ABCDEFGH..JKLMN.P.R..STUVWXYZ';
      const weight = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2];
      int val(String c) {
        final i = map.indexOf(c);
        if (i < 10) return i;
        return const {'A': 1, 'B': 2, 'C': 3, 'D': 4, 'E': 5, 'F': 6, 'G': 7, 'H': 8, 'J': 1, 'K': 2, 'L': 3, 'M': 4, 'N': 5,
                'P': 7, 'R': 9, 'S': 2, 'T': 3, 'U': 4, 'V': 5, 'W': 6, 'X': 7, 'Y': 8, 'Z': 9}[c] ??
            0;
      }

      var sum = 0;
      for (var i = 0; i < 17; i++) {
        sum += val(v[i]) * weight[i];
      }
      final check = sum % 11 == 10 ? 'X' : '${sum % 11}';
      return v[8] == check;
    }

    final vinLike = RegExp(r'[A-HJ-NPR-Z0-9]{17}');
    for (final f in Directory('test/fixtures').listSync().whereType<File>()) {
      final bytes = f.path.endsWith('.gz') ? gzip.decode(f.readAsBytesSync()) : f.readAsBytesSync();
      final text = latin1.decode(bytes);
      // VINs inside replies are hex ("57 41 55 …"); turn every hex run back into text too.
      final fromHex = RegExp(r'(?:[0-9A-F]{2} )+[0-9A-F]{2}').allMatches(text).map((m) => latin1.decode([
            for (final b in m[0]!.split(' ')) int.parse(b, radix: 16)
          ]));
      for (final s in [text, ...fromHex]) {
        for (final v in vinLike.allMatches(s).map((m) => m[0]!)) {
          expect(looksReal(v), isFalse, reason: '${f.path}: $v');
        }
      }
    }
    // The checker itself: catches a real-looking VW VIN, ignores ODX names.
    expect(looksReal('3VWAB7AJ0EM000001'), isTrue); // made-up, valid check digit
    expect(looksReal('ECM20TFS0118K5907'), isFalse);
  });
}
