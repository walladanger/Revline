import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// A row of [total] cells with [fresh] fresh and the rest stale.
List<CellQuality> row(int fresh, int total) =>
    [for (var i = 0; i < total; i++) i < fresh ? CellQuality.fresh : CellQuality.stale];

void main() {
  group('cellQuality', () {
    final now = DateTime(2026, 12, 12, 9);
    const after = Duration(seconds: 2);
    test('fresh under stale-after, stale over it', () {
      expect(cellQuality(lastOk: now.subtract(const Duration(milliseconds: 1900)), last: ReadOutcome.ok, now: now, staleAfter: after),
          CellQuality.fresh);
      expect(cellQuality(lastOk: now.subtract(const Duration(milliseconds: 2100)), last: ReadOutcome.ok, now: now, staleAfter: after),
          CellQuality.stale);
    });
    test('a timeout wins over a recent ok read', () {
      expect(cellQuality(lastOk: now, last: ReadOutcome.timeout, now: now, staleAfter: after), CellQuality.timeout);
      expect(cellQuality(lastOk: now, last: ReadOutcome.noData, now: now, staleAfter: after), CellQuality.noData);
    });
    test('never read is no data', () {
      expect(cellQuality(now: now, staleAfter: after), CellQuality.noData);
    });
  });

  group('QualityTracker', () {
    test('spell starts below 80 % fresh over 10 s', () {
      final q = QualityTracker(const QualityThresholds());
      QualityChange? first;
      var later = 0;
      for (var s = 0; s < 15; s++) {
        final c = q.add(s.toDouble(), row(7, 10));
        if (c != null && first == null) {
          first = c;
        } else if (c != null) {
          later++;
        }
      }
      expect(first, isA<QualityLow>());
      final low = first! as QualityLow;
      expect(low.s, 0);
      expect(low.staleCount, 3);
      expect(low.total, 10);
      expect(later, 0);
      expect(q.low, isTrue);
      expect(low.event, 'quality low: 3 of 10 sensors stale, 0 timeouts in 10 s');
    });

    test('three timeouts in the window start a spell at 100 % fresh', () {
      final q = QualityTracker(const QualityThresholds());
      expect(q.add(0, row(10, 10), timeouts: 1), isNull);
      expect(q.add(1, row(10, 10), timeouts: 1), isNull);
      final c = q.add(2, row(10, 10), timeouts: 1);
      expect(c, isA<QualityLow>());
      expect((c! as QualityLow).timeouts, 3);
    });

    test('timeouts older than the window do not count', () {
      final q = QualityTracker(const QualityThresholds());
      q.add(0, row(10, 10), timeouts: 2);
      expect(q.add(11, row(10, 10), timeouts: 1), isNull);
    });

    test('recovers only after 10 s at 90 % or more', () {
      final q = QualityTracker(const QualityThresholds());
      q.add(0, row(0, 10));
      expect(q.low, isTrue);
      for (var s = 1; s <= 10; s++) {
        expect(q.add(s.toDouble(), row(10, 10)), isNull, reason: 'at $s s');
      }
      final c = q.add(11, row(10, 10));
      expect(c, isA<QualityRecovered>());
      expect(c!.event, 'quality recovered');
      expect(q.low, isFalse);
    });

    test('summary: fresh share, spells, seconds and worst channel', () {
      final q = QualityTracker(const QualityThresholds());
      q.add(0, [CellQuality.fresh, CellQuality.stale]);
      q.add(1, [CellQuality.fresh, CellQuality.timeout]);
      final sum = q.summary(['0x0C', '0x10']);
      expect(sum.fresh, .5);
      expect(sum.lowSpells, 1);
      expect(sum.lowSeconds, 1.0);
      expect(sum.worst, '0x10');
      expect(q.worstChannels(['RPM', 'MAF']), ['MAF']);
    });

    test('a clean drive has no spells and no worst', () {
      final q = QualityTracker(const QualityThresholds());
      for (var s = 0; s < 5; s++) {
        q.add(s.toDouble(), row(4, 4));
      }
      final sum = q.summary(['a', 'b', 'c', 'd']);
      expect(sum.fresh, 1.0);
      expect(sum.lowSpells, 0);
      expect(sum.worst, isNull);
    });
  });

  test('a clear level below the warn level does not re-warn every 10 s', () {
    final q = QualityTracker(const QualityThresholds(lowFresh: .90, recoverFresh: .85));
    var lows = 0;
    for (var s = 0; s < 60; s++) {
      final c = q.add(s.toDouble(), row(87, 100));
      if (c is QualityLow) lows++;
    }
    expect(lows, 1);
    expect(q.low, isTrue);
  });
}
