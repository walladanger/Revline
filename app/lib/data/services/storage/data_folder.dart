import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_storage.dart' show AndroidStorageInfo, PlatformStorage;
import 'platform_storage.dart' as storage show freeBytes;
import 'storage_ops.dart';

/// The subfolders of the Revline data folder.
enum DataKind {
  drives,
  csv,
  debug,
  exports,
  packs;

  /// The subfolder's name.
  String get folder => name;
}

/// A place the data folder can go, for the first-launch screen and
/// Settings → Storage.
class FolderChoice {
  const FolderChoice({
    required this.path,
    required this.label,
    this.isDefault = false,
    this.writable = true,
    this.freeBytes,
    this.whyNot,
  });

  /// The Revline folder itself (…/Revline); empty for *Choose a folder…*.
  final String path;
  final String label;
  final bool isDefault, writable;
  final int? freeBytes;

  /// Why it can't be used (shown greyed out); null when [writable].
  final String? whyNot;

  /// Desktop *Choose a folder…*: the UI opens a directory picker and passes
  /// `rootFor(picked)` on.
  bool get isPicker => path.isEmpty;

  FolderChoice _asDefault() => FolderChoice(
    path: path,
    label: label,
    isDefault: true,
    writable: writable,
    freeBytes: freeBytes,
    whyNot: whyNot,
  );
}

/// What a move of files did.
class MigrationReport {
  const MigrationReport({
    this.moved = 0,
    this.skipped = 0,
    this.failed = const [],
  });

  final int moved, skipped;

  /// Files that stayed where they were.
  final List<String> failed;

  @override
  String toString() =>
      '$moved moved, $skipped skipped, ${failed.length} failed';
}

enum _Moved { moved, skipped, failed }

/// The one visible Revline folder holding drives/ csv/ debug/ exports/ packs/.
/// Resolves the root (chosen, platform default, or Revline's own folder as
/// the fallback), offers the choices per platform, moves files from 0.1.9 and
/// between roots. The web preview has no folder: root `(memory)`, no-ops.
class DataFolder extends ChangeNotifier {
  DataFolder(this._prefs, {PlatformStorage? platform, StorageOps? ops})
    : _platform = platform ?? PlatformStorage(),
      _ops = ops ?? createStorageOps();

  static const prefRoot = 'dataRoot',
      prefChosen = 'dataRootChosen',
      prefMigrated = 'dataMigratedFrom';

  static const _name = 'Revline';
  static const _writeTimeout = Duration(seconds: 3);
  static const _freeTimeout = Duration(seconds: 2);
  static const _infoTimeout = Duration(seconds: 1);
  static const _listTimeout = Duration(seconds: 5);
  static const _initBudget = Duration(milliseconds: 3500);
  static const _lowSpace = 200 << 20;
  static final _log = RevLog.of('storage');

  final SharedPreferences _prefs;
  final PlatformStorage _platform;
  final StorageOps _ops;
  String? _root, _fallback, _fallbackReason;

  /// What the last [choose] moved from 0.1.9, for the one-time notice.
  MigrationReport? lastMigration;

  String get root => kIsWeb
      ? '(memory)'
      : _root ?? (throw StateError('DataFolder not initialised'));

  bool get chosen => kIsWeb || (_prefs.getBool(prefChosen) ?? false);

  /// Why files go to the fallback folder (the Storage banner); null when fine.
  String? get fallbackReason => _fallbackReason;

  String dir(DataKind k) => p.join(root, k.folder);

  /// [dir], created. When it can't be created the failure is reported and
  /// the same subfolder under the fallback root is returned.
  Future<String> ensure(DataKind k) async {
    final d = dir(k);
    if (kIsWeb) return d;
    try {
      await _ops.ensureDir(d).timeout(_writeTimeout);
      return d;
    } catch (e) {
      if (_inside(_fallback!, d)) rethrow;
      return fallbackFor(k, e);
    }
  }

