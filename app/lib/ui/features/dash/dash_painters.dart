import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Values a dash needs, already in display units.
class DashValues {
  const DashValues({
    this.rpm,
    this.speed,
    this.coolant,
    this.boost,
    this.throttle,
    this.load,
    this.volts,
    this.iat,
    this.fuel,
    required this.speedUnit,
    required this.tempUnit,
    required this.boostUnit,
    required this.speedMax,
    required this.boostMin,
    required this.boostMax,
    required this.tempMin,
    required this.tempMax,
    required this.tempWarn,
  });

  final double? rpm, speed, coolant, boost, throttle, load, volts, iat, fuel;
  final String speedUnit, tempUnit, boostUnit;
  final double speedMax, boostMin, boostMax, tempMin, tempMax, tempWarn;

  static const rpmMax = 8000.0;
  static const redline = 6500.0;

  double get rpmF => ((rpm ?? 0) / rpmMax).clamp(0.0, 1.0);
  double get speedF => ((speed ?? 0) / speedMax).clamp(0.0, 1.0);
  double get tempF => (((coolant ?? tempMin) - tempMin) / (tempMax - tempMin)).clamp(0.0, 1.0);
  double get boostF => (((boost ?? boostMin) - boostMin) / (boostMax - boostMin)).clamp(0.0, 1.0);
  double get fuelF => ((fuel ?? 0) / 100).clamp(0.0, 1.0);
  double get voltF => (((volts ?? 11) - 11) / 4).clamp(0.0, 1.0);
  bool get hot => (coolant ?? -999) >= tempWarn;
  bool get lowVolt => volts != null && volts! < 11.8;

  String s(double? v, [int d = 0]) => v == null ? '--' : v.toStringAsFixed(d);
}

// ───────────────────────── drawing helpers ─────────────────────────

void _text(Canvas c, String s, Offset at, double size, Color color,
    {FontWeight w = FontWeight.w600, bool mono = false, double ls = 0, TextAlign align = TextAlign.center, String? family}) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        color: color,
        fontSize: size,
        fontWeight: w,
        letterSpacing: ls,
        fontFamily: family ?? (mono ? 'monospace' : null),
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout();
  final dx = switch (align) {
    TextAlign.left => 0.0,
    TextAlign.right => -tp.width,
    _ => -tp.width / 2,
  };
  tp.paint(c, at + Offset(dx, -tp.height / 2));
}

Offset _polar(Offset c, double r, double a) => c + Offset(math.cos(a), math.sin(a)) * r;

class _DialSpec {
  const _DialSpec({
    required this.start,
    required this.sweep,
    required this.majors,
    this.minors = 4,
    required this.label,
    this.redFrom,
    this.tick = Colors.white,
    this.labelColor = Colors.white,
    this.red = const Color(0xFFE53935),
    this.labelSize = 0.13,
    this.band,
  });
  final double start, sweep;
  final int majors, minors;
  final String Function(int i) label;
  final double? redFrom; // fraction
  final Color tick, labelColor, red;
  final double labelSize;
  final List<Color>? band; // gradient band along the scale (e.g. amber→red)
}

void _dial(Canvas c, Offset ctr, double r, _DialSpec d) {
  if (d.band != null) {
    final rect = Rect.fromCircle(center: ctr, radius: r * 0.93);
    final bandStart = d.redFrom == null ? 0.0 : d.redFrom! - 0.25;
    c.drawArc(
      rect,
      d.start + d.sweep * bandStart,
      d.sweep * (1 - bandStart),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.07
        ..shader = SweepGradient(
          startAngle: d.start + d.sweep * bandStart,
          endAngle: d.start + d.sweep,
          colors: d.band!,
          transform: const GradientRotation(0),
        ).createShader(rect),
    );
  } else if (d.redFrom != null) {
    c.drawArc(Rect.fromCircle(center: ctr, radius: r * 0.92), d.start + d.sweep * d.redFrom!, d.sweep * (1 - d.redFrom!), false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.06
          ..color = d.red);
  }
  final total = d.majors * d.minors;
  for (var i = 0; i <= total; i++) {
    final f = i / total;
    final a = d.start + d.sweep * f;
    final major = i % d.minors == 0;
    final inRed = d.redFrom != null && f >= d.redFrom! - 1e-6;
    c.drawLine(
      _polar(ctr, r * (major ? 0.80 : 0.86), a),
      _polar(ctr, r * 0.96, a),
      Paint()
        ..color = inRed && d.band == null ? d.red : d.tick
        ..strokeWidth = major ? r * 0.025 : r * 0.012
        ..strokeCap = StrokeCap.butt,
    );
    if (major) {
      _text(c, d.label(i ~/ d.minors), _polar(ctr, r * 0.64, a), r * d.labelSize, inRed ? d.red : d.labelColor, w: FontWeight.w700);
    }
  }
}

