/// Data quality for recordings (PROD-040.18): how fresh each recorded value
/// is, and when a recording goes through a low-quality spell.
library;

import 'drive_session.dart';

/// What happened the last time a PID was asked for.
enum ReadOutcome { ok, timeout, noData }

/// The mark for one value: a failed last attempt wins, then age.
CellQuality cellQuality({DateTime? lastOk, ReadOutcome? last, required DateTime now, required Duration staleAfter}) {
  if (last == ReadOutcome.timeout) return CellQuality.timeout;
  if (last == ReadOutcome.noData) return CellQuality.noData;
  if (lastOk == null) return CellQuality.noData;
  return now.difference(lastOk) > staleAfter ? CellQuality.stale : CellQuality.fresh;
}

class QualityThresholds {
  const QualityThresholds({
    this.lowFresh = 0.80,
    this.recoverFresh = 0.90,
    this.lowTimeouts = 3,
    this.window = const Duration(seconds: 10),
  });

  /// A spell starts when the window's fresh share drops below this…
  final double lowFresh;

  /// …and ends once every row has been at least this fresh for a whole window.
  final double recoverFresh;

  /// Or a spell starts on this many timeouts inside the window.
  final int lowTimeouts;
  final Duration window;
}

sealed class QualityChange {
  const QualityChange(this.s);
  final double s;

  /// The event row written into the recording.
  String get event;
}

class QualityLow extends QualityChange {
  const QualityLow(super.s, this.staleCount, this.total, this.timeouts);

  /// Cells that weren't fresh in the row that started the spell.
  final int staleCount;
  final int total;

  /// Timeouts inside the window.
  final int timeouts;

  @override
  String get event => 'quality low: $staleCount of $total sensors stale, $timeouts timeouts in 10 s';
}

class QualityRecovered extends QualityChange {
  const QualityRecovered(super.s);

  @override
  String get event => 'quality recovered';
}

class _Row {
  _Row(this.s, this.fresh, this.total, this.timeouts);
  final double s;
  final int fresh, total, timeouts;
}

/// Feed it each recorded row; it says when a low-quality spell starts or ends
/// and keeps the numbers for the drive's [QualitySummary].
class QualityTracker {
  QualityTracker(this.thresholds);
  final QualityThresholds thresholds;

  final _window = <_Row>[];
  var _cells = 0, _freshCells = 0;
  final _bad = <int>[];
  bool _low = false;
  double? _spellStart, _goodSince, _lastS;
  var _spells = 0;
  double _lowSeconds = 0;

  bool get low => _low;

  QualityChange? add(double s, List<CellQuality> row, {int timeouts = 0}) {
    _lastS = s;
    final fresh = row.where((c) => c == CellQuality.fresh).length;
    _cells += row.length;
    _freshCells += fresh;
    while (_bad.length < row.length) {
      _bad.add(0);
    }
    for (var i = 0; i < row.length; i++) {
      if (row[i] != CellQuality.fresh) _bad[i]++;
    }
    final w = thresholds.window.inMicroseconds / 1e6;
    _window.add(_Row(s, fresh, row.length, timeouts));
    _window.removeWhere((r) => r.s <= s - w);
    final total = _window.fold<int>(0, (a, r) => a + r.total);
    final good = _window.fold<int>(0, (a, r) => a + r.fresh);
    final outs = _window.fold<int>(0, (a, r) => a + r.timeouts);
    final share = total == 0 ? 1.0 : good / total;

    if (!_low) {
      if (share < thresholds.lowFresh || outs >= thresholds.lowTimeouts) {
        _low = true;
        _spells++;
        _spellStart = s;
        _goodSince = null;
        return QualityLow(s, row.length - fresh, row.length, outs);
      }
      return null;
    }
    // A clear level under the warn level would end a spell only for the
    // next row to start another: clear at the higher of the two.
    final clear = thresholds.recoverFresh < thresholds.lowFresh ? thresholds.lowFresh : thresholds.recoverFresh;
    final rowOk = (row.isEmpty || fresh / row.length >= clear) && timeouts == 0;
    if (!rowOk) {
      _goodSince = null;
      return null;
    }
    _goodSince ??= s;
    if (s - _goodSince! >= w) {
      _low = false;
      _lowSeconds += s - _spellStart!;
      _spellStart = null;
      _goodSince = null;
      return QualityRecovered(s);
    }
    return null;
  }

  /// Channel labels with the most values that weren't fresh, worst first.
  List<String> worstChannels(List<String> labels, {int max = 3}) {
    final idx = [for (var i = 0; i < _bad.length && i < labels.length; i++) if (_bad[i] > 0) i]
      ..sort((a, b) => _bad[b].compareTo(_bad[a]));
    return [for (final i in idx.take(max)) labels[i]];
  }

  /// [keys] names the channels in row order.
  QualitySummary summary(List<String> keys) {
    final open = _low && _spellStart != null ? (_lastS ?? _spellStart!) - _spellStart! : 0.0;
    final worst = worstChannels(keys, max: 1);
    return QualitySummary(
      fresh: _cells == 0 ? 1.0 : _freshCells / _cells,
      lowSpells: _spells,
      lowSeconds: _lowSeconds + open,
      worst: worst.isEmpty ? null : worst.first,
    );
  }
}
