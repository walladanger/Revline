import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data_folder_moves.dart';
import 'platform_storage.dart' show AndroidStorageInfo, PlatformStorage;
import 'platform_storage.dart' as storage show freeBytes;
import 'storage_ops.dart';

export 'data_folder_moves.dart' show MigrationReport;

/// The subfolders of the Revline data folder.
enum DataKind {
  drives,
  csv,
  debug,
  exports,
  packs,
  terminal;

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
    this.note,
  });

  /// The Revline folder itself (…/Revline); empty for *Choose a folder…*.
  final String path;
  final String label;
  final bool isDefault, writable;
  final int? freeBytes;

  /// Why it can't be used (shown greyed out); null when [writable].
  final String? whyNot;

  /// A caution shown even when the folder can be used (Android: Revline's
  /// own folders are deleted with the app).
  final String? note;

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
    note: note,
  );

  FolderChoice _maybeOwn(bool own) => own ? _withNote(ownFolderNote) : this;

  FolderChoice _withNote(String n) => FolderChoice(
    path: path,
    label: label,
    isDefault: isDefault,
    writable: writable,
    freeBytes: freeBytes,
    whyNot: whyNot,
    note: n,
  );

  /// One line for the log: `Documents ok, 12.3 GB free` / `Download greyed out: …`.
  String get logLine => isPicker
      ? 'Choose a folder…'
      : '$label ${writable ? 'ok${freeBytes == null ? '' : ', ${(freeBytes! / (1 << 30)).toStringAsFixed(1)} GB free'}' : 'greyed out: $whyNot'}'
          '${isDefault ? ' (default)' : ''}';
}

/// Shown on Revline's own folders on Android, in the choices and the notice.
const ownFolderNote = 'Android deletes this folder if Revline is uninstalled';

/// The one visible Revline folder holding drives/ csv/ debug/ exports/ packs/.
/// Resolves the root (chosen, platform default, or Revline's own folder as
/// the fallback), offers the choices per platform, moves files from 0.1.9,
/// back from the fallback and between roots (the moves themselves are in
/// `data_folder_moves.dart`). The web preview has no folder: root
/// `(memory)`, no-ops.
class DataFolder extends ChangeNotifier {
  DataFolder(this._prefs, {PlatformStorage? platform, StorageOps? ops})
    : _platform = platform ?? PlatformStorage(),
      _ops = ops ?? createStorageOps() {
    _moves = FolderMoves(_ops);
  }

  static const prefRoot = 'dataRoot',
      prefChosen = 'dataRootChosen',
      prefMigrated = 'dataMigratedFrom',
          /// Set when files may have been written to the fallback as a fallback
          /// (the chosen root failed, or a writer used [fallbackFor]); only then
          /// does a launch on a reachable root move them back.
          prefFallbackUsed =
          'dataFallbackUsed';

  static const _name = 'Revline';
  static const _writeTimeout = Duration(seconds: 3);
  static const _freeTimeout = Duration(seconds: 2);
  static const _infoTimeout = Duration(seconds: 1);
  static const _listTimeout = Duration(seconds: 5);
  static const _initBudget = Duration(milliseconds: 3500);
  static const _lowSpace = 200 << 20;
  static final _folders = [for (final k in DataKind.values) k.folder];
  static final _log = RevLog.of('storage');

  final SharedPreferences _prefs;
  final PlatformStorage _platform;
  final StorageOps _ops;
  late final FolderMoves _moves;
  String? _root, _fallback, _fallbackReason;

  /// Moves started by [init] run here, one after another, off its path.
  Future<void> _background = Future<void>.value();

  /// A writer used [fallbackFor] in this run: its files may still be open,
  /// so no reclaim starts in the background and none clears the flag.
  bool _fellBackThisRun = false;

  /// What the last 0.1.9 move did, for the one-time notice.
  MigrationReport? lastMigration;