void _needle(Canvas c, Offset ctr, double r, double a, Color color, {double width = 0.035, double tail = 0.12, Color cap = const Color(0xFF111111)}) {
  final tip = _polar(ctr, r * 0.9, a);
  final back = _polar(ctr, -r * tail, a);
  final n = Offset(-math.sin(a), math.cos(a)) * r * width;
  final path = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(back.dx + n.dx, back.dy + n.dy)
    ..lineTo(back.dx - n.dx, back.dy - n.dy)
    ..close();
  c.drawShadow(path, Colors.black, 3, false);
  c.drawPath(path, Paint()..color = color);
  c.drawCircle(ctr, r * 0.09, Paint()..color = cap);
  c.drawCircle(ctr, r * 0.09, Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = r * 0.012
    ..color = Colors.white24);
}

void _ring(Canvas c, Offset ctr, double r, {Color face = const Color(0xFF0B0B0B), bool chrome = true}) {
  c.drawCircle(ctr, r, Paint()..color = face);
  if (chrome) {
    c.drawCircle(
      ctr,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.06
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE0E0E0), Color(0xFF5A5A5A), Color(0xFFBDBDBD), Color(0xFF3A3A3A)],
        ).createShader(Rect.fromCircle(center: ctr, radius: r)),
    );
  }
}

/// Seven-segment digits (for the LED/LCD skins).
void _seg(Canvas c, String s, Offset center, double h, Color on, {Color? off, double slant = 0.12}) {
  const map = {
    '0': 0x3F, '1': 0x06, '2': 0x5B, '3': 0x4F, '4': 0x66, '5': 0x6D,
    '6': 0x7D, '7': 0x07, '8': 0x7F, '9': 0x6F, '-': 0x40, ' ': 0x00,
  };
  final w = h * 0.55, t = h * 0.11, gap = h * 0.18;
  final totalW = s.length * w + (s.length - 1) * gap;
  var x = center.dx - totalW / 2;
  final top = center.dy - h / 2;
  for (final ch in s.split('')) {
    final m = map[ch] ?? 0;
    final segs = <Rect>[
      Rect.fromLTWH(x + t, top, w - 2 * t, t), // a
      Rect.fromLTWH(x + w - t, top + t, t, h / 2 - 1.5 * t), // b
      Rect.fromLTWH(x + w - t, top + h / 2 + t / 2, t, h / 2 - 1.5 * t), // c
      Rect.fromLTWH(x + t, top + h - t, w - 2 * t, t), // d
      Rect.fromLTWH(x, top + h / 2 + t / 2, t, h / 2 - 1.5 * t), // e
      Rect.fromLTWH(x, top + t, t, h / 2 - 1.5 * t), // f
      Rect.fromLTWH(x + t, top + h / 2 - t / 2, w - 2 * t, t), // g
    ];
    for (var i = 0; i < 7; i++) {
      final lit = m & (1 << i) != 0;
      if (!lit && off == null) continue;
      final r = segs[i];
      c.save();
      c.translate(r.center.dx, r.center.dy);
      c.transform(Matrix4.skewX(-slant).storage);
      c.translate(-r.center.dx, -r.center.dy);
      c.drawRRect(RRect.fromRectAndRadius(r.deflate(t * 0.08), Radius.circular(t * 0.4)), Paint()..color = lit ? on : off!);
      c.restore();
    }
    x += w + gap;
  }
}

void _ledColumn(Canvas c, Rect r, double f, int n, List<Color> colors, Color off) {
  final cell = r.height / n;
  final lit = (f * n).round();
  for (var i = 0; i < n; i++) {
    final frac = i / (n - 1);
    final col = frac < 0.6 ? colors[0] : (frac < 0.85 ? colors[1] : colors[2]);
    final rr = Rect.fromLTWH(r.left, r.bottom - (i + 1) * cell + cell * 0.18, r.width, cell * 0.64);
    c.drawRect(rr, Paint()..color = i < lit ? col : off);
  }
}

