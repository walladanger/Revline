import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// Everything a gauge needs to draw one reading, already in display units.
class GaugeData {
  const GaugeData({
    required this.label,
    required this.unit,
    required this.min,
    required this.max,
    this.value,
    this.text = '--',
    this.warn,
    this.lo,
    this.hi,
    this.decimals = 0,
    this.pidTag,
  });

  final String label;
  final String unit;
  final double min, max;
  final double? value;
  final String text;
  final double? warn;
  final double? lo, hi; // session min/max
  final int decimals;
  final String? pidTag;

  bool get hasValue => value != null;
  double get fraction => value == null ? 0 : ((value! - min) / (max - min)).clamp(0.0, 1.0);
  String fmt(double? v) => v == null ? '--' : v.toStringAsFixed(decimals);
}

/// Animates value changes so 5–10 Hz data looks smooth.
class _Animated extends StatelessWidget {
  const _Animated({required this.fraction, required this.builder});
  final double fraction;
  final Widget Function(double f) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: fraction),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (_, f, _) => builder(f),
      );
}

// ───────────────────────────── Arc ─────────────────────────────

class ArcGauge extends StatelessWidget {
  const ArcGauge(this.d, {super.key});
  final GaugeData d;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final warnFrac = d.warn == null ? null : ((d.warn! - d.min) / (d.max - d.min)).clamp(0.0, 1.0);
    final color = d.warn != null && (d.value ?? -1e9) >= d.warn! ? t.danger : t.accent;
    return AspectRatio(
      aspectRatio: 1.25,
      child: _Animated(
        fraction: d.fraction,
        builder: (f) => CustomPaint(
          painter: _ArcPainter(
            fraction: f,
            color: color,
            track: t.track,
            warnFrac: warnFrac,
            warnColor: t.mono ? t.muted : t.danger,
            glow: t.gaugeGlow,
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(d.text, style: t.number(40, color: d.hasValue ? t.text : t.muted)),
                  const SizedBox(height: 4),
                  Text(d.unit, style: TextStyle(color: t.muted, fontSize: 14)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.fraction, required this.color, required this.track, this.warnFrac, required this.warnColor, this.glow});
  final double fraction;
  final Color color, track, warnColor;
  final double? warnFrac;
  final GaugeGlow? glow;

  static const start = 150 * math.pi / 180;
  static const sweep = 240 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height * 1.15);
    final stroke = s * 0.075;
    final r = s / 2 - stroke;
    final c = Offset(size.width / 2, size.height / 2 + s * 0.06);
    final rect = Rect.fromCircle(center: c, radius: r);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, p..color = track);
    if (warnFrac != null) {
      canvas.drawArc(rect, start + sweep * warnFrac!, sweep * (1 - warnFrac!), false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 0.35
            ..color = warnColor.withValues(alpha: 0.55));
    }
    if (fraction > 0.002) {
      final g = glow;
      if (g != null) {
        final a = g.alphaAt(fraction);
        if (a > 0) {
          canvas.drawArc(rect, start, sweep * fraction, false,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = stroke * g.width
                ..strokeCap = StrokeCap.round
                ..color = color.withValues(alpha: a)
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, g.sigma));
        }
      }
      canvas.drawArc(rect, start, sweep * fraction, false, p..color = color);
    }
  }

  @override
  bool shouldRepaint(_ArcPainter o) =>
      o.fraction != fraction || o.color != color || o.track != track || o.glow != glow;
}

// ───────────────────────────── Needle ─────────────────────────────

class NeedleGauge extends StatelessWidget {
  const NeedleGauge(this.d, {super.key});
  final GaugeData d;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final warnFrac = d.warn == null ? 0.88 : ((d.warn! - d.min) / (d.max - d.min)).clamp(0.0, 1.0);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      AspectRatio(
        aspectRatio: 1.6,
        child: _Animated(
          fraction: d.fraction,
          builder: (f) => CustomPaint(
            painter: _NeedlePainter(f, t.muted, t.text, t.mono ? t.muted : t.danger, warnFrac, t.track, t.accent),
          ),
        ),
      ),
      const SizedBox(height: 4),
      Text(d.text, style: t.number(22, color: d.hasValue ? t.text : t.muted)),
    ]);
  }
}

class _NeedlePainter extends CustomPainter {
  _NeedlePainter(this.f, this.tick, this.needle, this.red, this.warnFrac, this.track, this.accent);
  final double f, warnFrac;
  final Color tick, needle, red, track, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width / 2, size.height * 0.95) * 0.92;
    final c = Offset(size.width / 2, size.height * 0.92);
    const start = math.pi * 1.05, sweep = math.pi * 0.9;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawArc(rect, start, sweep, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = track);
    canvas.drawArc(rect, start + sweep * warnFrac, sweep * (1 - warnFrac), false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = red);
    final tp = Paint()
      ..color = tick
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= 10; i++) {
      final a = start + sweep * i / 10;
      final len = i.isEven ? 0.13 : 0.07;
      canvas.drawLine(c + Offset(math.cos(a), math.sin(a)) * r * (1 - len), c + Offset(math.cos(a), math.sin(a)) * r * 0.98, tp);
    }
    final a = start + sweep * f;
    canvas.drawLine(c, c + Offset(math.cos(a), math.sin(a)) * r * 0.86,
        Paint()
          ..color = needle
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round);
    canvas.drawCircle(c, 5, Paint()..color = needle);
    canvas.drawCircle(c, 2.2, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_NeedlePainter o) => o.f != f || o.needle != needle;
}

// ───────────────────────────── Digital ─────────────────────────────

