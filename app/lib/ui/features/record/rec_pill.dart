import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../connect/connection_details.dart' show elapsedText;

/// A slow red glow around a pill-shaped [child] while [on] (recording).
///
/// One pulse every [period], eased in and out. Driven by a [fps] timer, not a
/// vsync ticker: a recording on a page that is otherwise still only redraws
/// the screen (and the see-through bars' blur) [fps] times a second. With the
/// system's "remove animations" on, the glow stays steady.
class RecGlow extends StatefulWidget {
  const RecGlow({super.key, required this.on, required this.child, this.color});
  final bool on;
  final Widget child;

  /// Defaults to the preset's danger red.
  final Color? color;

  static const period = Duration(seconds: 2);
  static const fps = 20;

  /// Warwick's pick: strength 3 of 5. Blur 5 → 13 px, spread 0 → 2 px,
  /// opacity 0.23 → 0.58, for [x] from 0 (dim) to 1 (bright).
  static (double blur, double spread, double opacity) levelAt(double x) {
    final k = x.clamp(0.0, 1.0);
    return (5 + 8 * k, 2 * k, 0.23 + 0.35 * k);
  }

  /// Glow level 0..1 at [t] since the pulse started: up for half a period,
  /// down for the other half.
  static double phaseAt(Duration t) {
    final p = period.inMicroseconds;
    final us = t.inMicroseconds % p;
    final half = p / 2;
    final lin = us < half ? us / half : 2 - us / half;
    return Curves.easeInOut.transform(lin.clamp(0.0, 1.0));
  }

  /// Level used when animations are off.
  static const steady = 0.5;

  /// Screenshots: hold the glow at this level instead of pulsing.
  @visibleForTesting
  static double? debugPhase;

  @override
  State<RecGlow> createState() => _RecGlowState();
}

class _RecGlowState extends State<RecGlow> {
  final _phase = ValueNotifier<double>(0);
  final _clock = Stopwatch();
  Timer? _timer;

  void _sync() {
    final fixed = RecGlow.debugPhase;
    final animate = fixed == null && widget.on && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (animate && _timer == null) {
      _clock
        ..reset()
        ..start();
      _phase.value = 0;
      _timer = Timer.periodic(Duration(milliseconds: 1000 ~/ RecGlow.fps), (_) {
        _phase.value = RecGlow.phaseAt(_clock.elapsed);
      });
    } else if (!animate) {
      _timer?.cancel();
      _timer = null;
      _clock.stop();
      _phase.value = fixed ?? RecGlow.steady;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(RecGlow old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.on) return widget.child;
    final c = widget.color ?? context.rev.danger;
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _phase,
        builder: (context, x, child) {
          final (blur, spread, opacity) = RecGlow.levelAt(x);
          return DecoratedBox(
            key: const ValueKey('rec-glow'),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              shadows: [BoxShadow(color: c.withValues(alpha: opacity), blurRadius: blur, spreadRadius: spread)],
            ),
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// The top bar's record button. Idle: outlined red "● REC". Recording: solid
/// red "■ m:ss" with the time so far and a slow glow; tap to stop.
class RecPill extends StatefulWidget {
  const RecPill({super.key, required this.v, required this.onStart, required this.onStop});
  final VehicleRepository v;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  State<RecPill> createState() => _RecPillState();
}

class _RecPillState extends State<RecPill> {
  Timer? _tick;
  String _shown = '';

  String _elapsed() {
    final start = widget.v.logStarted;
    return elapsedText(start == null ? Duration.zero : DateTime.now().difference(start));
  }

  void _sync() {
    if (widget.v.logging && _tick == null) {
      // A quarter-second check keeps the seconds in step without redrawing
      // more than once a second.
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted && _elapsed() != _shown) setState(() {});
      });
    } else if (!widget.v.logging) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _sync();
    final t = context.rev;
    final rec = widget.v.logging;
    final red = t.danger;
    final on = t.brightness == Brightness.dark ? t.bg : Colors.white;
    _shown = rec ? _elapsed() : '';
    final label = Text(
      rec ? _shown : 'REC',
      key: const ValueKey('rec-label'),
      style: TextStyle(
        color: rec ? on : red,
        fontWeight: FontWeight.w700,
        fontSize: 13,
        letterSpacing: rec ? 0.2 : 0.8,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final mark = Container(
      width: 9,
      height: 9,
      decoration: rec
          ? BoxDecoration(color: on, borderRadius: BorderRadius.circular(1.5))
          : BoxDecoration(color: red, shape: BoxShape.circle),
    );
    final pill = Material(
      color: rec ? red : red.withValues(alpha: 0.12),
      shape: StadiumBorder(side: BorderSide(color: red, width: 1.2)),
      child: InkWell(
        key: const ValueKey('rec-pill'),
        customBorder: const StadiumBorder(),
        onTap: rec ? widget.onStop : widget.onStart,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 5, 11, 5),
          child: Row(mainAxisSize: MainAxisSize.min, children: [mark, const SizedBox(width: 6), label]),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: rec ? 'Stop recording, $_shown recorded' : 'Start recording live data',
      excludeSemantics: true,
      child: Tooltip(
        message: rec ? 'Stop recording' : 'Record live data',
        child: RecGlow(on: rec, child: pill),
      ),
    );
  }
}