void _lamp(Canvas c, Offset at, double size, IconData icon, Color color) {
  final tp = TextPainter(
    text: TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontSize: size, fontFamily: icon.fontFamily, package: icon.fontPackage, color: color)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
}

// ───────────────────────── 1. GT ─────────────────────────

class GtPainter extends CustomPainter {
  GtPainter(this.v, this.blink);
  final DashValues v;
  final bool blink;

  @override
  void paint(Canvas c, Size s) {
    final h = s.height, w = s.width;
    final hood = RRect.fromRectAndRadius(Rect.fromLTWH(0, h * 0.04, w, h * 0.92), Radius.circular(h * 0.46));
    c.drawRRect(hood, Paint()
      ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF3A3A3A), Color(0xFF151515)])
          .createShader(hood.outerRect));
    // Left LCD panel with two mini arcs
    final lcd = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.28, w * 0.24, h * 0.46), Radius.circular(h * 0.03));
    c.drawRRect(lcd, Paint()..color = const Color(0xFFCBD4C2));
    c.drawRRect(lcd, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFF0E0E0E));
    const ink = Color(0xFF26302A);
    for (final (i, f, label, val, hot) in [
      (0, v.tempF, 'TEMP', v.s(v.coolant), v.hot),
      (1, v.boostF, 'BOOST', v.s(v.boost, 1), false),
    ]) {
      final ctr = Offset(lcd.left + lcd.width * (0.27 + 0.46 * i), lcd.top + lcd.height * 0.42);
      final r = lcd.width * 0.18;
      final rect = Rect.fromCircle(center: ctr, radius: r);
      c.drawArc(rect, math.pi * 0.8, math.pi * 1.4, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.12
        ..color = ink.withValues(alpha: 0.25));
      c.drawArc(rect, math.pi * 0.8, math.pi * 1.4 * f, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.12
        ..color = hot ? const Color(0xFFC62828) : ink);
      _text(c, label, ctr + Offset(0, r * 0.25), r * 0.28, ink, w: FontWeight.w800);
      _text(c, val, ctr + Offset(0, r * 1.35), r * 0.55, hot ? const Color(0xFFC62828) : ink, w: FontWeight.w800, mono: true);
    }
    _text(c, '${v.s(v.volts, 1)} V', Offset(lcd.left + lcd.width * 0.5, lcd.bottom - lcd.height * 0.1), lcd.height * 0.11, ink, w: FontWeight.w700, mono: true);

    // Centre tach: yellow face
    final tc = Offset(w * 0.5, h * 0.5);
    final tr = h * 0.44;
    _ring(c, tc, tr, face: const Color(0xFFF2C200));
    const start = math.pi * 0.72, sweep = math.pi * 1.56;
    _dial(c, tc, tr, _DialSpec(
      start: start,
      sweep: sweep,
      majors: 10,
      minors: 5,
      label: (i) => '$i',
      redFrom: 0.7,
      tick: const Color(0xFF111111),
      labelColor: const Color(0xFF111111),
      red: const Color(0xFFD32F2F),
      labelSize: 0.15,
    ));
    _text(c, 'x1000 rpm', tc + Offset(0, tr * 0.42), tr * 0.075, const Color(0xFF333333));
    final box = Rect.fromCenter(center: tc + Offset(0, tr * 0.62), width: tr * 0.5, height: tr * 0.2);
    c.drawRect(box, Paint()..color = const Color(0xFF111111));
    _text(c, v.s(v.speed), box.center, tr * 0.14, Colors.white, w: FontWeight.w700, mono: true);
    _needle(c, tc, tr, start + sweep * (v.rpm ?? 0) / 10000, const Color(0xFFD32F2F));

    // Right speedo: black
    final sc = Offset(w * 0.78, h * 0.53);
    final sr = h * 0.31;
    _ring(c, sc, sr);
    final step = v.speedMax / 8;
    _dial(c, sc, sr, _DialSpec(
      start: start,
      sweep: sweep,
      majors: 8,
      minors: 2,
      label: (i) => (i * step).round().toString(),
      labelSize: 0.13,
    ));
    _text(c, v.speedUnit, sc + Offset(0, sr * 0.45), sr * 0.1, Colors.white70);
    _needle(c, sc, sr, start + sweep * v.speedF, const Color(0xFFF5F5F5));

    // Warning lamps
    if (v.hot && blink) _lamp(c, Offset(w * 0.5, h * 0.09), h * 0.07, Icons.thermostat_rounded, const Color(0xFFE53935));
    if (v.lowVolt) _lamp(c, Offset(w * 0.56, h * 0.09), h * 0.07, Icons.battery_alert_rounded, const Color(0xFFE53935));
    _lamp(c, Offset(w * 0.44, h * 0.09), h * 0.06, Icons.arrow_upward_rounded,
        (v.rpm ?? 0) > 5500 ? const Color(0xFF43A047) : const Color(0xFF2E3B2F));
  }

  @override
  bool shouldRepaint(GtPainter o) => true;
}

