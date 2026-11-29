import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Frame cost of the see-through bars, measured on this device.
///
/// Flutter reports how long each frame took on the UI thread (build + layout)
/// and on the raster thread (turning the frame into GPU work and waiting for
/// the GPU when it falls behind). While the Live screen is showing — the
/// screen that redraws most — every frame is recorded into one of two buckets:
/// bars on or bars off. Settings shows both, so the owner can see what the
/// blur costs on their phone instead of a guess.
class FrameStats extends ChangeNotifier {
  FrameStats._();
  static final instance = FrameStats._();

  /// Frames are only recorded while this is true (the shell sets it for the
  /// Live screen).
  bool measuring = false;

  /// Which bucket new frames go into (the shell sets it from Settings).
  bool glassOn = true;

  final _on = _Bucket();
  final _off = _Bucket();
  bool _started = false;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void start() {
    if (_started) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!measuring) return;
    for (final f in timings) {
      record(build: f.buildDuration, raster: f.rasterDuration, total: f.totalSpan);
    }
  }

  /// Adds one frame to the current bucket. Public for tests.
  void record({required Duration build, required Duration raster, required Duration total}) {
    (glassOn ? _on : _off).add(build.inMicroseconds, raster.inMicroseconds, total.inMicroseconds);
    final now = DateTime.now();
    if (now.difference(_lastNotify) >= const Duration(seconds: 1)) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  FrameSummary? summary({required bool glass}) => (glass ? _on : _off).summary(budgetMs);

  void reset() {
    _on.clear();
    _off.clear();
    notifyListeners();
  }

  /// Time allowed per frame at the screen's refresh rate (8.3 ms at 120 Hz).
  double get budgetMs {
    final views = PlatformDispatcher.instance.views;
    final hz = views.isEmpty ? 60.0 : views.first.display.refreshRate;
    return 1000 / (hz > 0 ? hz : 60);
  }
}

class FrameSummary {
  const FrameSummary({
    required this.frames,
    required this.uiMs,
    required this.rasterMs,
    required this.rasterP90Ms,
    required this.slowPercent,
  });
  final int frames;
  final double uiMs;
  final double rasterMs;
  final double rasterP90Ms;

  /// Frames that took longer than the screen's frame budget end to end.
  final double slowPercent;
}

/// The last 1,200 frames (10–20 s of the Live screen).
class _Bucket {
  static const size = 1200;
  final _ui = <int>[], _raster = <int>[], _total = <int>[];

  void add(int ui, int raster, int total) {
    if (_ui.length == size) {
      _ui.removeAt(0);
      _raster.removeAt(0);
      _total.removeAt(0);
    }
    _ui.add(ui);
    _raster.add(raster);
    _total.add(total);
  }

  void clear() {
    _ui.clear();
    _raster.clear();
    _total.clear();
  }

  FrameSummary? summary(double budgetMs) {
    if (_ui.length < 30) return null; // half a second is not a measurement
    double avg(List<int> v) => v.reduce((a, b) => a + b) / v.length / 1000;
    final sorted = [..._raster]..sort();
    final slow = _total.where((us) => us / 1000 > budgetMs).length;
    return FrameSummary(
      frames: _ui.length,
      uiMs: avg(_ui),
      rasterMs: avg(_raster),
      rasterP90Ms: sorted[(sorted.length * 0.9).floor().clamp(0, sorted.length - 1)] / 1000,
      slowPercent: 100 * slow / _total.length,
    );
  }
}