class DigitalGauge extends StatelessWidget {
  const DigitalGauge(this.d, {super.key});
  final GaugeData d;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final hot = d.warn != null && (d.value ?? -1e9) >= d.warn!;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 8),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Text(d.text, style: t.number(46, color: hot ? t.danger : (d.hasValue ? t.text : t.muted), weight: FontWeight.w700)),
          const SizedBox(width: 6),
          Text(d.unit, style: TextStyle(color: t.muted, fontSize: 15)),
        ]),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(t.radius * 0.4)),
        // Each half scales down independently so narrow phone cards never overflow.
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(t.label('Min: '), style: t.labelStyle.copyWith(fontSize: 11)),
                Text(d.fmt(d.lo), style: t.number(13, color: t.text)),
              ]),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(t.label('Max: '), style: t.labelStyle.copyWith(fontSize: 11)),
                Text(d.fmt(d.hi), style: t.number(13, color: t.text)),
              ]),
            ),
          ),
        ]),
      ),
    ]);
  }
}

// ───────────────────────────── Segmented bar ─────────────────────────────

class BarGauge extends StatelessWidget {
  const BarGauge(this.d, {super.key, this.segments = 18});
  final GaugeData d;
  final int segments;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 6),
      Center(child: Text(d.text, style: t.number(34, color: d.hasValue ? t.text : t.muted))),
      const SizedBox(height: 12),
      SizedBox(
        height: 22,
        child: _Animated(
          fraction: d.fraction,
          builder: (f) => CustomPaint(
            painter: SegmentPainter(
              fraction: f,
              segments: segments,
              on: t.accent,
              off: t.track,
              hot: t.danger,
              tintHotOff: !t.mono,
              hotFrom: d.warn == null ? 1.1 : ((d.warn! - d.min) / (d.max - d.min)),
              radius: t.radius > 12 ? 3 : 1.5,
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Text(d.fmt(d.min), style: t.number(11, color: t.muted)),
        const Spacer(),
        Text(d.fmt(d.max), style: t.number(11, color: t.muted)),
      ]),
    ]);
  }
}

class SegmentPainter extends CustomPainter {
  SegmentPainter({
    required this.fraction,
    required this.segments,
    required this.on,
    required this.off,
    required this.hot,
    required this.hotFrom,
    this.tintHotOff = true,
    this.radius = 2,
    this.vertical = false,
    this.gap = 0.28,
    this.glow,
  });

  final double fraction, hotFrom, radius, gap;

  /// Soft glow behind the lit cells (the rpm bar in presets that want it).
  final GaugeGlow? glow;
  final int segments;
  final Color on, off, hot;

  /// Paint unlit redline cells faintly red (false = plain off colour).
  final bool tintHotOff;
  final bool vertical;

  @override
  void paint(Canvas canvas, Size size) {
    final len = vertical ? size.height : size.width;
    final cell = len / segments;
    final w = cell * (1 - gap);
    final lit = (fraction * segments).round();
    Rect cellRect(int i) => vertical
        ? Rect.fromLTWH(0, size.height - (i + 1) * cell + (cell - w) / 2, size.width, w)
        : Rect.fromLTWH(i * cell + (cell - w) / 2, 0, w, size.height);
    final g = glow;
    if (g != null && lit > 0) {
      // under every lit cell first, so a glow never covers its neighbour
      final a = g.alphaAt(fraction);
      final grow = w * (g.width - 1) / 2;
      final blur = MaskFilter.blur(BlurStyle.normal, math.max(1.0, g.sigma * 0.6));
      for (var i = 0; i < lit && a > 0; i++) {
        final isHot = (i + 0.5) / segments >= hotFrom;
        canvas.drawRRect(RRect.fromRectAndRadius(cellRect(i).inflate(grow), Radius.circular(radius + grow)),
            Paint()
              ..color = (isHot ? hot : on).withValues(alpha: a)
              ..maskFilter = blur);
      }
    }
    for (var i = 0; i < segments; i++) {
      final isHot = (i + 0.5) / segments >= hotFrom;
      final c = i < lit ? (isHot ? hot : on) : (isHot && tintHotOff ? hot.withValues(alpha: 0.22) : off);
      canvas.drawRRect(RRect.fromRectAndRadius(cellRect(i), Radius.circular(radius)), Paint()..color = c);
    }
  }

  @override
  bool shouldRepaint(SegmentPainter o) => o.fraction != fraction || o.on != on || o.off != off || o.glow != glow;
}

/// Full-width RPM shift-light strip (Motorpedia style).
class RpmLedBar extends StatelessWidget {
  const RpmLedBar({super.key, required this.rpm, required this.redline, required this.maxRpm, required this.text, this.unit = 'rpm'});
  final double? rpm;
  final double redline, maxRpm;
  final String text, unit;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(text, style: t.number(30, color: rpm == null ? t.muted : t.text, weight: FontWeight.w700)),
        const SizedBox(width: 8),
        Text(t.label(unit), style: t.labelStyle),
      ]),
      const SizedBox(height: 10),
      SizedBox(
        height: 16,
        child: _Animated(
          fraction: rpm == null ? 0 : (rpm! / maxRpm).clamp(0, 1),
          builder: (f) => CustomPaint(
            size: Size.infinite,
            painter: SegmentPainter(
              fraction: f,
              segments: 40,
              on: t.accent,
              off: t.track,
              hot: t.danger,
              tintHotOff: !t.mono,
              hotFrom: redline / maxRpm,
              radius: 1.5,
              gap: 0.22,
              glow: t.gaugeGlow?.rpmBar == true ? t.gaugeGlow : null,
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Picks the right widget for a style.
Widget gaugeFor(GaugeStyle s, GaugeData d) => switch (s) {
      GaugeStyle.arc => ArcGauge(d),
      GaugeStyle.needle => NeedleGauge(d),
      GaugeStyle.digital => DigitalGauge(d),
      GaugeStyle.bar => BarGauge(d),
    };
