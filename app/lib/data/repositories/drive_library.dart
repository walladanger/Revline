import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/drives/drive_io.dart';

final _log = RevLog.of('drives');

/// One file in the library with its summary.
class DriveEntry {
  DriveEntry(this.file, this.summary);
  final DriveFile file;
  final SessionSummary summary;

  String get path => file.path;
  String get name => file.name;
}

/// Drives of one car, newest first.
class DriveGroup {
  DriveGroup(this.key, this.label, this.entries);
  final String key;
  final String label;
  final List<DriveEntry> entries;
}

/// The drive history: every `.revline` session (and 0.1.x CSV log) in the
/// drives folder, grouped by car. Importing copies a file in; nothing outside
/// the folder is ever changed.
class DriveLibrary extends ChangeNotifier {
  /// [defaultDir] gives the data folder's drives/; null = the old
  /// Documents/Revline/drives.
  DriveLibrary(this._prefs, {Future<String> Function()? defaultDir})
      : _defaultDirFn = defaultDir,
        customDir = _prefs.getString(_dirKey);

  static const _dirKey = 'drivesDir';
  final SharedPreferences _prefs;
  final Future<String> Function()? _defaultDirFn;

  /// Folder picked by the user; null = the default folder. With a data
  /// folder, only desktop honours it (phones choose in Settings → Storage).
  String? customDir;
  String? _defaultDir;

  List<DriveEntry> entries = [];
  bool loading = false;
  bool loadedOnce = false;
  String? error;

  final _summaries = <String, (String stamp, SessionSummary summary)>{};
  final _sessions = <String, (String stamp, DriveSession session)>{};

  // ── which drive is open in the viewer ──
  String? openPath;
  String? comparePath;

  /// Seconds the compared drive is shifted by (positive = later).
  double compareShift = 0;

  Future<String> dir() async {
    final custom = _customAllowed ? customDir : null;
    if (custom != null) return custom;
    final fn = _defaultDirFn;
    return fn != null ? fn() : (_defaultDir ??= await defaultDrivesDir());
  }

  bool get _customAllowed =>
      _defaultDirFn == null ||
      (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS);

  bool get usingDefaultDir => !_customAllowed || customDir == null;

  Future<void> setDir(String? path) async {
    customDir = (path ?? '').isEmpty ? null : path;
    if (customDir == null) {
      await _prefs.remove(_dirKey);
    } else {
      await _prefs.setString(_dirKey, customDir!);
    }
    openPath = null;
    comparePath = null;
    _log.info(customDir == null ? 'drives folder: back to the default' : 'drives folder: $customDir');
    await refresh();
  }