// ───────────────────────── 2. Twin bar ─────────────────────────

class TwinBarPainter extends CustomPainter {
  TwinBarPainter(this.v);
  final DashValues v;

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final body = RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(h * 0.08));
    c.drawRRect(body, Paint()..color = const Color(0xFF141414));
    c.drawRRect(body.deflate(h * 0.03), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF2A2A2A));
    const lcdFace = Color(0xFFB9C4B4), ink = Color(0xFF1F2620);
    for (final (i, val, label) in [(0, v.s(v.boost, 1), v.boostUnit), (1, v.s(v.speed), v.speedUnit)]) {
      final r = Rect.fromLTWH(w * (0.3 + i * 0.22), h * 0.1, w * 0.18, h * 0.24);
      c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(h * 0.015)), Paint()..color = lcdFace);
      c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(h * 0.015)), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xFF555555));
      _seg(c, val.replaceAll('.', '').padLeft(3), r.center - Offset(r.width * 0.08, 0), r.height * 0.6, ink, off: ink.withValues(alpha: 0.08));
      _text(c, label, Offset(r.right - r.width * 0.1, r.bottom - r.height * 0.18), r.height * 0.16, ink, w: FontWeight.w800);
    }
    // Long tach bar
    final bar = Rect.fromLTWH(w * 0.08, h * 0.5, w * 0.84, h * 0.17);
    c.drawRect(bar, Paint()..color = const Color(0xFF242424));
    final fill = Rect.fromLTWH(bar.left, bar.top, bar.width * v.rpmF, bar.height);
    c.drawRect(fill, Paint()..color = const Color(0xFFF2F2F2));
    final redX = bar.left + bar.width * (DashValues.redline / DashValues.rpmMax);
    c.drawRect(Rect.fromLTRB(redX, bar.top, bar.right, bar.bottom),
        Paint()..color = const Color(0xFFE53935).withValues(alpha: v.rpmF > DashValues.redline / DashValues.rpmMax ? 1 : 0.35));
    for (var i = 0; i <= 8; i++) {
      final x = bar.left + bar.width * i / 8;
      c.drawLine(Offset(x, bar.bottom), Offset(x, bar.bottom + h * 0.05), Paint()
        ..color = Colors.white
        ..strokeWidth = 2);
      _text(c, '$i', Offset(x, bar.bottom + h * 0.1), h * 0.06, i >= 7 ? const Color(0xFFE53935) : Colors.white, w: FontWeight.w700);
      if (i < 8) {
        final xm = bar.left + bar.width * (i + 0.5) / 8;
        c.drawLine(Offset(xm, bar.bottom), Offset(xm, bar.bottom + h * 0.025), Paint()
          ..color = Colors.white54
          ..strokeWidth = 1.5);
      }
    }
    _text(c, 'x1000 rpm', Offset(bar.right - w * 0.05, bar.top - h * 0.05), h * 0.04, Colors.white54);
    // Boost bar
    final bb = Rect.fromLTWH(w * 0.08, h * 0.32, w * 0.16, h * 0.06);
    c.drawRect(bb, Paint()..color = const Color(0xFF242424));
    c.drawRect(Rect.fromLTWH(bb.left, bb.top, bb.width * v.boostF, bb.height), Paint()..color = const Color(0xFFFFB300));
    _text(c, 'BOOST', bb.topCenter - Offset(0, h * 0.04), h * 0.04, Colors.white70, w: FontWeight.w800, ls: 1.5);
    _text(c, 'TWIN', Offset(w * 0.9, h * 0.9), h * 0.06, const Color(0xFFE53935), w: FontWeight.w900, ls: 3);
    _text(c, '${v.s(v.coolant)}${v.tempUnit}', Offset(w * 0.12, h * 0.9), h * 0.05, v.hot ? const Color(0xFFE53935) : Colors.white70, mono: true);
  }

  @override
  bool shouldRepaint(TwinBarPainter o) => true;
}

