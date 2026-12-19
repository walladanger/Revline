import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/cars/car_catalogue.dart';
import 'package:revline/data/cars/car_lookup.dart';
import 'package:revline/data/cars/car_shape.dart';

void main() {
  test('finds the right row for pack-style model names and years', () {
    expect(findCarSpec('Audi', 'A5 / S5 (8T)', year: 2014)!.length, 4626);
    expect(findCarSpec('Audi', 'A5', year: 2019)!.length, 4673);
    expect(findCarSpec('Audi', 'A5 Sportback')!.style, BodyStyle.fastback);
    expect(findCarSpec('VW', 'CC', year: 2014)!.model, 'CC');
    expect(findCarSpec('Volkswagen', 'Passat CC')!.style, BodyStyle.fastback);
    expect(findCarSpec('Ford', 'F-150 XLT')!.style, BodyStyle.pickup);
    expect(findCarSpec('Audi', 'Quattro Sport'), isNull);
    expect(findCarSpec(null, 'A5'), isNull);
  });

  test('every catalogue row draws, with the model\'s own proportions', () {
    for (final s in carCatalogue) {
      final d = drawCar(s);
      expect(d.width, s.length.toDouble(), reason: '${s.make} ${s.model}');
      expect(d.strokes, isNotEmpty);
      final svg = d.toSvg();
      expect(svg, startsWith('<svg'));
      expect(svg, isNot(contains('NaN')), reason: '${s.make} ${s.model}');
    }
  });
}