  /// Completes when the moves [init] started in the background are done.
  Future<void> get settled => _background;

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
      if (isInside(_fallback!, d)) rethrow;
      return fallbackFor(k, e);
    }
  }

  /// For a writer whose new file failed to open: reports [error] and returns
  /// `<fallback root>/<k>`, created, to open the file in instead.
  Future<String> fallbackFor(DataKind k, Object error) async {
    reportWriteFailure(k, error);
    _fellBackThisRun = true;
    await _prefs.setBool(prefFallbackUsed, true);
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

  /// Resolves the root: the chosen one, else the platform default. A chosen
  /// root that isn't there (never recreated here, so an unmounted share
  /// can't pass) or can't be written within 3 s gives way to the fallback,
  /// with [fallbackReason] set. Never asks for a permission; done in about
  /// 3.5 s however slow the storage is. On a reachable root, files written
  /// to the fallback as a fallback ([prefFallbackUsed]) are moved back
  /// afterwards, without delaying this.
  Future<void> init() async {
    if (kIsWeb) return;
    final sw = Stopwatch()..start();
    Duration within(Duration max) {
      final left = _initBudget - sw.elapsed;
      return left < max ? left : max;
    }

    final saved = _prefs.getString(prefRoot);
    final reclaim = _prefs.getBool(prefFallbackUsed) ?? false;
    // The chosen root's check runs alongside the platform lookups.
    final savedCheck = saved == null
        ? null
        : _problem(saved, _writeTimeout, mustExist: true);
    final info = await _androidInfo();
    final fallback = _fallback = await _fallbackRoot(info);
    final candidate = saved ?? await _defaultRoot(info, fallback);
    final problem = samePath(candidate, fallback)
        ? null
        : await (savedCheck ?? _problem(candidate, within(_writeTimeout)));
    _root = problem == null ? candidate : fallback;
    _fallbackReason = problem == null
        ? null
        : '$problem, so Revline is using its own folder ($fallback) for now.';
    if (problem != null) {
      _log.warning(_fallbackReason);
      if (saved != null) await _prefs.setBool(prefFallbackUsed, true);
    }
    _log.info('data folder: $_root${chosen ? '' : ' (not chosen yet)'}');
    final free = await _free(_root!, within(_freeTimeout));
    if (free != null && free < _lowSpace) {
      _log.warning('only ${free >> 20} MB free in $_root');
    }
    if (problem == null && !samePath(candidate, fallback)) {
      unawaited(_serial(() => _settle(reclaim: reclaim)));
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
  /// fallback, with [fallbackReason] set; the 0.1.9 move is then not marked
  /// done, so it runs again once the chosen folder works.
  Future<void> choose(String root) async {
    if (kIsWeb) return;
    await _background;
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
    } else if (!samePath(root, fallback)) {
      final problem = await _problem(root, _writeTimeout);
      if (problem != null) {
        why = '$problem, so Revline is using its own folder for now.';
      }
    }
    _root = why == null ? root : fallback;
    _fallbackReason = why;
    if (why != null) {
      _log.warning(why);
      await _prefs.setBool(prefFallbackUsed, true);
    } else if (samePath(root, fallback)) {
      // Picked on purpose: what is in the fallback now belongs to the root.
      await _prefs.remove(prefFallbackUsed);
    }
    _log.info('data folder chosen: $root');
    await _makeSubfolders(_root!);
    lastMigration = await _migrate(mark: why == null);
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
    await _background;
    final old = root;
    try {
      if (!samePath(newRoot, _fallback!)) {
        final problem = await _problem(newRoot, _writeTimeout);
        if (problem != null) {
          _log.warning("Can't change the data folder to $newRoot: $problem");
          return MigrationReport(failed: [newRoot]);
        }
      }
      await _makeSubfolders(newRoot);
      var skipped = 0;
      var copied = const <(String, String)>[];
      final move = moveFiles && !samePath(old, newRoot);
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
        final r = await _moves.copyAll(jobs, onProgress: onProgress);
        skipped += r.skipped;
        if (r.failed != null) {
          await _moves.removeEmpty(newRoot, _folders);
          final report = MigrationReport(skipped: skipped, failed: [r.failed!]);
          _log.warning(
            'data folder stays $old: copies in $newRoot removed ($report)',
          );
          return report;
        }
        copied = r.copied;
      }
      _root = newRoot;
      _fallbackReason = null;
      await _prefs.setString(prefRoot, newRoot);
      await _prefs.setBool(prefChosen, true);
      if (samePath(old, _fallback!) || samePath(newRoot, _fallback!)) {
        // The user decided about the fallback's files (moved, left or
        // made them the root's), so a later launch must not move them.
        await _prefs.remove(prefFallbackUsed);
      }
      if (move) {
        await _moves.deleteAll([for (final (from, _) in copied) from]);
        await _moves.removeEmpty(old, _folders);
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
      return [(await _choice(own, ownLabel, trusted: true))._asDefault()._withNote(ownFolderNote)];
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
    final out = [
      for (final (i, x) in c.indexed)
        // Revline's own folders (internal, SD cards) go with the app.
        (i == pick ? x._asDefault() : x)._maybeOwn(i >= 2),
    ];
    // Which folders were offered and why any was greyed out: the only trace
    // of why a phone ended up where it did.
    _log.info('folder choices: ${out.map((x) => x.logLine).join(' · ')}');
    return out;
  }

  // ───────────── own folder on Android: deleted with the app ─────────────

  static const prefOwnFolderNotice = 'ownFolderNoticeShown';

  /// Android: true when the data folder is one of Revline's own folders
  /// (internal or SD card), which Android deletes with the app.
  Future<bool> rootDeletedOnUninstall() async {
    if (kIsWeb || !_android || _root == null) return false;
    final info = await _androidInfo();
    final own = [?info?.appExternal, ...?info?.sdCards, ?_fallback];
    return own.any((o) => isInside(o, root));
  }

  /// The one-time "your files are in Revline's own folder" notice was shown.
  bool get ownFolderNoticeShown => _prefs.getBool(prefOwnFolderNotice) ?? false;
  Future<void> markOwnFolderNoticeShown() => _prefs.setBool(prefOwnFolderNotice, true);

  /// Android's shared Documents choice (writable or greyed out), or null
  /// elsewhere.
  Future<FolderChoice?> documentsChoice() async {
    if (!_android) return null;
    for (final c in await choices()) {
      if (c.label == 'Documents') return c;
    }
    return null;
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
    if (!trusted && await _problem(path, _writeTimeout) != null) {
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
    return !own.any((o) => isInside(o, path));
  }

  // ───────────── moves from 0.1.9 and from the fallback ─────────────

  /// Moves the 0.1.9 files into the root once:
  /// `<app docs>/Revline/drives/*` → drives/,
  /// `<app docs>/Revline/logs/*.csv` → csv/,
  /// `<app support>/packs/*.pack` → packs/.
  /// A file that fails stays put and is listed. Skipped when [prefMigrated]
  /// is set. Never throws.
  Future<MigrationReport> migrateLegacy() => _migrate(mark: true);

  /// Moves files written to the fallback (while the root was unreachable or
  /// failing) into the same subfolders of the root, with the 0.1.9 move's
  /// naming and skip rules, whether or not [prefFallbackUsed] is set; with
  /// no failures (and no fallback write in this run) it clears that pref.
  /// [init] starts this on a reachable root when the pref was set at launch;
  /// this waits for that run. Never throws.
  Future<MigrationReport> reclaimFallback() => _serial(_reclaim);

  /// [mark] false: the move is left to run again (the root fell back).
  Future<MigrationReport> _migrate({required bool mark}) async {
    if (kIsWeb || _prefs.getString(prefMigrated) != null) {
      return const MigrationReport();
    }
    var report = const MigrationReport();
    try {
      final docs = (await getApplicationDocumentsDirectory()).path;
      final support = (await getApplicationSupportDirectory()).path;
      final legacy = p.join(docs, _name);
      final sources = <String>[];
      final jobs = <(String, String)>[];
      for (final (src, kind, ext) in [
        (p.join(legacy, 'drives'), DataKind.drives, null),
        (p.join(legacy, 'logs'), DataKind.csv, '.csv'),
        (p.join(support, 'packs'), DataKind.packs, '.pack'),
      ]) {
        final target = dir(kind);
        if (samePath(src, target)) continue;
        sources.add(src);
        for (final f in await _ops.files(src)) {
          if (ext == null || p.extension(f).toLowerCase() == ext) {
            jobs.add((f, target));
          }
        }
      }
      report = await _moves.moveAll(jobs);
      for (final s in sources) {
        await _ops.removeIfEmpty(s);
      }
      if (!isInside(legacy, root)) await _ops.removeIfEmpty(legacy);
      if (mark) {
        await _prefs.setString(prefMigrated, '0.1.10');
        if (_phone) await _prefs.remove('drivesDir');
      }
    } catch (e) {
      _log.warning('Moving files from 0.1.9 stopped: $e');
    }
    _log.info(
      'moved files from 0.1.9 into $root: $report'
      '${mark ? '' : ' (runs again once the chosen folder works)'}',
    );
    return report;
  }

  Future<MigrationReport> _reclaim() async {
    final fallback = _fallback, root = _root;
    if (kIsWeb ||
        fallback == null ||
        root == null ||
        isInside(fallback, root) ||
        isInside(root, fallback)) {
      return const MigrationReport();
    }
    try {
      final jobs = [
        for (final k in DataKind.values)
          for (final f in await _ops.files(p.join(fallback, k.folder)))
            (f, dir(k)),
      ];
      final report = jobs.isEmpty
          ? const MigrationReport()
          : await _moves.moveAll(jobs);
      if (report.failed.isEmpty && !_fellBackThisRun) {
        await _prefs.remove(prefFallbackUsed);
      }
      if (jobs.isEmpty) return report;
      await _moves.removeEmpty(fallback, _folders);
      _log.info(
        'moved ${report.moved} files back from the fallback folder '
        '$fallback into $root ($report)',
      );
      return report;
    } catch (e) {
      _log.warning('Moving files back from the fallback folder stopped: $e');
      return const MigrationReport();
    }
  }

  /// After [init] on a reachable root: the 0.1.9 move if an earlier
  /// [choose] had to leave it, then, when [reclaim] (the flag as it was at
  /// launch), the files written to the fallback as a fallback. A former
  /// root the user left (Start empty) is not touched.
  Future<void> _settle({required bool reclaim}) async {
    if (chosen && _prefs.getString(prefMigrated) == null) {
      lastMigration = await _migrate(mark: true);
    }
    if (reclaim && !_fellBackThisRun) await _reclaim();
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final done = _background.then((_) => op());
    _background = done.then((_) {}, onError: (Object _) {});
    return done;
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

  /// Null when [dir] can be written within [timeout], else why not. With
  /// [mustExist] a missing folder fails instead of being created.
  Future<String?> _problem(
    String dir,
    Duration timeout, {
    bool mustExist = false,
  }) async {
    Future<String?> check() async {
      if (mustExist && !await _ops.dirExists(dir)) {
        return "$dir isn't there (drive or share not connected?)";
      }
      return await _ops.writable(dir, timeout: timeout)
          ? null
          : "Couldn't write to $dir";
    }

    try {
      return await check().timeout(
        timeout,
        onTimeout: () => "Couldn't reach $dir",
      );
    } catch (_) {
      return "Couldn't reach $dir";
    }
  }

  Future<int?> _free(String path, Duration timeout) =>
      storage.freeBytes(path).timeout(timeout, onTimeout: () => null);

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static bool get _phone =>
      _android || defaultTargetPlatform == TargetPlatform.iOS;
}
