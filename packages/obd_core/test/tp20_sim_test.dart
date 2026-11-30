import 'dart:convert';
import 'dart:io';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/tp20_tester.dart';

/// The TP2.0 simulator against the owner's real traces (iCarsoft VCI DataLogs
/// → tools/icarsoft_fixtures.py → test/fixtures).
void main() {
  final engine = jsonDecode(utf8.decode(gzip.decode(File('test/fixtures/vag_tp20_cc_engine.json.gz').readAsBytesSync())))
      as Map<String, dynamic>;
  final sessions = (engine['sessions'] as List).cast<Map<String, dynamic>>();
  final scans = ((jsonDecode(File('test/fixtures/vag_tp20_modules.json').readAsStringSync()) as Map)['cars'] as List)
      .cast<Map<String, dynamic>>();

  List<List<String>> pairsOf(Iterable<Map<String, dynamic>> ss) => [
        for (final s in ss)
          for (final e in (s['exchanges'] as List)) [e[1] as String, e[2] as String],
      ];

  Tp20SimEcu ccEngine({int firstSeq = 0, Tp20Replay? replay}) => Tp20SimEcu(
        logical: 0x01,
        rxId: 0x740,
        firstSeq: firstSeq,
        handler: (replay ?? Tp20Replay.fromPairs(pairsOf(sessions))).call,
      );

  group('CC engine 06J906027GP (logical 0x01)', () {
    test('channel setup answers on 0x201 exactly as the car did', () {
      final t = Tp20TestTester(Tp20SimBus([ccEngine()]), 0x01);
      expect(t.open(), isTrue);
      for (final s in sessions) {
        expect(s['setup_reply_id'], '201');
        expect(tp20Hex(t.setupReply!), s['setup_reply']);
      }
      expect(t.txId, 0x740);
      expect(t.rxId, 0x300);
    });

    test('parameters and channel test answer A1 0F 8A FF 4A FF', () {
      final t = Tp20TestTester(Tp20SimBus([ccEngine()]), 0x01)..open();
      expect(tp20Hex(t.paramsReply!), sessions.first['params_reply']);
      expect(tp20Hex(t.channelTest()), 'A1 0F 8A FF 4A FF');
    });

    test('a module that is not fitted stays silent (0x07 on the CC)', () {
      final bus = Tp20SimBus([ccEngine()]);
      expect(Tp20TestTester(bus, 0x07).open(), isFalse);
      expect(bus.log.where((e) => !e.$1), isEmpty);
    });

    test('identification 1A 9B: 48 bytes in 8 frames, first frame op 2, last op 1', () {
      final bus = Tp20SimBus([ccEngine()]);
      final t = Tp20TestTester(bus, 0x01)..open();
      final want = sessions.first['exchanges'][0] as List;
      expect(want[1], '1A 9B');
      final got = t.request(tp20Bytes('1A 9B'))!;
      expect(tp20Hex(got), want[2]);
      expect(latin1.decode(got.sublist(2, 13)), '06J906027GP');
      expect(t.replyFrames.single, 8);
      // the module's data frames: on 0x300, op 0-3 (not the A1 parameters, not ACKs)
      final frames = [for (final e in bus.log) if (!e.$1 && e.$2.id == 0x300 && e.$2.data[0] >> 4 <= 3) e.$2];
      expect(tp20Hex(frames.first.data), '20 00 30 5A 9B 30 36 4A');
      expect(frames.first.data[0] >> 4, 0x2);
      expect(frames.last.data[0] >> 4, 0x1);
      expect(frames.every((f) => f.data.length <= 8), isTrue);
    });

    test('replays all 3,965 recorded exchanges byte for byte, with the ECU sequence numbers of the trace', () {
      var n = 0;
      final replay = Tp20Replay.fromPairs(pairsOf(sessions)); // one module across the three channels
      for (final s in sessions) {
        final first = (s['exchanges'] as List).first[3] as int;
        final t = Tp20TestTester(Tp20SimBus([ccEngine(firstSeq: first & 0x0F, replay: replay)]), 0x01);
        expect(t.open(), isTrue);
        for (final e in (s['exchanges'] as List)) {
          final got = t.request(tp20Bytes(e[1] as String));
          expect(tp20Hex(got!), e[2], reason: 'exchange $n: ${e[1]}');
          // same first-frame header byte (op + sequence number) as the real ECU sent
          expect(t.replyHeaders.last, e[3], reason: 'exchange $n header');
          n++;
        }
        expect(tp20Hex(t.close()), 'A8');
      }
      expect(n, 3965);
    });

    test('live data moves: group 01 plays back 923 recorded answers in order', () {
      final pairs = pairsOf(sessions).where((p) => p[0] == '21 01').toList();
      expect(pairs, hasLength(923));
      final t = Tp20TestTester(Tp20SimBus([ccEngine()]), 0x01)..open();
      final got = [for (var i = 0; i < pairs.length; i++) tp20Hex(t.request(tp20Bytes('21 01'))!)];
      expect(got, [for (final p in pairs) p[1]]);
      expect(got.toSet(), hasLength(772), reason: 'distinct answers while the engine ran');
      // after the recording runs out the last answer repeats
      expect(tp20Hex(t.request(tp20Bytes('21 01'))!), pairs.last[1]);
    });

    test('fault memory 18 00 FF 00: one stored code, P0299 turbo underboost', () {
      final t = Tp20TestTester(Tp20SimBus([ccEngine()]), 0x01)..open();
      final r = t.request(tp20Bytes('18 00 FF 00'))!;
      expect(tp20Hex(r), '58 01 02 99 60');
      expect(decodeDtcBytes(r[2], r[3]), 'P0299');
    });
  });

  group('TP2.0 rules', () {
    test('an unknown request gets 7F <sid> 11', () {
      final t = Tp20TestTester(Tp20SimBus([ccEngine()]), 0x01)..open();
      expect(tp20Hex(t.request([0x3B, 0x01, 0x02])!), '7F 3B 11');
    });

    test('a last frame with op 3 gets no ACK, op 1 does', () {
      final bus = Tp20SimBus([ccEngine()]);
      final t = Tp20TestTester(bus, 0x01)..open();
      final noAck = bus.send(CanFrame(0x740, [0x30, 0x00, 0x02, 0x10, 0x89]));
      expect(noAck.any((f) => f.data.length == 1 && f.data[0] >> 4 == 0xB), isFalse);
      expect(tp20Hex(noAck.single.data), startsWith('1'));
      final ack = bus.send(CanFrame(0x740, [0x11, 0x00, 0x02, 0x10, 0x89]));
      expect(tp20Hex(ack.first.data), 'B2');
      t.close();
    });

    test('a frame out of sequence is dropped without ACK or reply', () {
      final bus = Tp20SimBus([ccEngine()]);
      Tp20TestTester(bus, 0x01).open();
      expect(bus.send(CanFrame(0x740, [0x15, 0x00, 0x02, 0x1A, 0x9B])), isEmpty);
    });

    test('a request in several frames is put back together', () {
      final ecu = Tp20SimEcu(logical: 0x19, rxId: 0x794, handler: (r) => [r[0] + 0x40, r.length]);
      final t = Tp20TestTester(Tp20SimBus([ecu]), 0x19)..open();
      final req = List<int>.generate(20, (i) => i == 0 ? 0x31 : i);
      expect(t.request(req), [0x71, 20]);
      expect(ecu.requests.single, req);
    });

    test('a long reply stops after the tester block size and waits for the ACK', () {
      final long = List<int>.generate(200, (i) => i == 0 ? 0x5A : i & 0xFF);
      final ecu = Tp20SimEcu(logical: 0x20, rxId: 0x4C0, handler: (_) => long);
      final bus = Tp20SimBus([ecu]);
      final t = Tp20TestTester(bus, 0x20, blockSize: 0x0F)..open();
      final first = bus.send(CanFrame(0x4C0, [0x10, 0x00, 0x02, 0x1A, 0x9B]));
      final data = first.where((f) => f.data.length > 1).toList();
      expect(data, hasLength(15));
      expect(data.last.data[0] >> 4, 0x0, reason: 'frame 15 asks for an ACK');
      // the helper reassembles across the block boundary on its own
      final t2 = Tp20TestTester(Tp20SimBus([Tp20SimEcu(logical: 0x20, rxId: 0x4C0, handler: (_) => long)]), 0x20)..open();
      expect(t2.request(tp20Bytes('1A 9B')), long);
      expect(t2.replyFrames.single, 1 + ((200 - 5) / 7).ceil());
      t.close();
    });

    test('A8 closes the channel; later data is ignored until a new setup', () {
      final bus = Tp20SimBus([ccEngine()]);
      final t = Tp20TestTester(bus, 0x01)..open();
      expect(tp20Hex(t.close()), 'A8');
      expect(bus.send(CanFrame(0x740, [0x10, 0x00, 0x02, 0x1A, 0x9B])), isEmpty);
      expect(t.open(), isTrue);
      expect(t.request(tp20Bytes('10 89')), [0x50, 0x89]);
    });
  });

  group('every TP2.0 module in the two scans', () {
    for (final car in scans) {
      for (final m in (car['modules'] as List).cast<Map<String, dynamic>>()) {
        final logical = int.parse(m['logical'] as String, radix: 16);
        test('${car['car']} ${m['address']} ${m['name']} (0x${m['logical']})', () {
          final setup = tp20Bytes(m['setup_reply'] as String);
          final rxId = setup[4] | (setup[5] & 0x07) << 8;
          final pairs = ((m['pairs'] as List?) ?? const []).map((p) => (p as List).cast<String>());
          final ecu = Tp20SimEcu(
            logical: logical,
            rxId: rxId,
            paramsReply: tp20Bytes(m['params_reply'] as String),
            chainHandler: Tp20Replay.fromPairs(pairs).all,
          );
          final t = Tp20TestTester(Tp20SimBus([ecu]), logical);
          expect(t.open(), isTrue);
          expect(m['setup_reply_id'], (0x200 + logical).toRadixString(16).toUpperCase());
          expect(tp20Hex(t.setupReply!), m['setup_reply']);
          expect(t.txId!.toRadixString(16).toUpperCase(), m['tester_tx']);
          expect(tp20Hex(t.paramsReply!), m['params_reply']);
          final agreed = vagTp20Module(m['address'] as String);
          expect(agreed?.logical, logical, reason: 'module table');
          final replay = Tp20Replay.fromPairs(pairs);
          for (final p in pairs) {
            expect(tp20Hex(t.request(tp20Bytes(p[0]))!), tp20Hex(replay(tp20Bytes(p[0]))!), reason: p[0]);
          }
          expect(m.containsKey('pairs_omitted') || pairs.isNotEmpty, isTrue);
        });
      }
    }
  });
}
