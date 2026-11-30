import 'dart:convert';
import 'dart:io';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// The tester side of TP2.0 ([Tp20Channel]) against the simulated modules,
/// which answer like the owner's cars did (iCarsoft traces → fixtures).
void main() {
  final engine = jsonDecode(utf8.decode(gzip.decode(File('test/fixtures/vag_tp20_cc_engine.json.gz').readAsBytesSync())))
      as Map<String, dynamic>;
  final sessions = (engine['sessions'] as List).cast<Map<String, dynamic>>();
  final scans = ((jsonDecode(File('test/fixtures/vag_tp20_modules.json').readAsStringSync()) as Map)['cars'] as List)
      .cast<Map<String, dynamic>>();
  final enginePairs = [
    for (final s in sessions)
      for (final e in (s['exchanges'] as List)) [e[1] as String, e[2] as String],
  ];

  Tp20SimEcu ccEngine({Tp20Replay? replay, int pendingReplies = 0, List<int> params = tp20DefaultParams}) => Tp20SimEcu(
        logical: 0x01,
        rxId: 0x740,
        paramsReply: params,
        pendingReplies: pendingReplies,
        handler: (replay ?? Tp20Replay.fromPairs(enginePairs)).call,
      );

  group('CC engine', () {
    test('opens like the car: tester sends on 0x740, listens on 0x300', () async {
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine()])), 0x01);
      expect(await ch.open(), isTrue);
      expect(ch.txId, 0x740);
      expect(ch.rxId, 0x300);
      expect(tp20Hex(ch.setupReply!), sessions.first['setup_reply']);
      expect(tp20Hex(ch.parametersReply!), 'A1 0F 8A FF 4A FF');
    });

    test('all 3,965 recorded exchanges come back byte for byte', () async {
      final replay = Tp20Replay.fromPairs(enginePairs);
      var n = 0;
      for (final s in sessions) {
        final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine(replay: replay)])), 0x01);
        expect(await ch.open(), isTrue);
        for (final e in (s['exchanges'] as List)) {
          expect(tp20Hex(await ch.request(tp20Bytes(e[1] as String))), e[2], reason: 'exchange $n');
          n++;
        }
        await ch.close(stopCommunication: false);
        expect(ch.isOpen, isFalse);
      }
      expect(n, 3965);
    });

    test('identification and fault memory decode', () async {
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine()])), 0x01);
      await ch.open();
      final id = KwpIdent.parse(await ch.request([0x1A, 0x9B]))!;
      expect(id.partNumber, '06J906027GP');
      expect(id.softwareVersion, '5696');
      expect(id.component, 'MED17.5.2 TFSI 2 06');
      final dtcs = parseKwpDtcs(await ch.request([0x18, 0x00, 0xFF, 0x00]), sae: true);
      expect(dtcs.single.code, 'P0299');
      expect(dtcs.single.statusText, 'Present · status 0x60');
      expect(kwpNegative(await ch.request([0x18, 0x02, 0xFF, 0x00])), 0x12);
    });

    test('a module that is not fitted: open() is false, nothing thrown', () async {
      expect(await Tp20Channel(SimCanPort(Tp20SimBus([ccEngine()])), 0x07).open(), isFalse);
    });

    test('a busy module: 7F 21 78 twice, then the answer', () async {
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine(pendingReplies: 3)])), 0x01);
      await ch.open();
      final r = await ch.request([0x1A, 0x9B]);
      expect(KwpIdent.parse(r)!.partNumber, '06J906027GP');
    });

    test('an answer split across two reads is fetched with a channel test', () async {
      // like an ELM327 whose timeout ends between two frames of the answer
      final ch = Tp20Channel(_SplitPort(SimCanPort(Tp20SimBus([ccEngine()])), keep: 3), 0x01);
      await ch.open();
      expect(KwpIdent.parse(await ch.request([0x1A, 0x9B]))!.partNumber, '06J906027GP');
    });

    test('a repeated frame (our ACK was late) is skipped and ACKed again', () async {
      final frames = <(bool, CanFrame)>[];
      final ch = Tp20Channel(_RepeatPort(SimCanPort(Tp20SimBus([ccEngine()]))), 0x01, onFrame: (t, f) => frames.add((t, f)));
      await ch.open();
      expect(KwpIdent.parse(await ch.request([0x1A, 0x9B]))!.partNumber, '06J906027GP');
      // the repeat arrives with the ACK's read; the next request skips it and ACKs it again
      expect(await ch.request([0x10, 0x89]), [0x50, 0x89]);
      expect(frames.where((e) => e.$1 && e.$2.data.length == 1 && e.$2.data[0] >> 4 == 0xB).length, 3,
          reason: 'an ACK per answer plus one for the repeat');
    });

    test('a frame out of sequence is an error, not a wrong answer', () async {
      final ch = Tp20Channel(_ScramblePort(SimCanPort(Tp20SimBus([ccEngine()]))), 0x01);
      await ch.open();
      await expectLater(ch.request([0x1A, 0x9B]), throwsA(isA<Tp20Exception>().having((e) => e.kind, 'kind', Tp20Error.sequence)));
    });

    test('after a quiet spell a channel test goes first', () async {
      final frames = <CanFrame>[];
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine()])), 0x01,
          keepAliveAfter: Duration.zero, onFrame: (t, f) => t ? frames.add(f) : null);
      await ch.open();
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await ch.request([0x10, 0x89]);
      expect(frames.map((f) => f.data[0]), contains(0xA3));
    });

    test('a module that went away: the channel test says closed', () async {
      final bus = Tp20SimBus([ccEngine()]);
      final ch = Tp20Channel(SimCanPort(bus), 0x01);
      await ch.open();
      bus.modules.clear();
      await expectLater(ch.keepAlive(), throwsA(isA<Tp20Exception>().having((e) => e.kind, 'kind', Tp20Error.closed)));
      expect(ch.isOpen, isFalse);
    });

    test('a long request with a small block size waits for the block ACK', () async {
      final ecu = Tp20SimEcu(logical: 0x19, rxId: 0x794, paramsReply: const [0xA1, 0x02, 0x8A, 0xFF, 0x4A, 0xFF],
          handler: (r) => [r[0] + 0x40, r.length]);
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ecu])), 0x19);
      await ch.open();
      final req = [0x31, for (var i = 1; i < 30; i++) i];
      expect(await ch.request(req), [0x71, 30]);
      expect(ecu.requests.single, req);
    });

    test('close sends 82 then A8; the module answers C2 and A8', () async {
      final frames = <(bool, CanFrame)>[];
      final ch = Tp20Channel(SimCanPort(Tp20SimBus([ccEngine()])), 0x01, onFrame: (t, f) => frames.add((t, f)));
      await ch.open();
      await ch.close();
      final tx = [for (final e in frames) if (e.$1) tp20Hex(e.$2.data)];
      expect(tx.sublist(tx.length - 3), ['10 00 01 82', 'B1', 'A8']); // 82, ACK of C2, disconnect
      expect(tp20Hex(frames.last.$2.data), 'A8');
    });
  });

  group('every TP2.0 module of both scans through the channel', () {
    for (final car in scans) {
      for (final m in (car['modules'] as List).cast<Map<String, dynamic>>()) {
        test('${car['car']} ${m['address']} ${m['name']}', () async {
          final logical = int.parse(m['logical'] as String, radix: 16);
          final setup = tp20Bytes(m['setup_reply'] as String);
          final pairs = ((m['pairs'] as List?) ?? const []).map((p) => (p as List).cast<String>()).toList();
          final ecu = Tp20SimEcu(
            logical: logical,
            rxId: setup[4] | (setup[5] & 0x07) << 8,
            paramsReply: tp20Bytes(m['params_reply'] as String),
            chainHandler: Tp20Replay.fromPairs(pairs).all,
          );
          final ch = Tp20Channel(SimCanPort(Tp20SimBus([ecu])), logical);
          expect(await ch.open(), isTrue);
          expect(ch.txId!.toRadixString(16).toUpperCase(), m['tester_tx']);
          final check = Tp20Replay.fromPairs(pairs);
          for (final p in pairs) {
            final want = check.all(tp20Bytes(p[0]))!;
            expect(tp20Hex(await ch.request(tp20Bytes(p[0]))), tp20Hex(want.first), reason: p[0]);
            expect(ch.lastReplies.map(tp20Hex).toList(), want.map(tp20Hex).toList(), reason: '${p[0]}: every message');
          }
          await ch.close();
        });
      }
    }
  });

  test('CC comfort module 46: 1A 9B answers with a chain of 47 messages, sub-modules included', () async {
    final m = (scans[1]['modules'] as List).cast<Map<String, dynamic>>().firstWhere((m) => m['address'] == '46');
    final setup = tp20Bytes(m['setup_reply'] as String);
    final pairs = (m['pairs'] as List).map((p) => (p as List).cast<String>());
    final ch = Tp20Channel(
        SimCanPort(Tp20SimBus([
          Tp20SimEcu(logical: 0x21, rxId: setup[4] | (setup[5] & 0x07) << 8, chainHandler: Tp20Replay.fromPairs(pairs).all),
        ])),
        0x21);
    expect(await ch.open(), isTrue);
    final first = await ch.request([0x1A, 0x9B]);
    expect(KwpIdent.parse(first)!.partNumber, '3AA959433C');
    expect(ch.lastReplies, hasLength(47));
    final subs = [for (final r in ch.lastReplies.skip(1)) KwpIdent.parse(r)].whereType<KwpIdent>().toList();
    expect(subs.first.partNumber, '1K0951605C');
    expect(subs.first.component, 'LIN BACKUP HORN H05');
    // the next request is not confused by the chain
    expect(await ch.request([0x82]), [0xC2]);
  });

  group('KWP2000 answers', () {
    test('VW five-digit codes from a non-engine module', () {
      final d = parseKwpDtcs(tp20Bytes('58 02 0A 37 69 0A 38 69'), sae: false);
      expect(d.map((x) => x.code), ['02615', '02616']);
      expect(d.first.symptom, 9);
      expect(d.first.statusText, 'Present · status 0x69');
      expect(parseKwpDtcs(tp20Bytes('58 00'), sae: false), isEmpty);
      expect(parseKwpDtcs(tp20Bytes('58'), sae: false), isEmpty);
      expect(parseKwpDtcs(tp20Bytes('7F 18 12'), sae: false), isEmpty);
    });

    test('identification of the A5 rear-view camera and the CC parking brake', () {
      final cam = KwpIdent.parse(tp20Bytes('5A 9B 38 54 30 39 30 37 34 34 31 43 20 20 30 30 34 30 03 0F 00 00 00 00 00 00 00 00 '
          '4A 37 37 32 5F 5F 52 65 61 72 76 69 65 77 20 20 20 20 20 20'))!;
      expect(cam.partNumber, '8T0907441C');
      expect(cam.softwareVersion, '0040');
      expect(cam.component, 'J772 Rearview');
      expect(KwpIdent.parse(tp20Bytes('7F 1A 11')), isNull);
    });
  });
}