  /// For a writer whose new file failed to open: reports [error] and returns
  /// `<fallback root>/<k>`, created, to open the file in instead.
  Future<String> fallbackFor(DataKind k, Object error) async {
    reportWriteFailure(k, error);
    final d = p.join(_fallback!, k.folder);
    await _ops.ensureDir(d);
    return d;
  }

  /// Shows the banner and logs a warning; the root stays as it is.
  void reportWriteFailure(DataKind k, Object error) {
    if (kIsWeb) return;
    _fallbackReason = "Couldn't write to ${dir(k)}: $error";
    _log.warning(_fallbackReason);
    notifyListeners();
  }

  /// Resolves the root: the chosen one, else the platform default. A root
  /// that can't be written within 3 s gives way to the fallback, with
  /// [fallbackReason] set. Never asks for a permission; done in about 3.5 s
  /// however slow the storage is.
  Future<void> init() async {
    if (kIsWeb) return;
    final sw = Stopwatch()..start();
    Duration within(Duration max) {
      final left = _initBudget - sw.elapsed;
      return left < max ? left : max;
    }

    final saved = _prefs.getString(prefRoot);
    // The chosen root's check runs alongside the platform lookups.
    final savedOk = saved == null ? null : _writable(saved, _writeTimeout);
    final info = await _androidInfo();
    final fallback = _fallback = await _fallbackRoot(info);
    final candidate = saved ?? await _defaultRoot(info, fallback);
    final ok =
        _same(candidate, fallback) ||
        await (savedOk ?? _writable(candidate, within(_writeTimeout)));
    _root = ok ? candidate : fallback;
    _fallbackReason = ok
        ? null
        : "Couldn't reach $candidate, so Revline is using its own folder "
              '($fallback) for now.';
    if (!ok) _log.warning(_fallbackReason);
    _log.info('data folder: $_root${chosen ? '' : ' (not chosen yet)'}');
    final free = await _free(_root!, within(_freeTimeout));
    if (free != null && free < _lowSpace) {
      _log.warning('only ${free >> 20} MB free in $_root');
    }
    notifyListeners();
  }

  /// `<picked>/Revline`, unless [picked] is already a folder named Revline.
  String rootFor(String picked) {
    final dir = p.normalize(picked);
    return p.basename(dir).toLowerCase() == _name.toLowerCase()
        ? dir
        : p.join(dir, _name);
  }

  /// Uses [root] from now on: saves it, creates the subfolders and moves
  /// files from 0.1.9 ([lastMigration]). May ask for the storage permission
  /// (Android 10 and older). A root that can't be used gives way to the
  /// fallback, with [fallbackReason] set.
  Future<void> choose(String root) async {
    if (kIsWeb) return;
    final info = await _androidInfo();
    final fallback = _fallback ??= await _fallbackRoot(info);
    await _prefs.setString(prefRoot, root);
    await _prefs.setBool(prefChosen, true);
    String? why;
    if (_needsPermission(root, info) &&
        !await _platform.ensureWritePermission()) {
      why =
          'Revline needs the storage permission to use $root, so it is '
          'using its own folder for now.';
    } else if (!_same(root, fallback) &&
        !await _writable(root, _writeTimeout)) {
      why =
          "Couldn't write to $root, so Revline is using its own folder for now.";
    }
    _root = why == null ? root : fallback;
    _fallbackReason = why;
    if (why != null) _log.warning(why);
    _log.info('data folder chosen: $root');
    await _makeSubfolders(_root!);
    lastMigration = await migrateLegacy();
    notifyListeners();
  }

