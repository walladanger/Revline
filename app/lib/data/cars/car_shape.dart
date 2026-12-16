import 'dart:math' as math;

/// Rough body shape, which sets the roofline and rear end of a drawing.
enum BodyStyle { sedan, fastback, coupe, convertible, hatch, wagon, suv, pickup, van }

/// One model's outside size, from public spec sheets (millimetres).
class CarSpec {
  const CarSpec(this.make, this.model, this.style, this.length, this.height, this.wheelbase, {this.from, this.to});
  final String make;
  final String model;
  final BodyStyle style;
  final int length, height, wheelbase;

  /// Model years this generation covers; null = open-ended.
  final int? from, to;

  /// File name of this row's traced drawing: "audi_a5_2008" style. Must
  /// match car_slug() in tools/car_trace/trace.py.
  String get slug => [_slug(make), _slug(model), ?from?.toString()].join('_');

  static String _slug(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

  bool coversYear(int? y) => y == null || ((from == null || y >= from!) && (to == null || y <= to!));
}

/// A point; [round] softens the corner there (0 = sharp).
class Pt {
  const Pt(this.x, this.y, [this.round = 0]);
  final double x, y, round;
}

/// A drawing primitive: a polyline with soft corners, or a circle.
sealed class Stroke {
  const Stroke();
}

class Line extends Stroke {
  const Line(this.points, {this.closed = false});
  final List<Pt> points;
  final bool closed;
}

class Circle extends Stroke {
  const Circle(this.cx, this.cy, this.r);
  final double cx, cy, r;
}

/// A side-view line drawing of a car, nose to the left, ground at y = 0
/// (y grows upwards). Units are millimetres, so the proportions are the
/// model's own.
class CarDrawing {
  CarDrawing(this.width, this.height, this.strokes);
  final double width, height;
  final List<Stroke> strokes;

