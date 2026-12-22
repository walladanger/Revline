import 'car_catalogue.dart';
import 'car_shape.dart';

const _makeAliases = {
  'vw': 'volkswagen',
  'mercedes': 'mercedes-benz',
  'mercedes benz': 'mercedes-benz',
  'chevy': 'chevrolet',
  'vauxhall': 'opel',
  'ram trucks': 'ram',
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9.\- ]+'), ' ').trim();

Set<String> _tokens(String s) => _norm(s).replaceAll('-', '').split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();

/// The catalogue row for a car: the make must match; the model matches when
/// every word of the row's model is in the car's model ("A5 / S5 (8T)" →
/// A5). Longer model names win ("A5 Sportback" over "A5"), then the row
/// whose years cover the car. Null when the model isn't in the catalogue.
CarSpec? findCarSpec(String? make, String? model, {int? year, List<CarSpec> catalogue = carCatalogue}) {
  if (make == null || model == null) return null;
  var mk = _norm(make);
  mk = _makeAliases[mk] ?? mk;
  final want = _tokens(model);
  CarSpec? best;
  var bestScore = -1;
  for (final s in catalogue) {
    if (_norm(s.make) != mk) continue;
    final have = _tokens(s.model);
    if (!want.containsAll(have)) continue;
    final score = have.length * 10 + (s.coversYear(year) ? 5 : 0);
    if (score > bestScore) {
      best = s;
      bestScore = score;
    }
  }
  return best;
}
