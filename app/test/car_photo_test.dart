import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/models/garage_car.dart';
import 'package:revline/ui/features/vehicle/car_photo.dart';

class _Fake implements CarPhotoSource {
  _Fake(this.answer);
  CarPhoto? answer;
  int calls = 0;
  @override
  Future<CarPhoto?> fetch(CarPhotoKey key) async {
    calls++;
    return answer;
  }
}

class _Broken implements CarPhotoSource {
  @override
  Future<CarPhoto?> fetch(CarPhotoKey key) => throw const SocketException('offline');
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('car_photos_'));
  tearDown(() => dir.deleteSync(recursive: true));

  const a5 = CarPhotoKey(make: 'Audi', model: 'A5 / S5 (8T)', year: 2014);

  test('key slug is lower-case words joined, year last', () {
    expect(a5.slug, 'audi_a5-s5-8t_2014');
    expect(const CarPhotoKey(make: 'Volkswagen', model: 'CC').slug, 'volkswagen_cc');
  });

  test('key needs make and model; demo cars get none', () {
    expect(CarPhotoKey.of(GarageCar(id: 'x', make: 'Audi')), isNull);
    expect(CarPhotoKey.of(GarageCar(id: 'x', make: 'Audi', model: 'A5', year: 2014))!.slug, 'audi_a5_2014');
    expect(CarPhotoKey.of(GarageCar(id: 'x', make: 'Audi'), packModel: 'A5 / S5 (8T) (2008 >)')!.slug, 'audi_a5-s5-8t');
    expect(CarPhotoKey.of(GarageCar(id: 'demo-1', make: 'Audi', model: 'A5', demo: true)), isNull);
  });

  test('fetches once, then serves from disk with its credit', () async {
    final src = _Fake(CarPhoto(Uint8List.fromList([1, 2, 3]), credit: 'Jane Doe, CC BY-SA 4.0'));
    final first = await CarPhotos(source: src, cacheDir: () async => dir).photoFor(a5);
    expect(first!.bytes, [1, 2, 3]);
    // A fresh instance (next launch) reads the cache, not the source.
    final again = await CarPhotos(source: src, cacheDir: () async => dir).photoFor(a5);
    expect(again!.bytes, [1, 2, 3]);
    expect(again.credit, 'Jane Doe, CC BY-SA 4.0');
    expect(src.calls, 1);
  });

  test('a miss is remembered so the source is not asked again', () async {
    final src = _Fake(null);
    expect(await CarPhotos(source: src, cacheDir: () async => dir).photoFor(a5), isNull);
    expect(await CarPhotos(source: src, cacheDir: () async => dir).photoFor(a5), isNull);
    expect(src.calls, 1);
  });

  test('no source or an offline source gives null, not an error', () async {
    expect(await CarPhotos(cacheDir: () async => dir).photoFor(a5), isNull);
    expect(await CarPhotos(source: _Broken(), cacheDir: () async => dir).photoFor(a5), isNull);
  });
}
