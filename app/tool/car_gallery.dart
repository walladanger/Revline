// Writes an HTML page with every catalogue drawing, for visual review.
// Run from app/: dart run tool/car_gallery.dart > /tmp/cars.html
import 'package:revline/data/cars/car_catalogue.dart';
import 'package:revline/data/cars/car_shape.dart';

void main() {
  final b = StringBuffer('<html><body style="background:#11161c;color:#ccd;font:12px sans-serif;display:flex;flex-wrap:wrap;gap:8px;margin:8px">');
  for (final s in carCatalogue) {
    b.write('<div style="width:230px"><div style="height:90px;display:flex;align-items:flex-end">');
    b.write(drawCar(s).toSvg().replaceFirst('<svg ', '<svg width="230" '));
    b.write('</div>${s.make} ${s.model} ${s.from ?? ''}${s.to != null ? '–${s.to}' : ''}</div>');
  }
  b.write('</body></html>');
  print(b); // ignore: avoid_print
}
