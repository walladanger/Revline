import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/sim_dongle.dart';

/// Engine at [rpm], car at [kmh], [volts] at the OBD port (null: the car
/// does not answer PID 42), as Mode 01 data bytes.
Map<int, List<int>> car({int rpm = 0, int kmh = 0, double? volts = 12.6}) {
  final r = rpm * 4;
  final mv = volts == null ? null : (volts * 1000).round();
  return {
    0x0C: [r >> 8 & 0xFF, r & 0xFF],
    0x0D: [kmh],
    if (mv != null) 0x42: [mv >> 8 & 0xFF, mv & 0xFF],
  };
}

void main() {
  group('DongleSession link health', () {
    test('unanswered requests count up as consecutive timeouts; an answer resets them', () async {
      final sim = SimDongle();
      final s = DongleSession(sim, defaultTimeout: const Duration(milliseconds: 40));
      await sim.connect();
      s.attach();
      for (var i = 0; i < 3; i++) {
        await expectLater(s.sendRequest([0x01, 0x0C]), throwsA(isA<DongleTimeout>()));
      }
      expect(s.consecutiveTimeouts, 3, reason: 'the repository drops a silent dongle after 3');

      sim.respond = (req) => mode01(car(rpm: 800), req);
      expect(await s.sendRequest([0x01, 0x0C]), [0x41, 0x0C, 0x0C, 0x80]);
      expect(s.consecutiveTimeouts, 0);
      await s.dispose();
    });

    test('a request in flight fails at once when the session is closed', () async {
      final sim = SimDongle();
      final s = DongleSession(sim, defaultTimeout: const Duration(seconds: 30));
      await sim.connect();
      s.attach();
      final f = s.sendRequest([0x01, 0x0C]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final sw = Stopwatch()..start();
      await s.dispose();
      await expectLater(f, throwsA(isA<DongleException>()));
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('coding write is gated like a service function', () {
    Future<(DongleClient, SimDongle)> open(Map<int, List<int>> pids) async {
      final sim = SimDongle();
      sim.respond = (req) {
        if (req[0] == 0x01) return mode01(pids, req);
        if (req[0] == 0x2E) return [0x6E, req[1], req[2]];
        return [0x7F, req[0], 0x11];
      };
      final c = DongleClient(sim);
      await c.connect();
      return (c, sim);
    }

    bool wrote(SimDongle sim) => sim.requests.any((r) => r.isNotEmpty && r[0] == 0x2E);

    test('engine running: refused, nothing written', () async {
      final (c, sim) = await open(car(rpm: 800));
      await expectLater(
        c.writeLongCoding([0x01, 0x02, 0x03]),
        throwsA(isA<WriteRefused>().having((e) => e.failed.map((g) => g.label), 'failed', contains('Engine off'))),
      );
      expect(wrote(sim), isFalse);
      await c.disconnect();
    });

    test('car moving: refused, nothing written', () async {
      final (c, sim) = await open(car(kmh: 12));
      await expectLater(c.writeLongCoding([0x01]), throwsA(isA<WriteRefused>()));
      expect(wrote(sim), isFalse);
      await c.disconnect();
    });

    test('battery below 12.0 V: refused, nothing written', () async {
      final (c, sim) = await open(car(volts: 11.6));
      await expectLater(
        c.writeLongCoding([0x01]),
        throwsA(isA<WriteRefused>().having((e) => '$e', 'message', contains('Battery'))),
      );
      expect(wrote(sim), isFalse);
      await c.disconnect();
    });

    test('battery voltage unknown (no PID 42): refused, fails safe', () async {
      final (c, sim) = await open(car(volts: null));
      await expectLater(c.writeLongCoding([0x01]), throwsA(isA<WriteRefused>()));
      expect(wrote(sim), isFalse);
      await c.disconnect();
    });

    test('ignition on, engine off, stationary, battery OK: written to the module', () async {
      final (c, sim) = await open(car());
      expect(await c.writeLongCoding([0x01, 0x02, 0x03], tx: 0x714, rx: 0x77E), isTrue);
      final w = sim.requests.where((r) => r[0] == 0x2E).single;
      expect(w, [0x2E, 0x06, 0x00, 0x01, 0x02, 0x03]);
      // The gate readings came first, over OBD-II; the write over VAG ISO-TP.
      expect(sim.requests.indexOf(w), greaterThan(0));
      expect(sim.protocols.last, int.parse(DongleProtocol.isoTp.id, radix: 16));
      await c.disconnect();
    });

    test('reading coding is never gated', () async {
      final sim = SimDongle();
      sim.respond = (req) => req[0] == 0x22 ? [0x62, 0x06, 0x00, 0xAA, 0xBB] : null;
      final c = DongleClient(sim);
      await c.connect();
      expect(await c.readLongCoding(), [0xAA, 0xBB]);
      expect(sim.requests.where((r) => r[0] == 0x01), isEmpty);
      await c.disconnect();
    });
  });
}