  /// Moves to [newRoot]. With [moveFiles], in two phases so the app never
  /// sits on a root that lacks some of its files:
  /// 1. every file of each subfolder except those in [skip] is copied into
  ///    [newRoot] and size-checked ([onProgress] per file);
  /// 2. if a copy fails, the copies made so far are deleted and nothing
  ///    changes: [root] and [prefRoot] stay, and `failed` lists the file;
  /// 3. otherwise [prefRoot] and [root] switch, then the originals are
  ///    deleted (one that can't be is left with a warning) and the emptied
  ///    old folder is removed.
  /// Without [moveFiles] it only switches. Never throws: an unusable
  /// [newRoot] comes back in `failed`.
  Future<MigrationReport> changeRoot(
    String newRoot, {
    required bool moveFiles,
    Set<String> skip = const {},
    void Function(int done, int total)? onProgress,
  }) async {
    if (kIsWeb) return const MigrationReport();
    final old = root;
    try {
      if (!_same(newRoot, _fallback!) &&
          !await _writable(newRoot, _writeTimeout)) {
        _log.warning("Can't change the data folder to $newRoot: not writable");
        return MigrationReport(failed: [newRoot]);
      }
      await _makeSubfolders(newRoot);
      var skipped = 0;
      final copied = <(String from, String to)>[];
      final move = moveFiles && !_same(old, newRoot);
      if (move) {
        final keep = {for (final s in skip) p.normalize(s)};
        final jobs = <(String, String)>[];
        for (final k in DataKind.values) {
          for (final f in await _ops.files(dir(k))) {
            if (keep.contains(p.normalize(f))) {
              skipped++;
            } else {
              jobs.add((f, p.join(newRoot, k.folder)));
            }
          }
        }
        onProgress?.call(0, jobs.length);
        for (final (i, (from, dir)) in jobs.indexed) {
          try {
            final to = await _target(from, dir);
            if (to == null) {
              skipped++;
            } else {
              await _ops.copy(from, to);
              copied.add((from, to));
            }
          } catch (e) {
            _log.warning("Couldn't copy $from to $newRoot: $e");
            for (final (_, to) in copied) {
              await _deleteOrWarn(to);
            }
            await _removeEmpty(newRoot);
            final report = MigrationReport(skipped: skipped, failed: [from]);
            _log.warning(
              'data folder stays $old: copies in $newRoot removed ($report)',
            );
            return report;
          }
          onProgress?.call(i + 1, jobs.length);
        }
      }
      _root = newRoot;
      _fallbackReason = null;
      await _prefs.setString(prefRoot, newRoot);
      await _prefs.setBool(prefChosen, true);
      if (move) {
        for (final (from, _) in copied) {
          await _deleteOrWarn(from);
        }
        await _removeEmpty(old);
      }
      final report = MigrationReport(moved: copied.length, skipped: skipped);
      _log.info('data folder changed: $old → $newRoot ($report)');
      notifyListeners();
      return report;
    } catch (e) {
      _log.warning('Changing the data folder to $newRoot failed: $e');
      return MigrationReport(failed: [newRoot]);
    }
  }

  /// Size and file count of each subfolder.
  Future<Map<DataKind, (int bytes, int files)>> usage() async {
    if (kIsWeb) return {for (final k in DataKind.values) k: (0, 0)};
    final sizes = await Future.wait([
      for (final k in DataKind.values)
        _ops.usage(dir(k)).timeout(_listTimeout, onTimeout: () => (0, 0)),
    ]);
    return {for (final (i, k) in DataKind.values.indexed) k: sizes[i]};
  }

  /// Free bytes where the root is; null when unknown.
  Future<int?> freeBytes() async => kIsWeb ? null : _free(root, _freeTimeout);

  // ───────────── choices per platform ─────────────

