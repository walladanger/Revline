import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../data/cars/car_lookup.dart';
import '../../../data/cars/car_shape.dart';
import '../../../data/cars/traced_drawings.dart';
import '../../../data/models/garage_car.dart';
import '../../../data/repositories/pack_repository.dart';
import '../../core/tokens.dart';
import 'car_drawing_view.dart';

/// Which car a photo is for: make, model and year, as plain lower-case words.
class CarPhotoKey {
  const CarPhotoKey({required this.make, required this.model, this.year});
  final String make;
  final String model;
  final int? year;

  /// Null when the car's make or model isn't known: there is nothing to look up.
  static CarPhotoKey? of(GarageCar car, {String? packModel}) {
    if (car.demo) return null;
    final make = car.makeOrDecoded;
    final model = (car.model ?? '').isNotEmpty ? car.model : GarageCar.shortModel(packModel);
    if (make == null || model == null) return null;
    return CarPhotoKey(make: make, model: model, year: car.yearOrDecoded);
  }

  static String _slug(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

  /// "audi_a5-s5-8t_2014": a file name and a lookup key in one.
  String get slug => [_slug(make), _slug(model), ?year?.toString()].join('_');

  @override
  bool operator ==(Object other) => other is CarPhotoKey && other.slug == slug;
  @override
  int get hashCode => slug.hashCode;
}

/// One cut-out car photo (transparent background) and who to credit for it.
class CarPhoto {
  const CarPhoto(this.bytes, {this.credit});
  final Uint8List bytes;

  /// Shown small on the photo when the licence asks for attribution.
  final String? credit;
}

/// Where photos come from. The photo pipeline plugs in here, so the page
/// doesn't care whether a photo came from a free library or a paid service.
abstract class CarPhotoSource {
  /// Null when the source has no photo for this car.
  Future<CarPhoto?> fetch(CarPhotoKey key);
}

/// Finds and caches car photos. Nothing is bundled with the app: a photo is
/// fetched the first time a car is opened, kept on disk, and reused after.
class CarPhotos {
  CarPhotos({this.source, Future<Directory> Function()? cacheDir}) : _cacheDir = cacheDir ?? _defaultDir;

  /// Null = no source set up yet; every car shows the outline fallback.
  CarPhotoSource? source;
  final Future<Directory> Function() _cacheDir;
  final _memo = <String, Future<CarPhoto?>>{};

  static Future<Directory> _defaultDir() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'car_photos'));

  Future<CarPhoto?> photoFor(CarPhotoKey key) => _memo.putIfAbsent(key.slug, () => _load(key));

  Future<CarPhoto?> _load(CarPhotoKey key) async {
    try {
      final dir = await _cacheDir();
      final img = File(p.join(dir.path, '${key.slug}.png'));
      final credit = File(p.join(dir.path, '${key.slug}.credit'));
      final miss = File(p.join(dir.path, '${key.slug}.none'));
      if (await img.exists()) {
        return CarPhoto(await img.readAsBytes(), credit: await credit.exists() ? await credit.readAsString() : null);
      }
      // A recent "no photo" answer: don't ask the source again for a week.
      if (await miss.exists() && DateTime.now().difference(await miss.lastModified()).inDays < 7) return null;
      final src = source;
      if (src == null) return null;
      final got = await src.fetch(key);
      await dir.create(recursive: true);
      if (got == null) {
        await miss.writeAsString('');
        return null;
      }
      await img.writeAsBytes(got.bytes, flush: true);
      if (got.credit != null) await credit.writeAsString(got.credit!);
      return got;
    } catch (_) {
      // Offline or a bad file: show the fallback and try again next launch.
      _memo.remove(key.slug);
      return null;
    }
  }
}

CarPhotos? _fallbackPhotos;

CarPhotos _photosOf(BuildContext context) {
  try {
    return context.read<CarPhotos>();
  } on ProviderNotFoundException {
    return _fallbackPhotos ??= CarPhotos();
  }
}

