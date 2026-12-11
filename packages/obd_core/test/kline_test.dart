import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// K-line (KKL 409.1 cable) against the simulated bus: 5-baud wake-up from
/// break timing, echo, KW1281 byte handshakes, KWP2000 frames.
void main() {
  late VirtualKLineClock clock;
  setUp(() => clock = VirtualKLineClock());

  Kw1281SimModule cluster({int baud = 10400}) => Kw1281SimModule(
        0x17,
        baud: baud,
        identText: '1J0920905N  KOMBI+WEGFAHRSP VDO V01 ',
        faults: const [(1314, 0x23), (667, 0xA3)],
        groups: const {
          1: [0x07, 0x00, 0x00, 0x05, 0xC8, 0x8E],
        },
      );

  KwpKLineSimModule engine() => KwpKLineSimModule(0x01, handler: (r) {
        if (r.length == 2 && r[0] == 0x1A && r[1] == 0x9B) {
          return [
            0x5A, 0x9B, ...'06A906032HN '.codeUnits, ...'3940'.codeUnits, ...List.filled(10, 0), //
            ...'MOTRONIC ME7.5     '.padRight(20).codeUnits,
          ];
        }
        if (r.isNotEmpty && r[0] == 0x18) return const [0x58, 0x01, 0x01, 0x30, 0x60]; // P0130
        if (r.length == 1 && r[0] == 0x82) return const [0xC2];
        return null;
      });

  Future<(KLinePort, KLineSimLink)> port(List<KLineSimModule> modules) async {
    final link = KLineSimLink(clock, modules);
    final p = KLinePort(link, clock: clock);
    await p.open();
    return (p, link);
  }

  test('5-baud address on the TX line: start, 7 bits LSB first, odd parity, stop, 200 ms each', () async {
    final (p, link) = await port([]);
    await p.fiveBaud(0x17); // 0010111: four ones → parity 1
    // line low (break) for 0 bits: start 0, 1 1 1 0 1 0 0, parity 1, stop 1
    final levels = [for (final e in link.breakLog) e.$2 ? 0 : 1];
    expect(levels, [0, 1, 1, 1, 0, 1, 0, 0, 1, 1]);
    expect(link.breakLog.map((e) => e.$1.inMilliseconds), [0, 200, 400, 600, 800, 1000, 1200, 1400, 1600, 1800]);
  });

  group('KW1281', () {
    test('wakes at 10400 baud with keywords 01 8A, identification, faults, group, end', () async {
      final m = cluster();
      final (p, _) = await port([m]);
      final init = (await p.wake(0x17))!;
      expect(init.isKw1281, isTrue);
      expect(init.baud, 10400);
      final s = Kw1281Session(p);
      await s.connect();
      expect(s.ident, hasLength(3));
      expect(s.partAndComponent.part, '1J0920905N');
      expect(s.partAndComponent.component, 'KOMBI+WEGFAHRSP VDO V01');
      final f = await s.readFaults();
      expect(f.map((x) => x.codeText), ['01314', '00667']);
      expect(f[1].intermittent, isTrue);
      expect(f[1].faultType, 0x23);
      expect(await s.readGroup(1), [(0x07, 0x00, 0x00), (0x05, 0xC8, 0x8E)]);
      await s.keepAlive();
      await s.end();
      expect(m.ended, isTrue);
      expect(m.received.map((b) => b[0]), containsAllInOrder([0x09, 0x09, 0x09, 0x07, 0x09, 0x29, 0x09, 0x09, 0x06]));
    });

    test('a module at 9600 baud: noise at 10400, found on the next speed', () async {
      final (p, _) = await port([cluster(baud: 9600)]);
      final init = (await p.wake(0x17))!;
      expect(init.baud, 9600);
      final s = Kw1281Session(p);
      await s.connect();
      expect(s.partAndComponent.part, '1J0920905N');
    });

    test('no faults: FF FF 88 means an empty list', () async {
      final m = Kw1281SimModule(0x56, identText: '1J0035186D  RADIO DE2    ');
      final (p, _) = await port([m]);
      await p.wake(0x56);
      final s = Kw1281Session(p);
      await s.connect();
      expect(await s.readFaults(), isEmpty);
    });
  });

  group('KWP2000 on K-line', () {
    test('5-baud wake-up (EF 8F, inverted address back), identification, faults, stop', () async {
      final m = engine();
      final (p, _) = await port([m]);
      final init = (await p.wake(0x01))!;
      expect(init.isKwp2000, isTrue);
      final s = KwpKLineSession(p, 0x01);
      final id = KwpIdent.parse(await s.request([0x1A, 0x9B]))!;
      expect(id.partNumber, '06A906032HN');
      expect(id.component, 'MOTRONIC ME7.5');
      final before = clock.now;
      final dtc = parseKwpDtcs(await s.request([0x18, 0x00, 0xFF, 0x00]), sae: true);
      expect(dtc.single.code, 'P0130');
      expect(clock.now - before, greaterThanOrEqualTo(const Duration(milliseconds: 55)), reason: 'P3 between requests');
      expect(kwpNegative(await s.request([0x3B, 0x01])), 0x11);
      await s.stop();
      expect(m.requests.last, [0x82]);
    });

    test('fast init: 25 ms low, 25 ms high, StartCommunication → C1 EF 8F', () async {
      final m = engine();
      final (p, link) = await port([m]);
      final init = await p.fastInit(0x01);
      expect(init, isNotNull);
      expect((init!.kb1, init.kb2), (0xEF, 0x8F));
      expect(init.isKwp2000, isTrue);
      expect(init.baud, 10400);
      expect(m.fastInitUsed, isTrue);
      final low = link.breakLog[1].$1 - link.breakLog[0].$1;
      expect(low, const Duration(milliseconds: 25));
    });

    test('fast init against a 5-baud-only module returns null instead of throwing', () async {
      final (p, link) = await port([cluster()]);
      expect(await p.fastInit(0x17), isNull);
      expect(link.breakLog, hasLength(2), reason: 'one 25 ms pulse, no address byte');
    });

    test('a module that ignores its 5-baud address in the header gets the address-less form, once', () async {
      final m = KwpKLineSimModule(0x01, headerTarget: 0x10, handler: (r) {
        if (r.length == 2 && r[0] == 0x1A) {
          return [0x5A, 0x9B, ...'06A906032HN '.codeUnits, ...'3940'.codeUnits, ...List.filled(10, 0), ...'ME7.5'.padRight(20).codeUnits];
        }
        if (r.isNotEmpty && r[0] == 0x18) return const [0x58, 0x00];
        return null;
      });
      final (p, _) = await port([m]);
      expect((await p.wake(0x01))!.isKwp2000, isTrue);
      final s = KwpKLineSession(p, 0x01);
      expect(KwpIdent.parse(await s.request([0x1A, 0x9B]))!.partNumber, '06A906032HN');
      expect(s.addressedHeader, isFalse);
      final sent = <int>[];
      p.onByte = (fromTester, b) => fromTester ? sent.add(b) : null;
      expect(parseKwpDtcs(await s.request([0x18, 0x00, 0xFF, 0x00]), sae: true), isEmpty);
      expect(sent, kwpKLineFrame(0x01, [0x18, 0x00, 0xFF, 0x00], addressed: false), reason: 'one address-less frame, no addressed try first');
      expect(m.requests, [[0x1A, 0x9B], [0x18, 0x00, 0xFF, 0x00]]);
    });

    test('a module that answers the addressed form keeps it', () async {
      final m = engine();
      final (p, _) = await port([m]);
      await p.wake(0x01);
      final s = KwpKLineSession(p, 0x01);
      await s.request([0x1A, 0x9B]);
      expect(s.addressedHeader, isTrue);
    });

    test('frames longer than 63 bytes carry a length byte', () {
      final f = kwpKLineFrame(0x01, List.filled(70, 0x11));
      expect(f.sublist(0, 4), [0x80, 0x01, 0xF1, 70]);
      expect(f, hasLength(4 + 70 + 1));
      expect(kwpKLineFrame(0x01, [0x1A, 0x9B], addressed: false), [0x02, 0x1A, 0x9B, 0xB7]);
      expect(kwpKLineFrame(0x01, List.filled(70, 0x11), addressed: false).sublist(0, 2), [0x00, 70]);
    });
  });

  test('nothing at the address: null after the address and W1', () async {
    final (p, _) = await port([cluster()]);
    final t0 = clock.now;
    expect(await p.wake(0x25), isNull);
    expect(clock.now - t0, lessThan(const Duration(seconds: 3)));
  });

  test('a cable that does not echo (an ELM327, not a KKL) is named as such', () async {
    final p = KLinePort(_SilentLink(), clock: clock);
    await p.open();
    await expectLater(p.send([0x75]), throwsA(isA<KLineException>().having((e) => e.message, 'message', contains('K-line (KKL) cable'))));
  });

  test('module scan: KW1281 cluster, KWP2000 engine, KW1281 radio at 9600, the rest absent', () async {
    final radio = Kw1281SimModule(0x56, baud: 9600, identText: '1J0035186D  RADIO DE2    ');
    final (p, _) = await port([cluster(), engine(), radio]);
    final seen = <int>[];
    final res = await scanKLineModules(p, onProgress: (d, t, r) => seen.add(d));
    expect(res.map((r) => r.module.address), klineScanAddresses());
    expect(seen.last, klineScanAddresses().length);
    final found = {for (final r in res.where((r) => r.present)) r.module.address: r};
    expect(found.keys, ['01', '17', '56']);
    expect(found['17']!.transport, 'K-line KW1281');
    expect(found['17']!.partNumber, '1J0920905N');
    expect(found['17']!.dtcs.map((d) => d.code), ['01314', '00667']);
    expect(found['17']!.dtcs[1].statusText, 'Intermittent · elaboration 0xA3');
    expect(found['17']!.dtcs[1].failureType, 'Fault type 35');
    expect(found['01']!.transport, 'K-line KWP2000');
    expect(found['01']!.partNumber, '06A906032HN');
    expect(found['01']!.dtcs.single.code, 'P0130');
    expect(found['56']!.channel, '0x56 at 9600 baud');
    // drive file round trip keeps the K-line facts
    final back = decodeModules(encodeModules(res));
    final c = back.firstWhere((r) => r.module.address == '17');
    expect([c.transport, c.channel, c.dtcs[1].kw1281, c.dtcs[1].statusText],
        ['K-line KW1281', '0x17 at 10400 baud', isTrue, 'Intermittent · elaboration 0xA3']);
  });

  test('scan reaches a fast-init-only module in well under a second', () async {
    final m = engine();
    final (p, _) = await port([m]);
    clock.now = Duration.zero;
    final res = await scanKLineModules(p, addresses: ['01']);
    expect(res.single.present, isTrue);
    expect(res.single.transport, 'K-line KWP2000');
    expect(res.single.channel, '0x01, fast init');
    expect(res.single.partNumber, '06A906032HN');
    expect(res.single.dtcs.single.code, 'P0130');
    expect(m.fastInitUsed, isTrue);
    expect(clock.now, lessThan(const Duration(seconds: 1)),
        reason: '33 addresses at ~0.5 s beats 33 at ~2.7 s, but the point is the 5-baud never ran');
  });

  test('fast init can be turned off for a 5-baud-only car', () async {
    final (p, link) = await port([engine()]);
    final res = await scanKLineModules(p, addresses: ['01'], fastInit: false);
    expect(res.single.present, isTrue);
    expect(res.single.channel, '0x01 at 10400 baud');
    // 5-baud wake: 300 ms idle + ten 200 ms bits.
    expect(link.breakLog.first.$1, greaterThanOrEqualTo(const Duration(milliseconds: 300)));
  });
}

/// A serial link where nothing comes back (no K-line echo).
class _SilentLink implements SerialLink {
  final _c = StreamController<Uint8List>.broadcast();
  bool _open = false;
  @override
  String get id => 'silent';
  @override
  bool get isOpen => _open;
  @override
  Stream<Uint8List> get incoming => _c.stream;
  @override
  Future<void> get closed => Completer<void>().future;
  @override
  Future<void> open(int baud) async => _open = true;
  @override
  Future<void> setBaud(int baud) async {}
  @override
  Future<void> write(Uint8List data) async {}
  @override
  Future<void> flushInput() async {}
  @override
  Future<void> setBreak(bool on) async {}
  @override
  Future<void> close() async => _open = false;
}
