import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Payload bytes after the `62 DID` echo, from a hex string.
List<int> _b(String hex) => [for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

BrandLivePid _row(Map<String, Object?> j) => BrandLivePid.parse({'did': '1234', 'name': 'x', ...j})!;

void main() {
  group('BrandLivePid bit-level decode (OBDb signal format)', () {
    // Vectors from OBDb test cases (Audi-A5, Volkswagen-Golf, Volkswagen-CC,
    // CC BY-SA 4.0): response payload after `62 DID` → expected value.
    test('signed byte with mul/div', () {
      final p = _row({'len': 8, 'signed': true, 'mul': 281, 'div': 100, 'min': -359.68, 'max': 356.87});
      expect(p.decode(_b('0B')), closeTo(30.91, 1e-9));
    });

    test('signed 16-bit with div', () {
      final p = _row({'len': 16, 'signed': true, 'div': 16, 'min': -2048, 'max': 2047.9375});
      expect(p.decode(_b('FFE5')), closeTo(-1.6875, 1e-9));
      final oil = _row({'len': 16, 'signed': true, 'div': 250, 'min': -131.072, 'max': 131.068});
      expect(oil.decode(_b('483C')), closeTo(73.968, 1e-9));
    });

    test('bit offset counts MSB-first from the first data byte', () {
      const data = '0101BFC90000';
      expect(_row({'bix': 6, 'len': 1, 'max': 1}).decode(_b(data)), 0);
      expect(_row({'bix': 7, 'len': 1, 'max': 1}).decode(_b(data)), 1);
      expect(_row({'bix': 8, 'len': 24, 'max': 16777215}).decode(_b(data)), 114633);
      expect(_row({'bix': 32, 'len': 16, 'div': 1000, 'max': 1}).decode(_b(data)), 0);
    });

    test('values are clamped to min/max when both are given', () {
      // -977 raw, but OBDb gives min 0 → reads 0 (matches the OBDb test case).
      final p = _row({'bix': 56, 'len': 16, 'signed': true, 'min': 0, 'max': 32767});
      expect(p.decode(_b('000000FFFFFFFFFC2FFFFE')), 0);
    });

    test('mul as a fraction (CC evaporator temperature)', () {
      final p = _row({'len': 8, 'signed': true, 'mul': 0.333, 'min': -42.624, 'max': 42.291, 'unit': '°C'});
      expect(p.decode(_b('23')), closeTo(11.655, 1e-9));
    });

    test('little-endian bytes (blsb)', () {
      final p = _row({'len': 16, 'lsbFirst': true, 'max': 65535});
      expect(p.decode(_b('3412')), 0x1234);
    });

    test('too short a payload decodes to null', () {
      expect(_row({'bix': 8, 'len': 16, 'max': 65535}).decode(_b('0102')), isNull);
    });

    test('enumerations decode to text', () {
      final p = _row({
        'len': 2,
        'max': 3,
        'map': {'0': 'Off', '1': 'Standby', '2': 'Active'},
      });
      expect(p.isEnum, isTrue);
      expect(p.decodeText(_b('80')), 'Active');
      expect(p.decodeText(_b('C0')), isNull, reason: 'unmapped raw value');
    });

    test('legacy rows keep byte/scale/offset behaviour', () {
      final p = BrandLivePid.parse(['F40D', 'Coolant', '°C', 1, 1, -40])!;
      expect(p.decode([0x75]), 77);
      final wide = BrandLivePid.parse({'did': '2203', 'name': 'Oil service', 'bytes': 2, 'scale': 10})!;
      expect(wide.decode([0x01, 0x02]), 2580);
    });

    test('verified Golf 7 DIDs from the owner-supplied references', () {
      final oil = _row({'len': 16, 'add': -273.1, 'div': 10, 'min': -273.1, 'max': 6280.4});
      expect(oil.decode(_b('0E2F')), closeTo(90.0, 1e-9));
      final dsg = _row({'len': 8, 'max': 255});
      expect(dsg.decode(_b('5A')), 90);
    });
  });

  group('pack row fields', () {
    test('per-ECU addressing, session, group, years round-trip through toJson', () {
      final p = DataPack.parse(jsonEncode({
        'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'vag', 'make': 'VAG', 'version': '1'},
        'uds': {
          'live': [
            {
              'id': 'A5_OIL_T',
              'did': '11BE',
              'name': 'Engine oil temperature',
              'unit': '°C',
              'tx': '7E0',
              'session': '03',
              'group': 'Engine',
              'len': 16,
              'div': 10,
              'add': -273.1,
              'min': -273.1,
              'max': 6280.4,
              'years': [2008, 2016],
            },
            {'did': '2612', 'name': 'Evaporator temperature', 'tx': '746', 'rx': '7B0', 'len': 8, 'signed': true, 'mul': 0.333},
          ],
        },
      }));
      final live = p.uds!.livePids;
      final oil = live.first;
      expect(oil.id, 'A5_OIL_T');
      expect(oil.tx, 0x7E0);
      expect(oil.rx, 0x7E8, reason: 'rx defaults to tx + 8');
      expect(oil.session, 0x03);
      expect(oil.group, 'Engine');
      expect(oil.appliesTo(2014), isTrue);
      expect(oil.appliesTo(2017), isFalse);
      expect(oil.appliesTo(null), isTrue, reason: 'unknown year: keep the row');
      expect(oil.appliesTo(2014, vin: 'WAUZZZ8T0EA000000'), isTrue, reason: 'no wmi: every car');

      final tagged = BrandLivePid.parse({'did': '11BE', 'name': 'x', 'wmi': ['WAU', 'TRU']})!;
      expect(tagged.appliesTo(2014, vin: 'WAUZZZ8T0EA000000'), isTrue);
      expect(tagged.appliesTo(2014, vin: 'wvwzzz3cze0000000'), isFalse, reason: 'CC VIN, A5-only row');
      expect(tagged.appliesTo(2014), isTrue, reason: 'unknown VIN: keep the row');
      expect(BrandLivePid.parse(tagged.toJson())!.wmi, ['WAU', 'TRU']);

      final a5 = BrandLivePid.parse({'did': '11BE', 'name': 'x', 'models': ['8T', '8F']})!;
      expect(a5.appliesTo(2014, vin: 'WAUZZZ8T0EA000000'), isTrue);
      expect(a5.appliesTo(2014, vin: 'WAUZZZ8K0EA000000'), isFalse, reason: 'A4 VIN, A5-only row');
      expect(BrandLivePid.parse(a5.toJson())!.models, ['8T', '8F']);

      final fallback = BrandLivePid.parse({'did': '1', 'name': 'f', 'wmi': ['WAU'], 'notModels': ['8T']})!;
      expect(fallback.appliesTo(2014, vin: 'WAUZZZ8T0EA000000'), isFalse, reason: 'the A5 has its own rows');
      expect(fallback.appliesTo(2014, vin: 'WAUZZZ8K0EA000000'), isTrue, reason: 'a model with no rows of its own');
      expect(fallback.appliesTo(2014, vin: 'WVWZZZ3CZEE000000'), isFalse, reason: 'Audi fallback, VW car');
      expect(BrandLivePid.parse(fallback.toJson())!.notModels, ['8T']);

      // OBDb {from: 2016, to: 2009}: outside the 2010–2015 gap.
      final gap = BrandLivePid.parse({'did': '1', 'name': 'g', 'years': [2016, 2009], 'yearGap': true})!;
      expect([2008, 2009, 2012, 2016, 2020].map(gap.appliesTo), [true, true, false, true, true]);
      final listed = BrandLivePid.parse({'did': '1', 'name': 'l', 'yearList': [2014]})!;
      expect([2013, 2014].map(listed.appliesTo), [false, true]);
      expect(BrandLivePid.parse(gap.toJson())!.appliesTo(2012), isFalse);
      expect(live.last.rx, 0x7B0);
      expect(live.last.session, isNull);

      final again = UdsProfile.parse(p.uds!.toJson())!.livePids;
      expect(again.first.id, 'A5_OIL_T');
      expect(again.first.tx, 0x7E0);
      expect(again.first.session, 0x03);
      expect(again.first.decode(_b('0E2F')), closeTo(90.0, 1e-9));
      expect(again.last.decode(_b('23')), closeTo(11.655, 1e-9));
    });
  });

  group('readBrandLive', () {
    late DemoTransport transport;
    late ObdClient client;

    setUp(() async {
      transport = DemoTransport(latency: const Duration(milliseconds: 1));
      client = ObdClient(transport);
      await client.connect();
    });

    tearDown(() => client.disconnect());

    test('reads per ECU, opens the extended session only where a row asks, and goes back', () async {
      final rows = [
        BrandLivePid.parse({'id': 'OIL_T', 'did': '11BE', 'name': 'Oil temperature', 'tx': '7E0', 'session': '03', 'len': 16, 'div': 10, 'add': -273.1})!,
        BrandLivePid.parse({'id': 'OIL_T_DEFAULT', 'did': '11BE', 'name': 'Oil temperature (default session)', 'tx': '7E0', 'len': 16})!,
        BrandLivePid.parse({'id': 'SERVICE', 'did': '2203', 'name': 'Oil service', 'tx': '714', 'rx': '77E', 'bytes': 2})!,
        BrandLivePid.parse({'id': 'GHOST', 'did': '2203', 'name': 'Nobody home', 'tx': '7E5', 'bytes': 2})!,
      ];

      final out = await readBrandLive(
        client.session,
        rows,
        timeout: const Duration(milliseconds: 200),
      );

      final by = {for (final r in out) r.pid.id: r};
      expect(by['OIL_T']!.value, closeTo(90.0, 1e-9));
      expect(by['OIL_T']!.ok, isTrue);
      expect(by['OIL_T_DEFAULT']!.value, isNull);
      expect(by['OIL_T_DEFAULT']!.nrc, 0x31, reason: 'requestOutOfRange outside the extended session');
      expect(by['SERVICE']!.value, isNotNull);
      expect(by['GHOST']!.ok, isFalse);
      expect(by['GHOST']!.error, isNotNull);

      expect(transport.elm.udsSession('7E0'), 1, reason: 'back in the default session afterwards');
      expect(out.map((r) => r.pid.id), ['OIL_T', 'OIL_T_DEFAULT', 'SERVICE', 'GHOST'], reason: 'results keep the caller order');
    });

    test('rows without tx use the fallback target', () async {
      final row = BrandLivePid.parse({'did': '2203', 'name': 'Oil service', 'bytes': 2})!;
      final out = await readBrandLive(
        client.session,
        [row],
        fallback: const GenericUdsTarget(0x714, 0x77E, 'Instruments'),
        timeout: const Duration(milliseconds: 200),
      );
      expect(out.single.ok, isTrue);
    });

    test('only ever uses session control (10 01/03) and read-by-identifier (22)', () async {
      expect(readBrandLiveServices, {0x10, 0x22});
    });
  });
}