/// Hands back only the first [keep] frames of an answer; the rest come with
/// the next exchange (an ELM327 timeout between two frames).
class _SplitPort implements CanPort {
  _SplitPort(this.inner, {required this.keep});
  final CanPort inner;
  final int keep;
  final _later = <CanFrame>[];
  bool _split = false;

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    final got = [..._later, ...await inner.exchange(frame, listenId: listenId, listenAny2xx: listenAny2xx)];
    _later.clear();
    if (!_split && got.length > keep + 1 && got.any((f) => f.data.length == 8)) {
      _split = true;
      _later.addAll(got.sublist(keep));
      return got.sublist(0, keep);
    }
    return got;
  }

  @override
  Future<void> release() => inner.release();
}

/// Repeats the module's last data frame once (as a module does when the
/// tester's ACK comes late).
class _RepeatPort implements CanPort {
  _RepeatPort(this.inner);
  final CanPort inner;
  bool _done = false;

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    final got = await inner.exchange(frame, listenId: listenId, listenAny2xx: listenAny2xx);
    if (!_done && frame.data.length == 1 && frame.data[0] >> 4 == 0xB) {
      _done = true;
      return [..._lastData!, ...got];
    }
    final data = got.where((f) => f.data.length > 1 && f.data[0] >> 4 == 0x1).toList();
    if (data.isNotEmpty) _lastData = [data.last];
    return got;
  }

  List<CanFrame>? _lastData;

  @override
  Future<void> release() => inner.release();
}

/// Swaps two frames of the first multi-frame answer.
class _ScramblePort implements CanPort {
  _ScramblePort(this.inner);
  final CanPort inner;
  bool _done = false;

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    final got = await inner.exchange(frame, listenId: listenId, listenAny2xx: listenAny2xx);
    final data = [for (var i = 0; i < got.length; i++) if (got[i].data.length == 8) i];
    if (!_done && data.length >= 3) {
      _done = true;
      final a = data[1], b = data[2];
      final t = got[a];
      got[a] = got[b];
      got[b] = t;
    }
    return got;
  }

  @override
  Future<void> release() => inner.release();
}