  /// Re-read the folder. Summaries are cached per file and only re-read when
  /// the file changes.
  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final d = await dir();
      final files = await listDriveFiles(d);
      final out = <DriveEntry>[];
      for (final f in files) {
        out.add(DriveEntry(f, await _summary(f)));
      }
      out.sort((a, b) => b.summary.started.compareTo(a.summary.started));
      entries = out;
      final paths = {for (final e in out) e.path};
      _summaries.removeWhere((k, _) => !paths.contains(k));
      _sessions.removeWhere((k, _) => !paths.contains(k));
      if (openPath != null && !paths.contains(openPath)) openPath = null;
      if (comparePath != null && !paths.contains(comparePath)) comparePath = null;
      _log.fine('library: ${out.length} drives in $d');
    } catch (e) {
      error = 'Could not read the drives folder: $e';
      _log.warning(error);
    } finally {
      loading = false;
      loadedOnce = true;
      notifyListeners();
    }
  }

  Future<SessionSummary> _summary(DriveFile f) async {
    final hit = _summaries[f.path];
    if (hit != null && hit.$1 == f.stamp) return hit.$2;
    SessionSummary s;
    try {
      final text = await readText(f.path);
      s = f.isCsv
          ? SessionSummary.scanCsv(text, fileName: f.name, fallbackStart: f.modified)
          : SessionSummary.scan(text);
    } catch (e) {
      s = SessionSummary.failed(startFromFileName(f.name) ?? f.modified, _short(e));
    }
    _summaries[f.path] = (f.stamp, s);
    return s;
  }

  static String _short(Object e) => e.toString().replaceFirst('FormatException: ', '').replaceFirst('Exception: ', '');

  /// Grouped by car: real cars first (newest drive first), then demo, CSV and unknown.
  List<DriveGroup> get groups {
    final by = <String, List<DriveEntry>>{};
    for (final e in entries) {
      by.putIfAbsent(e.summary.error != null ? 'unreadable' : e.summary.carKey, () => []).add(e);
    }
    const tail = ['unknown', 'csv', 'demo', 'unreadable'];
    final keys = by.keys.toList()
      ..sort((a, b) {
        final ta = tail.indexOf(a), tb = tail.indexOf(b);
        if (ta != tb) return ta.compareTo(tb);
        return by[b]!.first.summary.started.compareTo(by[a]!.first.summary.started);
      });
    return [
      for (final k in keys)
        DriveGroup(k, k == 'unreadable' ? 'Could not read' : SessionSummary.carLabelFor(k, by[k]!.first.summary.car.vin), by[k]!),
    ];
  }

  DriveEntry? entry(String? path) {
    if (path == null) return null;
    for (final e in entries) {
      if (e.path == path) return e;
    }
    return null;
  }

  /// Parse a drive (cached while the file is unchanged).
  Future<DriveSession> load(String path) async {
    final e = entry(path);
    final stamp = e?.file.stamp ?? '';
    final hit = _sessions[path];
    if (hit != null && hit.$1 == stamp) return hit.$2;
    final text = await readText(path);
    final name = e?.name ?? path.split(RegExp(r'[\\/]')).last;
    final s = name.toLowerCase().endsWith('.csv')
        ? DriveSession.fromCsv(text, fileName: name, fallbackStart: e?.file.modified)
        : DriveSession.parse(text);
    // Keep the open drive, the compared one and one more.
    while (_sessions.length >= 3) {
      final drop = _sessions.keys.firstWhere((k) => k != openPath && k != comparePath, orElse: () => _sessions.keys.first);
      _sessions.remove(drop);
    }
    _sessions[path] = (stamp, s);
    return s;
  }

  void open(String? path) {
    openPath = path;
    if (comparePath == path) comparePath = null;
    notifyListeners();
  }

  void compare(String? path) {
    comparePath = path == openPath ? null : path;
    compareShift = 0;
    notifyListeners();
  }

  void shiftCompare(double seconds) {
    compareShift = seconds;
    notifyListeners();
  }

  /// Copy files into the drives folder. Returns the imported paths and a
  /// message per file that was not a Revline drive.
  Future<(List<String> imported, List<String> problems)> importFiles(List<String> paths) async {
    final d = await dir();
    final imported = <String>[];
    final problems = <String>[];
    for (final p in paths) {
      final name = p.split(RegExp(r'[\\/]')).last;
      final lower = name.toLowerCase();
      if (!lower.endsWith(sessionExtension) && !lower.endsWith('.csv')) {
        problems.add('$name: not a .revline or .csv file');
        continue;
      }
      try {
        final text = await readText(p);
        if (lower.endsWith('.csv')) {
          SessionSummary.scanCsv(text, fileName: name);
        } else {
          SessionSummary.scan(text);
        }
        imported.add(await importIntoDir(p, d));
      } catch (e) {
        problems.add('$name: ${_short(e)}');
      }
    }
    _log.info('import: ${imported.length} added, ${problems.length} skipped'
        '${problems.isEmpty ? '' : ' (${problems.join('; ')})'}');
    await refresh();
    if (imported.isNotEmpty) open(imported.last);
    return (imported, problems);
  }

  /// A drive as CSV text in the 0.1.x layout (display units via [unitOf]/[convert]).
  /// The caller decides where it goes, so exports never land in the library.
  Future<String> csvFor(String path,
      {String Function(SessionChannel c)? unitOf, double Function(SessionChannel c, double v)? convert}) async {
    final s = await load(path);
    return s.toCsv(unitOf: unitOf, convert: convert);
  }
}
