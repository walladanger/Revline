import 'package:revline/version.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A finished export: the zip at [path], [bytes] long, holding [files] entries.
class ExportResult {
  const ExportResult({
    required this.path,
    required this.bytes,
    required this.files,
  });
  final String path;
  final int bytes, files;
}

/// Set [cancelled] to stop an export between two files.
class ExportCancel {
  bool cancelled = false;
}

/// How many `revline-*.zip` files `exports/` keeps.
const keepExportZips = 5;

final _secretKey = RegExp('token|secret', caseSensitive: false);

/// The `backup.json` content: every preference except token and secret keys.
Map<String, Object?> backupJsonFor(SharedPreferences prefs, DateTime now) {
  final out = <String, Object?>{};
  for (final k in prefs.getKeys().toList()..sort()) {
    if (_secretKey.hasMatch(k)) continue;
    out[k] = prefs.get(k);
  }
  return {
    'format': 'revline-backup',
    'version': 1,
    'app': appVersion,
    'exported': now.toUtc().toIso8601String(),
    'prefs': out,
  };
}
