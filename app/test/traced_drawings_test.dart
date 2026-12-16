import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/cars/car_lookup.dart';
import 'package:revline/data/cars/car_shape.dart';
import 'package:revline/data/cars/traced_drawings.dart';

const _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 300" fill="none">'
    '<path d="M0 300 L10 100 L990 120 L1000 300 M200 250 L260 250"/></svg>';
const _credit = '{"author":"Jane Doe","license":"CC BY-SA 4.0","page":"https://commons.wikimedia.org/wiki/File:x.jpg"}';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('car_drawings_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('slug matches the tracer\'s naming', () {
    expect(findCarSpec('Audi', 'A5', year: 2014)!.slug, 'audi_a5');
    expect(findCarSpec('Audi', 'A5', year: 2019)!.slug, 'audi_a5_2017');
    expect(findCarSpec('Ford', 'F-150')!.slug, 'ford_f-150');
  });

  test('parses the tracer\'s SVG, y flipped to point up', () {
    final d = parseTracedSvg(_svg)!;
    expect(d.width, 1000);
    expect(d.height, 300);
    expect(d.strokes, hasLength(2));
    final first = (d.strokes.first as Line).points;
    expect(first.first.y, 0); // bottom-left in SVG is the ground here
    expect(first[1].y, 200);
    expect(parseTracedSvg('<svg></svg>'), isNull);
  });

  test('credit line', () {
    expect(creditLine(_credit), 'Jane Doe, CC BY-SA 4.0, Wikimedia Commons');
    expect(creditLine('nope'), 'Wikimedia Commons');
  });

  test('downloads once, then reads from disk; a 404 is remembered', () async {
    final asked = <String>[];
    Future<String?> fetch(Uri u) async {
      asked.add(u.pathSegments.last);
      if (u.path.contains('audi_a5')) return u.path.endsWith('.svg') ? _svg : _credit;
      return null;
    }

    final spec = findCarSpec('Audi', 'A5', year: 2014)!;
    final other = findCarSpec('Honda', 'Accord')!;
    final a = TracedDrawings(cacheDir: () async => dir, fetch: fetch);
    expect((await a.drawingFor(spec))!.credit, startsWith('Jane Doe'));
    expect(await a.drawingFor(other), isNull);
    final b = TracedDrawings(cacheDir: () async => dir, fetch: fetch);
    expect(await b.drawingFor(spec), isNotNull);
    expect(await b.drawingFor(other), isNull);
    expect(asked, ['audi_a5.svg', 'audi_a5.json', 'honda_accord.svg']);
  });
}
