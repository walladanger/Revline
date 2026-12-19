import 'package:material_ui/material_ui.dart';

import '../../../data/cars/car_shape.dart';

/// Paints a [CarDrawing] as thin lines, scaled to fit its box (aspect kept,
/// sitting on the bottom edge).
class CarDrawingView extends StatelessWidget {
  const CarDrawingView({super.key, required this.drawing, required this.color, this.strokeWidth = 1.4});
  final CarDrawing drawing;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _CarPainter(drawing, color, strokeWidth), size: Size.infinite);
}

class _CarPainter extends CustomPainter {
  _CarPainter(this.d, this.color, this.strokeWidth);
  final CarDrawing d;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final s = (size.width / d.width) < (size.height / d.height) ? size.width / d.width : size.height / d.height;
    final dx = (size.width - d.width * s) / 2, dy = size.height;
    Offset o(Pt p) => Offset(dx + p.x * s, dy - p.y * s);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final st in d.strokes) {
      switch (st) {
        case Circle(:final cx, :final cy, :final r):
          canvas.drawCircle(o(Pt(cx, cy)), r * s, paint);
        case Line():
          final path = Path();
          for (final seg in smoothPath(st)) {
            switch (seg) {
              case MoveSeg(:final p):
                path.moveTo(o(p).dx, o(p).dy);
              case LineSeg(:final p):
                path.lineTo(o(p).dx, o(p).dy);
              case QuadSeg(:final c, :final p):
                path.quadraticBezierTo(o(c).dx, o(c).dy, o(p).dx, o(p).dy);
            }
          }
          if (st.closed) path.close();
          canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_CarPainter old) => old.d != d || old.color != color || old.strokeWidth != strokeWidth;
}
