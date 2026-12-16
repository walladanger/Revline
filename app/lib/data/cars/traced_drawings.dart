import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'car_shape.dart';

/// A line drawing traced from a real photo of the model, and the photo's
/// credit (its licence asks for one to be shown).
class TracedDrawing {
  const TracedDrawing(this.drawing, this.credit);
  final CarDrawing drawing;
  final String credit;
}

/// Where the car-drawings workflow publishes drawings: one `<slug>.svg` and
/// `<slug>.json` (credit) per catalogue row.
const tracedDrawingsBase = 'https://github.com/walladanger/Revline/releases/download/car-drawings/';

/// Downloads a model's traced drawing the first time it's needed and keeps
/// it on disk. Nothing is bundled: a car without a published drawing falls
/// back to its shape template.
class TracedDrawings {
  TracedDrawings({this.base = tracedDrawingsBase, Future<Directory> Function()? cacheDir, this.fetch = _httpGet})
      : _cacheDir = cacheDir ?? _defaultDir;

  final String base;
  final Future<Directory> Function() _cacheDir;

  /// GET a URL; null on 404 or any error.
  final Future<String?> Function(Uri) fetch;
  final _memo = <String, Future<TracedDrawing?>>{};

  static Future<Directory> _defaultDir() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'car_drawings'));

  /// The side view, or with [angled] the front three-quarter view.
  Future<TracedDrawing?> drawingFor(CarSpec spec, {bool angled = false}) {
    final name = angled ? '${spec.slug}-34' : spec.slug;
    return _memo.putIfAbsent(name, () => _load(name));
  }

  Future<TracedDrawing?> _load(String slug) async {
    try {
      final dir = await _cacheDir();
      final svgFile = File(p.join(dir.path, '$slug.svg'));
      final creditFile = File(p.join(dir.path, '$slug.json'));
      final miss = File(p.join(dir.path, '$slug.none'));
      String? svg, credit;
      if (await svgFile.exists() && await creditFile.exists()) {
        svg = await svgFile.readAsString();
        credit = await creditFile.readAsString();
      } else {
        if (await miss.exists() && DateTime.now().difference(await miss.lastModified()).inDays < 7) return null;
        svg = await fetch(Uri.parse('$base$slug.svg'));
        credit = svg == null ? null : await fetch(Uri.parse('$base$slug.json'));
        await dir.create(recursive: true);
        if (svg == null || credit == null) {
          await miss.writeAsString('');
          return null;
        }
        await svgFile.writeAsString(svg, flush: true);
        await creditFile.writeAsString(credit, flush: true);
      }
      final d = parseTracedSvg(svg);
      if (d == null) return null;
      return TracedDrawing(d, creditLine(credit));
    } catch (_) {
      // Offline or no storage: the template shows; tried again next launch.
      return null;
    }
  }
}

Future<String?> _httpGet(Uri u) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final rq = await c.getUrl(u);
    final rs = await rq.close().timeout(const Duration(seconds: 20));
    if (rs.statusCode != 200) {
      await rs.drain<void>();
      return null;
    }
    return await rs.transform(utf8.decoder).join();
  } finally {
    c.close(force: true);
  }
}

/// "Jane Doe, CC BY-SA 4.0" from the credit file.
String creditLine(String json) {
  try {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final who = (m['author'] as String? ?? '').trim();
    final lic = (m['license'] as String? ?? '').trim();
    return [if (who.isNotEmpty) who, if (lic.isNotEmpty) lic, 'Wikimedia Commons'].join(', ');
  } catch (_) {
    return 'Wikimedia Commons';
  }
}

/// Reads the tracer's SVG (a viewBox and `M x y L x y …` paths only) into a
/// [CarDrawing] with y pointing up, like the shape templates. Null when the
/// file isn't in that form.
CarDrawing? parseTracedSvg(String svg) {
  final vb = RegExp(r'viewBox="\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*"').firstMatch(svg);
  if (vb == null) return null;
  final w = double.parse(vb[1]!), h = double.parse(vb[2]!);
  final strokes = <Stroke>[];
  for (final d in RegExp(r'\sd="([^"]*)"').allMatches(svg)) {
    for (final part in d[1]!.split('M').skip(1)) {
      final nums = RegExp(r'-?[\d.]+').allMatches(part).map((m) => double.parse(m[0]!)).toList();
      if (nums.length < 4 || nums.length.isOdd) continue;
      strokes.add(Line([for (var i = 0; i < nums.length; i += 2) Pt(nums[i], h - nums[i + 1])]));
    }
  }
  return strokes.isEmpty ? null : CarDrawing(w, h, strokes);
}
