import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../core/tokens.dart';
import '../../shell.dart' show stopLogAndOffer;
import '../connect/connection_details.dart' show elapsedText;
import '../drives/quality_badge.dart' show qualityAmber;
import 'record_menu.dart';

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

/// The record button on every preset (PROD-040.47), efi2000-style split pill:
/// "● Record | ⌄". Tap records the default set; the chevron opens the quick
/// menu. Recording: "Stop · m:ss" with a slow red glow; amber "· low" while
/// the data quality is low. Greyed until an adapter is connected.
class RecordPill extends StatefulWidget {
  const RecordPill({super.key, required this.v, this.compact = false});
  final VehicleRepository v;

  /// Phone widths: a little tighter so "Stop · m:ss · low" fits.
  final bool compact;

  @override
  State<RecordPill> createState() => _RecordPillState();
}

class _RecordPillState extends State<RecordPill> {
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
    final v = widget.v;
    final t = context.rev;
    final enabled = v.isConnected || v.logging;
    final rec = v.logging;
    final low = rec && v.qualityLow;
    final hot = low ? qualityAmber : t.danger;
    final fg = !enabled ? t.muted : (rec ? hot : t.text);
    final bg = rec ? hot.withValues(alpha: 0.10) : t.surfaceHigh;
    _shown = rec ? _elapsed() : '';
    final text = rec ? 'Stop · $_shown${low ? ' · low' : ''}' : 'Record';
    final markers = context.select<SettingsRepository, bool>((s) => s.markers);
    final pill = Semantics(
      button: true,
      label: rec
          ? 'Stop recording, $_shown recorded${low ? ', data quality low' : ''}'
          : enabled
              ? 'Start recording live data'
              : 'Record, connect an adapter first',
      child: RecGlow(
        on: rec,
        color: hot,
        child: Material(
          color: bg,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Tooltip(
              message: rec ? 'Stop recording (${v.logRows} rows)' : 'Record ${context.read<SettingsRepository>().recordDefault.label.toLowerCase()}',
              child: InkWell(
                key: const ValueKey('rec-pill'),
                onTap: !enabled
                    ? null
                    : () => rec
                        ? stopLogAndOffer(context, v)
                        : startRecording(context, v, context.read<SettingsRepository>().recordDefault),
                child: Padding(
                  padding: widget.compact ? const EdgeInsets.fromLTRB(11, 9, 9, 9) : const EdgeInsets.fromLTRB(14, 9, 12, 9),
                  child: Row(children: [
                    Icon(Icons.circle, size: 11, color: rec ? hot : (enabled ? t.text.withValues(alpha: 0.75) : t.muted)),
                    SizedBox(width: widget.compact ? 6 : 8),
                    Text(
                      text,
                      key: const ValueKey('rec-label'),
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w500,
                        fontSize: widget.compact ? 13 : 14,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            Container(width: 1, height: 22, color: t.outline),
            InkWell(
              key: const ValueKey('rec-menu'),
              onTap: enabled && !rec ? () => showRecordMenu(context, v) : null,
              child: Tooltip(
                message: 'Recording options',
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: widget.compact ? 5 : 8, vertical: 8),
                  child: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: enabled && !rec ? fg : t.muted),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    if (!(rec && markers)) return pill;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      pill,
      IconButton(
        key: const ValueKey('rec-marker'),
        tooltip: 'Add marker ${v.markerCount + 1}',
        visualDensity: VisualDensity.compact,
        onPressed: v.addMarker,
        icon: Icon(Icons.flag_rounded, color: hot, size: 20),
      ),
    ]);
  }
}