  /// The folders offered per platform (spec §6.1), each with its free space,
  /// or greyed out with the reason. May ask for the storage permission
  /// (Android 10 and older).
  Future<List<FolderChoice>> choices() async {
    if (kIsWeb) return const [];
    final info = await _androidInfo();
    final own = _fallback ??= await _fallbackRoot(info);
    if (_android) return _androidChoices(info, own);
    final docs = p.join((await getApplicationDocumentsDirectory()).path, _name);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return [(await _choice(docs, 'On this device (Files app)'))._asDefault()];
    }
    final d = await _choice(docs, 'Documents');
    return [
      d.writable ? d._asDefault() : d,
      const FolderChoice(path: '', label: 'Choose a folder…'),
    ];
  }

  Future<List<FolderChoice>> _androidChoices(
    AndroidStorageInfo? info,
    String own,
  ) async {
    const ownLabel = "Revline's own folder";
    if (info == null) {
      return [(await _choice(own, ownLabel, trusted: true))._asDefault()];
    }
    final documents = p.join(info.documents, _name);
    final denied =
        _needsPermission(documents, info) &&
            !await _platform.ensureWritePermission()
        ? 'Needs storage permission'
        : null;
    final c = await Future.wait([
      _choice(documents, 'Documents', whyNot: denied),
      _choice(p.join(info.download, _name), 'Download', whyNot: denied),
      _choice(own, ownLabel, trusted: true),
      for (final (i, card) in info.sdCards.indexed)
        _choice(
          p.join(card, _name),
          "Revline's own folder on SD card${i == 0 ? '' : ' ${i + 1}'}",
        ),
    ]);
    final pick = c[0].writable ? 0 : 2;
    return [for (final (i, x) in c.indexed) i == pick ? x._asDefault() : x];
  }

  /// [trusted] folders are Revline's own and skip the write check; free
  /// space is asked only where the check passed.
  Future<FolderChoice> _choice(
    String path,
    String label, {
    bool trusted = false,
    String? whyNot,
  }) async {
    if (whyNot != null) {
      return FolderChoice(
        path: path,
        label: label,
        writable: false,
        whyNot: whyNot,
      );
    }
    if (!trusted && !await _writable(path, _writeTimeout)) {
      return FolderChoice(
        path: path,
        label: label,
        writable: false,
        whyNot: "Can't write to this folder",
      );
    }
    return FolderChoice(
      path: path,
      label: label,
      freeBytes: await _free(path, _freeTimeout),
    );
  }

  /// Android 10 and older need the storage permission for shared folders
  /// (Documents, Download); Revline's own folders never do.
  bool _needsPermission(String path, AndroidStorageInfo? info) {
    if (!_android || info == null || info.sdk > 29) return false;
    final own = [?info.appExternal, ...info.sdCards, ?_fallback];
    return !own.any((o) => _inside(o, path));
  }

  // ───────────── move from 0.1.9 ─────────────

  /// Moves the 0.1.9 files into the root once:
  /// `<app docs>/Revline/drives/*` → drives/,
  /// `<app docs>/Revline/logs/*.csv` → csv/,
  /// `<app support>/packs/*.pack` → packs/.
  /// A file that fails stays put and is listed. Skipped when [prefMigrated]
  /// is set. Never throws.
  Future<MigrationReport> migrateLegacy() async {
    if (kIsWeb || _prefs.getString(prefMigrated) != null) {
      return const MigrationReport();
    }
    var moved = 0, skipped = 0;
    final failed = <String>[];
    try {
      final docs = (await getApplicationDocumentsDirectory()).path;
      final support = (await getApplicationSupportDirectory()).path;
      final legacy = p.join(docs, _name);
      for (final (src, kind, ext) in [
        (p.join(legacy, 'drives'), DataKind.drives, null),
        (p.join(legacy, 'logs'), DataKind.csv, '.csv'),
        (p.join(support, 'packs'), DataKind.packs, '.pack'),
      ]) {
        final target = dir(kind);
        if (_same(src, target)) continue;
        for (final f in await _ops.files(src)) {
          if (ext != null && p.extension(f).toLowerCase() != ext) continue;
          switch (await _moveInto(f, target)) {
            case _Moved.moved:
              moved++;
            case _Moved.skipped:
              skipped++;
            case _Moved.failed:
              failed.add(f);
          }
        }
        await _ops.removeIfEmpty(src);
      }
      if (!_inside(legacy, root)) await _ops.removeIfEmpty(legacy);
      await _prefs.setString(prefMigrated, '0.1.10');
      if (_phone) await _prefs.remove('drivesDir');
    } catch (e) {
      _log.warning('Moving files from 0.1.9 stopped: $e');
    }
    final report = MigrationReport(
      moved: moved,
      skipped: skipped,
      failed: failed,
    );
    _log.info('moved files from 0.1.9 into $root: $report');
    return report;
  }

  /// Moves [from] into [dir], under the name [_target] gives.
  Future<_Moved> _moveInto(String from, String dir) async {
    try {
      final to = await _target(from, dir);
      if (to == null) return _Moved.skipped;
      await _ops.move(from, to);
      return _Moved.moved;
    } catch (e) {
      _log.warning("Couldn't move $from: $e");
      return _Moved.failed;
    }
  }

  /// Where [from] goes in [dir]: its own name, or with " (2)", " (3)" …
  /// added when a different file has it. Null when a file of the same name
  /// and size is already there (taken as already moved).
  Future<String?> _target(String from, String dir) async {
    final size = await _ops.length(from);
    final name = p.basename(from);
    for (var n = 1; ; n++) {
      final to = p.join(
        dir,
        n == 1 ? name : '${p.withoutExtension(name)} ($n)${p.extension(name)}',
      );
      final there = await _ops.length(to);
      if (there == null) return to;
      if (there == size) return null;
    }
  }

  Future<void> _deleteOrWarn(String path) async {
    try {
      await _ops.delete(path);
    } catch (e) {
      _log.warning("Couldn't delete $path: $e");
    }
  }

  // ───────────── helpers ─────────────

  Future<void> _makeSubfolders(String root) async {
    for (final k in DataKind.values) {
      try {
        await _ops.ensureDir(p.join(root, k.folder)).timeout(_writeTimeout);
      } catch (e) {
        _log.warning("Couldn't create ${p.join(root, k.folder)}: $e");
      }
    }
  }

  Future<void> _removeEmpty(String root) async {
    for (final k in DataKind.values) {
      await _ops.removeIfEmpty(p.join(root, k.folder));
    }
    await _ops.removeIfEmpty(root);
  }

  Future<AndroidStorageInfo?> _androidInfo() async => _android
      ? _platform.androidInfo().timeout(_infoTimeout, onTimeout: () => null)
      : null;

  /// Android: Revline's folder in its app storage on internal storage;
  /// elsewhere the app support folder. Always used as is.
  Future<String> _fallbackRoot(AndroidStorageInfo? info) async {
    final ext = _android ? info?.appExternal : null;
    if (ext != null) return p.join(ext, _name);
    return p.join((await getApplicationSupportDirectory()).path, _name);
  }

  Future<String> _defaultRoot(AndroidStorageInfo? info, String fallback) async {
    if (_android) {
      return info == null ? fallback : p.join(info.documents, _name);
    }
    return p.join((await getApplicationDocumentsDirectory()).path, _name);
  }

  Future<bool> _writable(String dir, Duration timeout) async {
    try {
      return await _ops
          .writable(dir, timeout: timeout)
          .timeout(timeout, onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  Future<int?> _free(String path, Duration timeout) =>
      storage.freeBytes(path).timeout(timeout, onTimeout: () => null);

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static bool get _phone =>
      _android || defaultTargetPlatform == TargetPlatform.iOS;

  static String _key(String path) {
    final n = p.normalize(path);
    return defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS
        ? n.toLowerCase()
        : n;
  }

  static bool _same(String a, String b) => _key(a) == _key(b);

  static bool _inside(String parent, String path) =>
      _same(parent, path) || p.isWithin(_key(parent), _key(path));
}