/// The car's photo, filling its box, or a large faded car outline when there
/// isn't one (unknown model, offline, or no photo source).
class CarPhotoView extends StatelessWidget {
  const CarPhotoView({super.key, required this.car, required this.fallbackColor});
  final GarageCar car;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    final key = CarPhotoKey.of(car, packModel: context.watch<PackRepository>().modelFor(car.vin));
    final spec = key == null ? null : findCarSpec(key.make, key.model, year: key.year);
    final fallback = spec == null ? _Fallback(color: fallbackColor, demo: car.demo) : _Drawn(spec: spec, carId: car.id);
    if (key == null) return fallback;
    return FutureBuilder<CarPhoto?>(
      future: _photosOf(context).photoFor(key),
      builder: (context, snap) {
        final photo = snap.data;
        if (photo == null) return fallback;
        return Stack(fit: StackFit.expand, children: [
          const _Backdrop(),
          Padding(
            padding: _pictureInsets,
            child: Image.memory(photo.bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
        ]);
      },
    );
  }
}

/// The photo's credit line, when its licence asks for one.
class CarPhotoCredit extends StatelessWidget {
  const CarPhotoCredit({super.key, required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final key = CarPhotoKey.of(car, packModel: context.watch<PackRepository>().modelFor(car.vin));
    if (key == null) return const SizedBox.shrink();
    final spec = findCarSpec(key.make, key.model, year: key.year);
    Widget line(String? c) => (c == null || c.isEmpty)
        ? const SizedBox.shrink()
        : Text('Drawing from a photo by $c', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 9.5));
    return FutureBuilder<CarPhoto?>(
      future: _photosOf(context).photoFor(key),
      builder: (context, snap) {
        final photo = snap.data;
        if (photo != null) {
          final c = photo.credit;
          return (c == null || c.isEmpty)
              ? const SizedBox.shrink()
              : Text('Photo: $c', style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 9.5));
        }
        if (spec == null) return const SizedBox.shrink();
        return FutureBuilder<TracedDrawing?>(
          future: _tracedOf(context).drawingFor(spec),
          builder: (context, t) => line(t.data?.credit),
        );
      },
    );
  }
}

/// Level with the name (which overlaps it); clear of the chips on the left
/// and the buttons bottom right.
// The name and the small controls take the top 52 px; the rest is the car's.
const _pictureInsets = EdgeInsets.fromLTRB(16, 52, 16, 18);

/// The model's line drawing, when there's no photo.
TracedDrawings? _fallbackTraced;

TracedDrawings _tracedOf(BuildContext context) {
  try {
    return context.read<TracedDrawings>();
  } on ProviderNotFoundException {
    return _fallbackTraced ??= TracedDrawings();
  }
}

/// Which way each car's drawing is shown: side view (false) or angled
/// (true). Kept for the session so the banner's rotate button and the
/// picture agree.
final Map<String, ValueNotifier<bool>> _angled = {};
ValueNotifier<bool> carAngled(String carId) => _angled.putIfAbsent(carId, () => ValueNotifier(false));

/// The model's line drawing when there's no photo: traced from a real photo
/// once it's downloaded, the shape template until then (or if there's none).
/// Angled: the traced front three-quarter view when there is one, else the
/// side view turned 28° in perspective. Dragging sideways turns it by hand.
class _Drawn extends StatefulWidget {
  const _Drawn({required this.spec, required this.carId});
  final CarSpec spec;
  final String carId;
  @override
  State<_Drawn> createState() => _DrawnState();
}

class _DrawnState extends State<_Drawn> {
  double _drag = 0; // extra turn from dragging, radians
  final _futures = <bool, Future<(TracedDrawing?, TracedDrawing?)>>{};

  Future<(TracedDrawing?, TracedDrawing?)> _load(bool angled) => _futures.putIfAbsent(angled, () async {
        final t = _tracedOf(context);
        final side = await t.drawingFor(widget.spec);
        return (side, angled ? await t.drawingFor(widget.spec, angled: true) : null);
      });

  @override
  Widget build(BuildContext context) {
    final angledN = carAngled(widget.carId);
    return ValueListenableBuilder<bool>(
      valueListenable: angledN,
      builder: (context, angled, _) => FutureBuilder<(TracedDrawing?, TracedDrawing?)>(
        future: _load(angled),
        builder: (context, snap) {
          final (side, threeQuarter) = snap.data ?? (null, null);
          final useThreeQuarter = angled && threeQuarter != null;
          final drawing = useThreeQuarter ? threeQuarter.drawing : (side?.drawing ?? drawCar(widget.spec));
          final turn = (useThreeQuarter ? 0.0 : (angled ? -0.49 : 0.0)) + _drag;
          final traced = useThreeQuarter || side != null;
          return GestureDetector(
            onHorizontalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dx / 260).clamp(-0.9, 0.9)),
            onDoubleTap: () => setState(() => _drag = 0),
            child: Stack(fit: StackFit.expand, children: [
              const _Backdrop(),
              Padding(
                padding: _pictureInsets,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0012)
                    ..rotateY(turn),
                  child: CarDrawingView(drawing: drawing, color: const Color(0xD9E6EDF3), strokeWidth: traced ? 1.1 : 1.4),
                ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// A soft studio-floor glow behind a cut-out car.
class _Backdrop extends StatelessWidget {
  const _Backdrop();
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, 0.9),
          radius: 1.1,
          colors: [t.surfaceHigh, t.surface],
        ),
      ),
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.color, required this.demo});
  final Color color;
  final bool demo;
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const _Backdrop(),
        Align(
          alignment: const Alignment(0, 0.75),
          child: Icon(demo ? Icons.science_outlined : Icons.directions_car_filled_rounded, size: 96, color: color.withValues(alpha: 0.35)),
        ),
      ]);
}