  /// The drawing as a standalone SVG (y flipped to SVG's downward axis).
  String toSvg({String color = '#E6EDF3', double strokeWidth = 18, double pad = 40}) {
    final w = width + pad * 2, h = height + pad * 2;
    String px(double x) => (x + pad).toStringAsFixed(0);
    String py(double y) => (height - y + pad).toStringAsFixed(0);
    final b = StringBuffer()
      ..write('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w.toStringAsFixed(0)} ${h.toStringAsFixed(0)}" ')
      ..write('fill="none" stroke="$color" stroke-width="$strokeWidth" stroke-linecap="round" stroke-linejoin="round">');
    for (final s in strokes) {
      switch (s) {
        case Circle(:final cx, :final cy, :final r):
          b.write('<circle cx="${px(cx)}" cy="${py(cy)}" r="${r.toStringAsFixed(0)}"/>');
        case Line():
          final d = StringBuffer();
          for (final seg in smoothPath(s)) {
            switch (seg) {
              case MoveSeg(:final p):
                d.write('M${px(p.x)} ${py(p.y)}');
              case LineSeg(:final p):
                d.write('L${px(p.x)} ${py(p.y)}');
              case QuadSeg(:final c, :final p):
                d.write('Q${px(c.x)} ${py(c.y)} ${px(p.x)} ${py(p.y)}');
            }
          }
          if (s.closed) d.write('Z');
          b.write('<path d="$d"/>');
      }
    }
    b.write('</svg>');
    return b.toString();
  }
}

sealed class Seg {
  const Seg();
}

class MoveSeg extends Seg {
  const MoveSeg(this.p);
  final Pt p;
}

class LineSeg extends Seg {
  const LineSeg(this.p);
  final Pt p;
}

class QuadSeg extends Seg {
  const QuadSeg(this.c, this.p);
  final Pt c, p;
}

/// Path segments for a line, with each corner rounded by its point's
/// `round` (a distance cut back from the corner, capped at half of each side).
List<Seg> smoothPath(Line l) {
  final pts = l.points;
  final n = pts.length;
  if (n < 2) return const [];
  Pt toward(Pt a, Pt b, double d) {
    final len = math.sqrt(math.pow(b.x - a.x, 2) + math.pow(b.y - a.y, 2));
    if (len == 0) return a;
    final t = d / len;
    return Pt(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
  }

  double dist(Pt a, Pt b) => math.sqrt(math.pow(b.x - a.x, 2) + math.pow(b.y - a.y, 2));
  final out = <Seg>[];
  for (var i = 0; i < n; i++) {
    final p = pts[i];
    final hasPrev = l.closed || i > 0, hasNext = l.closed || i < n - 1;
    if (p.round <= 0 || !hasPrev || !hasNext) {
      out.add(i == 0 ? MoveSeg(p) : LineSeg(p));
      continue;
    }
    final prev = pts[(i - 1 + n) % n], next = pts[(i + 1) % n];
    final r = math.min(p.round, math.min(dist(prev, p), dist(p, next)) / 2);
    final a = toward(p, prev, r), c = toward(p, next, r);
    out.add(i == 0 ? MoveSeg(a) : LineSeg(a));
    out.add(QuadSeg(p, c));
  }
  return out;
}

/// The proportions that differ between body styles, as fractions.
class _Style {
  const _Style({
    required this.wheel,
    required this.clearance,
    required this.frontShare,
    required this.belt,
    required this.nose,
    required this.cowl,
    required this.screenRun,
    required this.roofEnd,
    required this.deck,
    this.doors = 4,
  });

  /// Wheel radius as a share of height; ground clearance (mm).
  final double wheel, clearance;

  /// Share of the overhang (length − wheelbase) that's in front.
  final double frontShare;

  /// Belt line and nose height as shares of height.
  final double belt, nose;

  /// Windscreen base along the wheelbase; windscreen run per mm of rise.
  final double cowl, screenRun;

  /// Where the roof ends: share of the way from the windscreen top to the tail.
  final double roofEnd;

  /// Where the rear glass meets the body: share from roof end to the tail.
  final double deck;
  final int doors;
}

const _styles = {
  BodyStyle.sedan: _Style(wheel: .235, clearance: 130, frontShare: .44, belt: .64, nose: .47, cowl: .30, screenRun: 1.9, roofEnd: .52, deck: .45),
  BodyStyle.fastback: _Style(wheel: .24, clearance: 130, frontShare: .44, belt: .64, nose: .46, cowl: .30, screenRun: 2.0, roofEnd: .40, deck: .82),
  BodyStyle.coupe: _Style(wheel: .245, clearance: 125, frontShare: .44, belt: .64, nose: .46, cowl: .33, screenRun: 2.1, roofEnd: .36, deck: .70, doors: 2),
  BodyStyle.convertible: _Style(wheel: .245, clearance: 125, frontShare: .44, belt: .66, nose: .48, cowl: .34, screenRun: 1.6, roofEnd: 0, deck: .55, doors: 2),
  BodyStyle.hatch: _Style(wheel: .225, clearance: 140, frontShare: .52, belt: .62, nose: .47, cowl: .27, screenRun: 1.7, roofEnd: .80, deck: .92),
  BodyStyle.wagon: _Style(wheel: .225, clearance: 145, frontShare: .44, belt: .62, nose: .46, cowl: .29, screenRun: 1.8, roofEnd: .93, deck: .95),
  BodyStyle.suv: _Style(wheel: .225, clearance: 200, frontShare: .48, belt: .62, nose: .55, cowl: .26, screenRun: 1.25, roofEnd: .92, deck: .95),
  BodyStyle.pickup: _Style(wheel: .215, clearance: 230, frontShare: .44, belt: .62, nose: .60, cowl: .24, screenRun: 1.1, roofEnd: .34, deck: 1),
  BodyStyle.van: _Style(wheel: .19, clearance: 150, frontShare: .50, belt: .56, nose: .45, cowl: .04, screenRun: 1.15, roofEnd: .97, deck: .98),
};

/// Builds the line drawing for a model from its body style and size.
// L and H read like the spec sheet's length and height.
// ignore_for_file: non_constant_identifier_names
CarDrawing drawCar(CarSpec spec) {
  final st = _styles[spec.style]!;
  final L = spec.length.toDouble(), H = spec.height.toDouble(), wb = spec.wheelbase.toDouble();
  final r = (H * st.wheel).clamp(290.0, 440.0);
  final c = st.clearance;
  final xf = (L - wb) * st.frontShare, xr = xf + wb;
  final yb = H * st.belt, yn = H * st.nose;
  final xa = xf + wb * st.cowl; // windscreen base
  final x1 = xa + (H - yb) * st.screenRun; // windscreen top
  final roofless = spec.style == BodyStyle.convertible;
  final xRoofEnd = roofless ? x1 : x1 + (L - x1) * st.roofEnd;
  final ra = r * 1.13; // wheel arch radius

  // Arch points over a wheel, rear to front (the body's bottom edge runs
  // tail → nose in this outline).
  List<Pt> arch(double cx) {
    final t0 = math.asin(((c - r) / ra).clamp(-1.0, 1.0));
    return [
      for (var i = 0; i <= 10; i++)
        () {
          final t = t0 + (math.pi - 2 * t0) * i / 10;
          return Pt(cx + ra * math.cos(t), r + ra * math.sin(t));
        }(),
    ];
  }

  final body = <Pt>[];
  // Nose: bumper bottom → bumper face → hood front.
  body
    ..add(Pt(L * 0.012, c + 35, 40))
    ..add(Pt(0, H * 0.36, 60))
    ..add(Pt(L * 0.012, yn, 120));
  // Hood to the windscreen.
  body.add(Pt(xa, yb + (H - yb) * 0.06, 140));
  if (spec.style == BodyStyle.pickup) {
    body
      ..add(Pt(x1, H, 70))
      ..add(Pt(xRoofEnd, H * 0.99, 60))
      ..add(Pt(xRoofEnd + 40, yb + 15, 20)) // back of the cab
      ..add(Pt(xRoofEnd + 90, yb + 15, 10))
      ..add(Pt(L, yb + 25, 25)); // bed rail
  } else if (roofless) {
    body
      ..add(Pt(x1, H * 0.93, 20)) // windscreen top
      ..add(Pt(x1 + 50, H * 0.90, 10))
      ..add(Pt(x1 + 60, yb + (H - yb) * 0.05, 40)) // cockpit rim
      ..add(Pt(L - (L - xr) * 0.6, yb + (H - yb) * 0.05, 80))
      ..add(Pt(L, yb * 0.98, 60));
  } else {
    final xDeck = xRoofEnd + (L - xRoofEnd) * st.deck;
    final yDeck = spec.style == BodyStyle.sedan ? yb + (H - yb) * 0.08 : yb + (H - yb) * 0.04;
    body
      ..add(Pt(x1, H, 260))
      ..add(Pt(xRoofEnd, H * 0.985, spec.style == BodyStyle.fastback || spec.style == BodyStyle.coupe ? 420 : 180))
      ..add(Pt(xDeck, yDeck, 70))
      ..add(Pt(L, yDeck - (H - yb) * 0.06, 60));
  }
  // Tail down to the bumper, then along the bottom over both wheels.
  body
    ..add(Pt(L, H * 0.33, 50))
    ..add(Pt(L * 0.985, c + 35, 40))
    ..addAll(arch(xr))
    ..addAll(arch(xf));

  final strokes = <Stroke>[Line(body, closed: true)];

  // Windows: inset from the roofline.
  if (!roofless) {
    const inset = 45.0;
    final yLow = yb + (H - yb) * 0.08 + 10;
    final xEnd = spec.style == BodyStyle.pickup
        ? xRoofEnd - 30
        : math.min(xRoofEnd + (L - xRoofEnd) * st.deck * 0.85, L - 90);
    final xStart = xa + (x1 - xa) * 0.12 + 20;
    final xTopF = x1 + inset * 0.6, xTopR = xRoofEnd - inset;
    strokes.add(Line([
      Pt(xStart, yLow, 20),
      Pt(xTopF, H - inset, 50),
      Pt(xTopR, H - inset * 1.05, 60),
      Pt(xEnd, yLow, 20),
    ], closed: true));
    // Pillars between the windows.
    final xB = st.doors == 2 ? xTopF + (xTopR - xTopF) * 0.72 : xTopF + (xTopR - xTopF) * 0.48;
    strokes.add(Line([Pt(xB, yLow), Pt(xB + 15, H - inset * 1.05)]));
    if (st.doors == 4 && (spec.style == BodyStyle.suv || spec.style == BodyStyle.wagon || spec.style == BodyStyle.van)) {
      final xC = math.min(xr - ra * 0.2, xTopR - 60);
      strokes.add(Line([Pt(xC, yLow), Pt(xC + 10, H - inset * 1.08)]));
    }
  }

  // Door cut lines and handle hints.
  final sill = c + r * 0.55;
  final xDoorF = xa + 30;
  final xDoorB = roofless
      ? xDoorF + (xr - ra - xDoorF) * 0.9
      : (st.doors == 2 ? xDoorF + (xr - ra - xDoorF) * 0.92 : xDoorF + (xr - ra - xDoorF) * 0.5);
  strokes.add(Line([Pt(xDoorF, yb), Pt(xDoorF - 10, sill)]));
  strokes.add(Line([Pt(xDoorB, yb), Pt(xDoorB, sill)]));
  if (st.doors == 4 && spec.style != BodyStyle.van) {
    final xDoorR = xr - ra * 0.5;
    strokes.add(Line([Pt(xDoorR, yb), Pt(xDoorR, sill + 30)]));
  }
  strokes.add(Line([Pt(xDoorB - 170, yb - 70), Pt(xDoorB - 60, yb - 70)]));
  // Belt line.
  strokes.add(Line([Pt(xa + 20, yb - 25), Pt(spec.style == BodyStyle.pickup ? xRoofEnd + 30 : L - 60, yb - 25)]));

  // Lights.
  strokes.add(Line([Pt(25, yn - 25, 15), Pt(L * 0.05, yn - 15, 15), Pt(L * 0.055, yn - 70, 15), Pt(30, yn - 85, 15)], closed: true));
  final yTail = spec.style == BodyStyle.pickup ? yb - 20 : H * 0.55;
  strokes.add(Line([Pt(L - 10, yTail, 10), Pt(L - L * 0.035, yTail - 5, 10), Pt(L - L * 0.035, yTail - 90, 10), Pt(L - 5, yTail - 85, 10)], closed: true));

  // Wheels: tyre, rim, hub.
  for (final x in [xf, xr]) {
    strokes
      ..add(Circle(x, r, r - 10))
      ..add(Circle(x, r, r * 0.62))
      ..add(Circle(x, r, r * 0.12));
  }
  return CarDrawing(L, H, strokes);
}