// ───────────────────────── 3. Pursuit LED ─────────────────────────

class PursuitPainter extends CustomPainter {
  PursuitPainter(this.v, this.phase);
  final DashValues v;
  final double phase; // 0..1 scanner sweep

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(h * 0.04)), Paint()..color = const Color(0xFF0A0A0A));
    const red = Color(0xFFFF2A1A), amber = Color(0xFFFFB000), yellow = Color(0xFFFFE14D), off = Color(0xFF2A0D0A);
    final cols = [
      (Rect.fromLTWH(w * 0.03, h * 0.12, w * 0.035, h * 0.66), v.boostF, 'BOOST'),
      (Rect.fromLTWH(w * 0.08, h * 0.12, w * 0.035, h * 0.66), v.tempF, 'TEMP'),
      (Rect.fromLTWH(w * 0.885, h * 0.12, w * 0.035, h * 0.66), v.fuelF, 'FUEL'),
      (Rect.fromLTWH(w * 0.935, h * 0.12, w * 0.035, h * 0.66), v.voltF, 'VOLT'),
    ];
    for (final (r, f, label) in cols) {
      _ledColumn(c, r, f, 16, const [amber, amber, red], off);
      _text(c, label, Offset(r.center.dx, r.bottom + h * 0.05), h * 0.035, amber, w: FontWeight.w800);
    }
    // Scanner bar (sweeping light)
    final sb = Rect.fromLTWH(w * 0.32, h * 0.06, w * 0.36, h * 0.05);
    const n = 12;
    final pos = (math.sin(phase * 2 * math.pi) * 0.5 + 0.5) * (n - 1);
    for (var i = 0; i < n; i++) {
      final d = (i - pos).abs();
      final a = (1 - d / 3).clamp(0.08, 1.0);
      c.drawRect(Rect.fromLTWH(sb.left + i * sb.width / n + 2, sb.top, sb.width / n - 4, sb.height), Paint()..color = red.withValues(alpha: a));
    }
    // Small readouts
    _seg(c, v.s(v.coolant).padLeft(3), Offset(w * 0.24, h * 0.2), h * 0.09, amber, off: off);
    _seg(c, v.s(v.volts, 1).replaceAll('.', '').padLeft(3), Offset(w * 0.76, h * 0.2), h * 0.09, amber, off: off);
    _text(c, 'TURBO BOOST', Offset(w * 0.24, h * 0.33), h * 0.035, red, w: FontWeight.w800);
    _text(c, v.s(v.boost, 1), Offset(w * 0.24, h * 0.41), h * 0.06, amber, w: FontWeight.w800, mono: true);
    if ((v.rpm ?? 0) > DashValues.redline) _text(c, 'SHIFT', Offset(w * 0.76, h * 0.38), h * 0.07, red, w: FontWeight.w900, ls: 2);
    // Big speed
    final sp = (v.speed ?? 0).round().clamp(0, 999).toString().padLeft(3);
    _seg(c, v.speed == null ? '---' : sp, Offset(w * 0.5, h * 0.36), h * 0.3, red, off: off);
    _text(c, v.speedUnit.toUpperCase(), Offset(w * 0.5, h * 0.56), h * 0.04, amber, w: FontWeight.w800, ls: 2);
    // Tach bar
    final tb = Rect.fromLTWH(w * 0.16, h * 0.66, w * 0.68, h * 0.1);
    final segs = 40;
    final lit = (v.rpmF * segs).round();
    for (var i = 0; i < segs; i++) {
      final f = i / segs;
      final col = f < 0.55 ? amber : (f < DashValues.redline / DashValues.rpmMax ? yellow : red);
      c.drawRect(Rect.fromLTWH(tb.left + i * tb.width / segs + 1, tb.top + (1 - f) * tb.height * 0.5, tb.width / segs - 2, tb.height * (0.5 + f * 0.5)),
          Paint()..color = i < lit ? col : off);
    }
    _text(c, 'RPM x 1000', Offset(w * 0.5, h * 0.84), h * 0.035, amber, w: FontWeight.w800, ls: 1.5);
    for (var i = 0; i <= 8; i += 2) {
      _text(c, '$i', Offset(tb.left + tb.width * i / 8, tb.bottom + h * 0.035), h * 0.035, amber);
    }
  }

  @override
  bool shouldRepaint(PursuitPainter o) => true;
}

