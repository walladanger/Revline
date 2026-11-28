// Where the Flutter SDK keeps the Material fonts the screenshot tests load.
// Found from the running SDK, so the captures work wherever Flutter is
// installed (Windows PC, CI runner, a Linux box), not only /opt/flutter.
import 'dart:io';

/// `<flutter>/bin/cache/artifacts/material_fonts` of the SDK running the test.
String materialFontsDir() {
  const rel = 'bin/cache/artifacts/material_fonts';
  final candidates = <String>[
    if (Platform.environment['FLUTTER_ROOT'] case final root? when root.isNotEmpty) root,
  ];
  // flutter_tester runs from <flutter>/bin/cache/artifacts/engine/<platform>/.
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    candidates.add(dir.path);
    final up = dir.parent;
    if (up.path == dir.path) break;
    dir = up;
  }
  for (final root in candidates) {
    final fonts = Directory('$root${Platform.pathSeparator}$rel');
    if (fonts.existsSync()) return fonts.path;
  }
  throw StateError('Material fonts not found under the Flutter SDK (tried FLUTTER_ROOT and '
      '${Platform.resolvedExecutable}). Run `flutter precache` and try again.');
}