// ───────────────────────── 4. Sport sedan ─────────────────────────

class SportSedanPainter extends CustomPainter {
  SportSedanPainter(this.v, this.blink);
  final DashValues v;
  final bool blink;

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final hood = RRect.fromRectAndRadius(Rect.fromLTWH(0, h * 0.03, w, h * 0.94), Radius.circular(h * 0.4));
    c.drawRRect(hood, Paint()
      ..shader = const RadialGradient(colors: [Color(0xFF2B2B2B), Color(0xFF0D0D0D)]).createShader(hood.outerRect));
    const orange = Color(0xFFFF7A1A);
    const start = math.pi * 0.75, sweep = math.pi * 1.5;
    // Small left: fuel
    final fc = Offset(w * 0.11, h * 0.56), fr = h * 0.2;
    _ring(c, fc, fr);
    _dial(c, fc, fr, _DialSpec(start: math.pi * 0.85, sweep: math.pi * 0.8, majors: 2, minors: 4, label: (i) => ['E', '½', 'F'][i], labelSize: 0.22));
    _needle(c, fc, fr, math.pi * 0.85 + math.pi * 0.8 * v.fuelF, orange, width: 0.05);
    _lamp(c, fc + Offset(0, fr * 0.45), fr * 0.3, Icons.local_gas_station_rounded, Colors.white54);
    // Speedo
    final sc = Offset(w * 0.33, h * 0.5), sr = h * 0.42;
    _ring(c, sc, sr);
    final step = v.speedMax / 10;
    _dial(c, sc, sr, _DialSpec(start: start, sweep: sweep, majors: 10, minors: 2, label: (i) => (i * step).round().toString(), labelSize: 0.11));
    _text(c, v.speedUnit, sc + Offset(0, sr * 0.38), sr * 0.08, Colors.white60);
    _needle(c, sc, sr, start + sweep * v.speedF, orange);
    // Tach with amber→red band
    final tc = Offset(w * 0.67, h * 0.5), tr = h * 0.42;
    _ring(c, tc, tr);
    _dial(c, tc, tr, _DialSpec(
      start: start,
      sweep: sweep,
      majors: 8,
      minors: 2,
      label: (i) => '$i',
      redFrom: DashValues.redline / DashValues.rpmMax,
      band: const [Color(0xFFFFB300), Color(0xFFFF6D00), Color(0xFFE53935)],
      labelSize: 0.13,
    ));
    _text(c, '1/min x1000', tc + Offset(0, tr * 0.38), tr * 0.07, Colors.white60);
    _needle(c, tc, tr, start + sweep * v.rpmF, orange);
    // Small right: coolant
    final cc = Offset(w * 0.89, h * 0.56), cr = h * 0.2;
    _ring(c, cc, cr);
    _dial(c, cc, cr, _DialSpec(start: math.pi * 0.85, sweep: math.pi * 0.8, majors: 2, minors: 4, label: (i) => ['C', '', 'H'][i], redFrom: 0.85, labelSize: 0.22));
    _needle(c, cc, cr, math.pi * 0.85 + math.pi * 0.8 * v.tempF, orange, width: 0.05);
    _lamp(c, cc + Offset(0, cr * 0.45), cr * 0.3, Icons.thermostat_rounded, v.hot && blink ? const Color(0xFFE53935) : Colors.white54);
    // Centre digital
    final box = Rect.fromCenter(center: Offset(w * 0.5, h * 0.86), width: w * 0.12, height: h * 0.1);
    c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(4)), Paint()..color = const Color(0xFF1A0E05));
    _text(c, '${v.s(v.volts, 1)} V', box.center, h * 0.05, const Color(0xFFFF9A3C), mono: true, w: FontWeight.w700);
    if (v.lowVolt && blink) _lamp(c, Offset(w * 0.5, h * 0.14), h * 0.07, Icons.battery_alert_rounded, const Color(0xFFE53935));
  }

  @override
  bool shouldRepaint(SportSedanPainter o) => true;
}

// ───────────────────────── 5. Vector ─────────────────────────

class VectorPainter extends CustomPainter {
  VectorPainter(this.v);
  final DashValues v;

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF020605));
    const green = Color(0xFF2BFF88), cyan = Color(0xFF3AD7FF), amber = Color(0xFFFFC23A), red = Color(0xFFFF3B3B);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = green.withValues(alpha: 0.6);
    // Frame
    final frame = Path()
      ..moveTo(w * 0.02, h * 0.9)
      ..lineTo(w * 0.1, h * 0.08)
      ..lineTo(w * 0.9, h * 0.08)
      ..lineTo(w * 0.98, h * 0.9)
      ..close();
    c.drawPath(frame, line);
    // Ladder tach (left)
    const n = 14;
    final lit = (v.rpmF * n).round();
    for (var i = 0; i < n; i++) {
      final f = i / (n - 1);
      final y = h * 0.82 - i * h * 0.05;
      final x0 = w * 0.08 + i * w * 0.006;
      final len = w * (0.06 + f * 0.14);
      final col = f < 0.6 ? green : (f < 0.82 ? amber : red);
      final r = Rect.fromLTWH(x0, y, len, h * 0.032);
      c.drawRect(r, Paint()
        ..style = i < lit ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = i < lit ? col : col.withValues(alpha: 0.35));
    }
    _text(c, '${v.s(v.rpm)} RPM', Offset(w * 0.17, h * 0.13), h * 0.045, green, mono: true, w: FontWeight.w700);
    // Throttle column
    final col = Rect.fromLTWH(w * 0.32, h * 0.2, w * 0.025, h * 0.6);
    c.drawRect(col, line);
    final tf = ((v.throttle ?? 0) / 100).clamp(0.0, 1.0);
    c.drawRect(Rect.fromLTWH(col.left + 2, col.bottom - (col.height - 4) * tf - 2, col.width - 4, (col.height - 4) * tf), Paint()..color = cyan.withValues(alpha: 0.8));
    _text(c, 'TPS', Offset(col.center.dx, col.bottom + h * 0.04), h * 0.032, cyan, w: FontWeight.w700);
    // Speed ring
    final sc = Offset(w * 0.55, h * 0.5), sr = h * 0.33;
    c.drawCircle(sc, sr, line);
    c.drawCircle(sc, sr * 0.82, line..color = green.withValues(alpha: 0.25));
    c.drawArc(Rect.fromCircle(center: sc, radius: sr), -math.pi / 2, 2 * math.pi * v.speedF, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = sr * 0.07
          ..strokeCap = StrokeCap.round
          ..color = green);
    for (var i = 0; i < 24; i++) {
      final a = -math.pi / 2 + i * math.pi / 12;
      c.drawLine(_polar(sc, sr * 1.05, a), _polar(sc, sr * (i % 2 == 0 ? 1.12 : 1.08), a), Paint()
        ..color = green.withValues(alpha: 0.6)
        ..strokeWidth = 1.2);
    }
    _text(c, v.s(v.speed), sc - Offset(0, sr * 0.05), sr * 0.55, Colors.white, w: FontWeight.w300);
    _text(c, v.speedUnit.toUpperCase(), sc + Offset(0, sr * 0.38), sr * 0.12, green, w: FontWeight.w700, ls: 2);
    // Right arcs
    for (final (i, f, label, val, hot) in [
      (0, v.tempF, 'COOLANT', '${v.s(v.coolant)}${v.tempUnit}', v.hot),
      (1, v.boostF, 'BOOST', '${v.s(v.boost, 1)} ${v.boostUnit}', false),
    ]) {
      final ac = Offset(w * 0.84, h * (0.3 + i * 0.36)), ar = h * 0.13;
      final rect = Rect.fromCircle(center: ac, radius: ar);
      c.drawArc(rect, math.pi * 0.75, math.pi * 1.5, false, line..color = green.withValues(alpha: 0.4));
      c.drawArc(rect, math.pi * 0.75, math.pi * 1.5 * f, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ar * 0.12
        ..color = hot ? red : cyan);
      _text(c, val, ac, ar * 0.32, Colors.white, mono: true);
      _text(c, label, ac + Offset(0, ar * 0.95), ar * 0.22, green, w: FontWeight.w700, ls: 1.5);
    }
    _text(c, '${v.s(v.volts, 1)} V', Offset(w * 0.55, h * 0.93), h * 0.04, v.lowVolt ? red : green, mono: true);
  }

  @override
  bool shouldRepaint(VectorPainter o) => true;
}
