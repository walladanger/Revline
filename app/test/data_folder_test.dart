import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/data/services/storage/platform_storage.dart';
import 'package:revline/data/services/storage/storage_ops.dart';
// The analyzer resolves conditional exports to the stub; tests run on dart:io.
import 'package:revline/data/services/storage/storage_ops_io.dart'
    show IoStorageOps;
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_io.dart';

/// Real file operations, except that [move] and [copy] fail for files named
/// [failOn], [delete] fails for files named [failDelete], [writable] says
/// no below any of [unwritable], and moves wait for [gate].
class _FaultyOps extends IoStorageOps {
  _FaultyOps({
    this.failOn,
    this.failDelete,
    this.unwritable = const [],
    this.gate,
  });
  final String? failOn, failDelete;
  final List<String> unwritable;
  final Future<void>? gate;

  @override
  Future<void> move(String from, String to) async {
    await gate;
    if (p.basename(from) == failOn) {
      throw FileSystemException('disk said no', from);
    }
    return super.move(from, to);
  }

  @override
  Future<void> copy(String from, String to) async {
    if (p.basename(from) == failOn) {
      throw FileSystemException('disk said no', from);
    }
    return super.copy(from, to);
  }

  @override
  Future<void> delete(String path) async {
    if (p.basename(path) == failDelete) {
      throw FileSystemException('file is locked', path);
    }
    return super.delete(path);
  }

  @override
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (unwritable.any((u) => p.isWithin(u, dir) || p.equals(u, dir))) {
      return false;
    }
    return super.writable(dir, timeout: timeout);
  }
}

/// A NAS that never answers: neither a look at the folder nor the write
/// check ever completes.
class _HangingOps extends IoStorageOps {
  @override
  Future<bool> dirExists(String dir) => Completer<bool>().future;

  @override
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  }) => Completer<bool>().future;
}

/// Another volume: rename fails as with EXDEV; with [short] the copy comes
/// out half the size.
class _OtherVolumeOps extends IoStorageOps {
  _OtherVolumeOps({this.short = false});
  final bool short;
  var renames = 0, copies = 0;

  @override
  Future<void> renameFile(File file, String to) async {
    renames++;
    throw FileSystemException(
      'Cannot rename file',
      file.path,
      const OSError('Invalid cross-device link', 18),
    );
  }

  @override
  Future<void> copyFile(File file, String to) async {
    copies++;
    if (!short) return super.copyFile(file, to);
    final bytes = await file.readAsBytes();
    await File(to).writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
  }
}

Future<void> waitFor(
  bool Function() ok, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tmp;
  late String docs, support, sd, sd1;
  late int sdk;
  late bool permission;
  late int free;
  final calls = <String>[];
  final records = <LogRecord>[];
  StreamSubscription<LogRecord>? sub;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('revline_folder');
    docs = p.join(tmp.path, 'docs');
    support = p.join(tmp.path, 'support');
    sd = p.join(tmp.path, 'sd');
    sd1 = p.join(tmp.path, 'sd1');
    sdk = 34;
    permission = false;
    free = 1 << 30;
    calls.clear();
    records.clear();
    sub = Logger.root.onRecord.listen(records.add);
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(
      pathChannel,
      (c) async => switch (c.method) {
        'getApplicationDocumentsDirectory' => docs,
        'getApplicationSupportDirectory' => support,
        _ => p.join(tmp.path, 'other'),
      },
    );
    messenger.setMockMethodCallHandler(PlatformStorage.channel, (c) async {
      calls.add(c.method);
      switch (c.method) {
        case 'info':
          return {
            'sdk': sdk,
            'manufacturer': 'Google',
            'model': 'Pixel 7',
            'documents': p.join(sd, 'Documents'),
            'download': p.join(sd, 'Download'),
            'appExternal': p.join(sd, 'Android', 'data', 'x', 'files'),
            'sdCards': [p.join(sd1, 'Android', 'data', 'x', 'files')],
          };
        case 'checkWritePermission':
          return permission;
        case 'requestWritePermission':
          return permission;
        case 'free':
          return free;
      }
      return null;
    });
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    Logger.root.level = Level.INFO;
    await sub?.cancel();
    messenger.setMockMethodCallHandler(pathChannel, null);
    messenger.setMockMethodCallHandler(PlatformStorage.channel, null);
    await removeTree(tmp);
  });

  Future<DataFolder> folder({StorageOps? ops}) async {
    final f = DataFolder(await SharedPreferences.getInstance(), ops: ops);
    await f.init();
    return f;
  }

  void put(String path, String text) =>
      (File(path)..parent.createSync(recursive: true)).writeAsStringSync(text);

  List<String> names(String dir) => Directory(dir).existsSync()
      ? (Directory(dir).listSync().map((e) => p.basename(e.path)).toList()
          ..sort())
      : const [];

  Iterable<LogRecord> warnings() => records.where(
    (r) => r.level == Level.WARNING && r.loggerName == 'revline.storage',
  );

  test('android default and choices', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    free = 150 << 20;
    final f = await folder();
    expect(f.root, p.join(sd, 'Documents', 'Revline'));
    expect(f.chosen, isFalse);
    expect(f.fallbackReason, isNull);
    expect(f.dir(DataKind.csv), p.join(sd, 'Documents', 'Revline', 'csv'));
    expect(
      warnings().map((r) => r.message),
      contains(contains('150 MB free')),
      reason: 'under 200 MB free is a warning at init',
    );

    final c = await f.choices();
    expect(c.map((x) => x.label), [
      'Documents',
      'Download',
      "Revline's own folder",
      "Revline's own folder on SD card",
    ]);
    expect(c.map((x) => x.path), [
      p.join(sd, 'Documents', 'Revline'),
      p.join(sd, 'Download', 'Revline'),
      p.join(sd, 'Android', 'data', 'x', 'files', 'Revline'),
      p.join(sd1, 'Android', 'data', 'x', 'files', 'Revline'),
    ]);
    expect(c.map((x) => x.isDefault), [true, false, false, false]);
    expect(c.map((x) => x.writable), everyElement(isTrue));
    expect(c.map((x) => x.whyNot), everyElement(isNull));
    expect(c.map((x) => x.freeBytes), everyElement(150 << 20));
    expect(calls, isNot(contains('requestWritePermission')));
  });

  test('iOS: one choice; linux: Documents + picker', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final ios = await folder();
    expect(ios.root, p.join(docs, 'Revline'));
    final one = await ios.choices();
    expect(one, hasLength(1));
    expect(one.single.path, p.join(docs, 'Revline'));
    expect(one.single.isDefault, isTrue);
    expect(one.single.writable, isTrue);
    expect(one.single.freeBytes, 1 << 30);

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final linux = await folder();
    expect(linux.root, p.join(docs, 'Revline'));
    final two = await linux.choices();
    expect(two.map((c) => c.label), ['Documents', 'Choose a folder…']);
    expect(two.first.path, p.join(docs, 'Revline'));
    expect(two.first.isDefault, isTrue);
    expect(two.first.writable, isTrue);
    expect(two.first.freeBytes, greaterThan(0));
    expect(two.last.isPicker, isTrue);
    expect(two.last.isDefault, isFalse);
  });

  test('chosen root persists across init', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final prefs = await SharedPreferences.getInstance();
    expect(
      () => DataFolder(prefs).dir(DataKind.drives),
      throwsStateError,
      reason: 'dir() needs init()',
    );

    final f = await folder();
    final mine = p.join(tmp.path, 'nas', 'Revline');
    var notified = 0;
    f.addListener(() => notified++);
    await f.choose(mine);
    expect(f.root, mine);
    expect(f.chosen, isTrue);
    expect(notified, greaterThan(0));
    expect(names(mine), ['csv', 'debug', 'drives', 'exports', 'packs', 'terminal']);
    expect(prefs.getString(DataFolder.prefRoot), mine);
    expect(prefs.getBool(DataFolder.prefChosen), isTrue);
    expect(
      records.where((r) => r.level == Level.INFO).map((r) => r.message),
      contains(contains(mine)),
    );

    final again = await folder();
    expect(again.root, mine);
    expect(again.chosen, isTrue);
    expect(again.fallbackReason, isNull);
    expect(again.dir(DataKind.packs), p.join(mine, 'packs'));
    expect(await again.ensure(DataKind.exports), p.join(mine, 'exports'));
  });

  test('unreachable root at launch → fallback within 3 s, banner reason, warning logged', () async {
    // Desktop with a NAS that never answers.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final nas = p.join(tmp.path, 'nas', 'Revline');
    SharedPreferences.setMockInitialValues({
      DataFolder.prefRoot: nas,
      DataFolder.prefChosen: true,
    });
    final sw = Stopwatch()..start();
    final f = await folder(ops: _HangingOps());
    expect(sw.elapsed, lessThan(const Duration(seconds: 4)));
    expect(f.root, p.join(support, 'Revline'));
    expect(f.chosen, isTrue);
    expect(f.fallbackReason, contains(nas));
    expect(warnings().map((r) => r.message), contains(contains(nas)));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(DataFolder.prefRoot),
      nas,
      reason: 'the choice is kept for when the folder is back',
    );
    expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);

    // Android with the SD card removed: Revline's own folder on internal storage.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final card = p.join(sd1, 'Android', 'data', 'x', 'files', 'Revline');
    Directory(card).createSync(recursive: true);
    SharedPreferences.setMockInitialValues({
      DataFolder.prefRoot: card,
      DataFolder.prefChosen: true,
    });
    records.clear();
    final a = await folder(ops: _FaultyOps(unwritable: [sd1]));
    expect(a.root, p.join(sd, 'Android', 'data', 'x', 'files', 'Revline'));
    expect(a.fallbackReason, contains(card));
    expect(warnings(), isNotEmpty);
    expect(calls, isNot(contains('requestWritePermission')));
  });

  test('android 9, permission denied → Documents greyed with reason, default = own folder', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    sdk = 28;
    permission = false;
    final f = await folder();
    expect(
      calls,
      isNot(contains('requestWritePermission')),
      reason: 'init never asks',
    );

    final c = await f.choices();
    expect(calls, contains('requestWritePermission'));
    final byLabel = {for (final x in c) x.label: x};
    for (final shared in ['Documents', 'Download']) {
      expect(byLabel[shared]!.writable, isFalse);
      expect(byLabel[shared]!.whyNot, 'Needs storage permission');
      expect(byLabel[shared]!.isDefault, isFalse);
      expect(byLabel[shared]!.freeBytes, isNull);
    }
    final own = byLabel["Revline's own folder"]!;
    expect(own.isDefault, isTrue);
    expect(own.writable, isTrue);
    expect(own.path, p.join(sd, 'Android', 'data', 'x', 'files', 'Revline'));
    expect(byLabel["Revline's own folder on SD card"]!.writable, isTrue);

    // Choosing Documents anyway asks again, and lands in the own folder.
    await f.choose(p.join(sd, 'Documents', 'Revline'));
    expect(f.root, own.path);
    expect(f.fallbackReason, contains('permission'));

    // With the permission granted, Documents is the default again.
    permission = true;
    final granted = await f.choices();
    expect(granted.first.label, 'Documents');
    expect(granted.first.writable, isTrue);
    expect(granted.first.isDefault, isTrue);
  });

  test('migrateLegacy moves drives, csv, packs; same-path no-op; failing file stays; second run no-op', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final legacyDrives = p.join(docs, 'Revline', 'drives');
    final legacyLogs = p.join(docs, 'Revline', 'logs');
    final legacyPacks = p.join(support, 'packs');
    put(p.join(legacyDrives, 'a.revline'), 'drive a');
    put(p.join(legacyDrives, 'old.csv'), 'time_s,rpm\n0,800\n');
    put(p.join(legacyDrives, 'clash.revline'), 'a longer drive');
    put(p.join(legacyDrives, 'same.revline'), 'xx');
    put(p.join(legacyLogs, 'l1.csv'), 'time_s\n');
    put(p.join(legacyPacks, 'revline-vag.pack'), 'pack');
    put(p.join(legacyPacks, 'broken.pack'), 'bad');

    final f = await folder(ops: _FaultyOps(failOn: 'broken.pack'));
    final root = f.root;
    expect(root, p.join(sd, 'Documents', 'Revline'));
    put(p.join(root, 'drives', 'clash.revline'), 'short');
    put(p.join(root, 'drives', 'same.revline'), 'yy');

    final r = await f.migrateLegacy();
    expect(r.moved, 5);
    expect(r.skipped, 1, reason: 'same.revline: same size already there');
    expect(r.failed, [p.join(legacyPacks, 'broken.pack')]);

    expect(names(p.join(root, 'drives')), [
      'a.revline',
      'clash (2).revline',
      'clash.revline',
      'old.csv',
      'same.revline',
    ]);
    expect(File(p.join(root, 'drives', 'a.revline')).readAsStringSync(), 'drive a');
    expect(File(p.join(root, 'drives', 'clash.revline')).readAsStringSync(), 'short');
    expect(
      File(p.join(root, 'drives', 'clash (2).revline')).readAsStringSync(),
      'a longer drive',
    );
    expect(names(p.join(root, 'csv')), ['l1.csv']);
    expect(names(p.join(root, 'packs')), ['revline-vag.pack']);
    expect(names(legacyDrives), ['same.revline']);
    expect(
      Directory(legacyLogs).existsSync(),
      isFalse,
      reason: 'empty legacy folder removed',
    );
    expect(names(legacyPacks), ['broken.pack'], reason: 'failed file stays');
    expect(warnings().map((r) => r.message), contains(contains('broken')));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(DataFolder.prefMigrated), '0.1.10');

    final again = await f.migrateLegacy();
    expect(again.moved, 0);
    expect(again.skipped, 0);
    expect(again.failed, isEmpty);
    expect(names(legacyPacks), ['broken.pack']);

    // Desktop: the default root is Documents/Revline, so drives/ is already
    // in place; only the CSVs move.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    docs = p.join(tmp.path, 'docs2');
    support = p.join(tmp.path, 'support2');
    SharedPreferences.setMockInitialValues({});
    put(p.join(docs, 'Revline', 'drives', 'keep.revline'), 'kept');
    put(p.join(docs, 'Revline', 'logs', 'l2.csv'), 'time_s\n');
    final d = await folder();
    expect(d.root, p.join(docs, 'Revline'));
    final same = await d.migrateLegacy();
    expect(same.moved, 1);
    expect(same.skipped, 0);
    expect(same.failed, isEmpty);
    expect(names(p.join(docs, 'Revline', 'drives')), ['keep.revline']);
    expect(names(p.join(docs, 'Revline', 'csv')), ['l2.csv']);
    expect(Directory(p.join(docs, 'Revline', 'logs')).existsSync(), isFalse);
    expect(Directory(p.join(docs, 'Revline')).existsSync(), isTrue);
  });

  test('migrateLegacy on android clears drivesDir', () async {
    for (final (platform, cleared) in [
      (TargetPlatform.android, true),
      (TargetPlatform.iOS, true),
      (TargetPlatform.linux, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      SharedPreferences.setMockInitialValues({'drivesDir': '/mnt/nas/drives'});
      final f = await folder();
      await f.migrateLegacy();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('drivesDir'),
        cleared ? isNull : '/mnt/nas/drives',
        reason: platform.name,
      );
      expect(prefs.getString(DataFolder.prefMigrated), '0.1.10');
    }
  });

  test('changeRoot move / start empty / skip set / progress', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    Logger.root.level = Level.ALL;
    final prefs = await SharedPreferences.getInstance();
    void fill(String root, {bool current = false}) {
      put(p.join(root, 'drives', 'd.revline'), 'drive');
      put(p.join(root, 'csv', 'c.csv'), 'csv');
      put(p.join(root, 'debug', 'old.log'), 'old');
      if (current) put(p.join(root, 'debug', 'current.log'), 'current');
      put(p.join(root, 'exports', 'e.zip'), 'zip');
      put(p.join(root, 'packs', 'p.pack'), 'pack');
    }

    Map<String, List<String>> tree(String root) => {
      for (final k in DataKind.values) k.folder: names(p.join(root, k.folder)),
    };
    const full = {
      'drives': ['d.revline'],
      'csv': ['c.csv'],
      'debug': ['old.log'],
      'exports': ['e.zip'],
      'packs': ['p.pack'],
      'terminal': [],
    };

    // Move, skipping the log that is being written.
    final f = await folder();
    final a = p.join(tmp.path, 'A', 'Revline');
    await f.choose(a);
    fill(a, current: true);
    final b = p.join(tmp.path, 'B', 'Revline');
    final progress = <(int, int)>[];
    final r = await f.changeRoot(
      b,
      moveFiles: true,
      skip: {p.join(a, 'debug', 'current.log')},
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(r.moved, 5);
    expect(r.skipped, 1);
    expect(r.failed, isEmpty);
    expect(progress, [for (var i = 0; i <= 5; i++) (i, 5)]);
    expect(f.root, b);
    expect(prefs.getString(DataFolder.prefRoot), b);
    expect(tree(b), full);
    expect(names(a), ['debug'], reason: 'emptied subfolders are removed');
    expect(names(p.join(a, 'debug')), ['current.log']);
    expect(
      records
          .where(
            (r) => r.level == Level.FINE && r.loggerName == 'revline.storage',
          )
          .map((r) => r.message),
      containsAll([
        contains('copied ${p.join(a, 'drives', 'd.revline')}'),
        contains('deleted ${p.join(a, 'drives', 'd.revline')}'),
      ]),
      reason: 'each copy and delete is logged at FINE',
    );
    expect(
      records.where((r) => r.level == Level.INFO).map((r) => r.message),
      contains(allOf(contains(b), contains('5 moved'))),
    );

    // A failing copy: the copies already made are deleted, nothing switches.
    final g = await folder(ops: _FaultyOps(failOn: 'c.csv'));
    expect(g.root, b);
    final d = p.join(tmp.path, 'D', 'Revline');
    final failed = await g.changeRoot(
      d,
      moveFiles: true,
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(failed.moved, 0);
    expect(failed.failed, [p.join(b, 'csv', 'c.csv')]);
    expect(progress.last, (
      1,
      5,
    ), reason: 'd.revline was copied before c.csv failed');
    expect(g.root, b);
    expect(prefs.getString(DataFolder.prefRoot), b);
    expect(tree(b), full, reason: 'the old root keeps every file');
    expect(
      tree(d).values.expand((x) => x),
      isEmpty,
      reason: 'no copies left in the new root',
    );
    expect(warnings().map((r) => r.message), contains(contains('c.csv')));

    // All copies succeed but one original can't be deleted: still a move;
    // the orphan stays with a warning.
    final h = await folder(ops: _FaultyOps(failDelete: 'e.zip'));
    final c = p.join(tmp.path, 'C', 'Revline');
    records.clear();
    final orphan = await h.changeRoot(c, moveFiles: true);
    expect(orphan.moved, 5);
    expect(orphan.failed, isEmpty);
    expect(h.root, c);
    expect(prefs.getString(DataFolder.prefRoot), c);
    expect(tree(c), full);
    expect(names(b), ['exports']);
    expect(names(p.join(b, 'exports')), ['e.zip']);
    expect(warnings().map((r) => r.message), contains(contains('e.zip')));

    // A clean move (no faults): the old root is emptied and removed.
    final k = await folder();
    expect(k.root, c);
    final e = p.join(tmp.path, 'E', 'Revline');
    final clean = await k.changeRoot(e, moveFiles: true);
    expect(clean.moved, 5);
    expect(tree(e), full);
    expect(
      Directory(c).existsSync(),
      isFalse,
      reason: 'empty old root removed',
    );
    expect(prefs.getString(DataFolder.prefRoot), e);

    // Start empty: nothing moves, the new root has empty subfolders.
    final s = p.join(tmp.path, 'S', 'Revline');
    final empty = await k.changeRoot(s, moveFiles: false);
    expect(empty.moved, 0);
    expect(k.root, s);
    expect(names(s), ['csv', 'debug', 'drives', 'exports', 'packs', 'terminal']);
    expect(tree(s).values.expand((x) => x), isEmpty);
    expect(tree(e), full, reason: 'old files untouched');
  });

  test('usage counts bytes and files per kind', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    final u = p.join(tmp.path, 'U', 'Revline');
    await f.choose(u);
    put(p.join(u, 'drives', 'a.revline'), 'abc');
    put(p.join(u, 'drives', 'b.revline'), 'defg');
    put(p.join(u, 'csv', 'c.csv'), '12345');
    put(p.join(u, 'packs', 'p.pack'), '1');
    expect(await f.usage(), {
      DataKind.drives: (7, 2),
      DataKind.csv: (5, 1),
      DataKind.debug: (0, 0),
      DataKind.exports: (0, 0),
      DataKind.packs: (1, 1),
      DataKind.terminal: (0, 0),
    });
    expect(await f.freeBytes(), greaterThan(0));
  });

  test('rootFor appends Revline unless already named Revline', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    expect(f.rootFor('/mnt/nas'), p.normalize(p.join('/mnt/nas', 'Revline')));
    expect(f.rootFor('/mnt/nas/'), p.normalize(p.join('/mnt/nas', 'Revline')));
    expect(f.rootFor('/mnt/nas/Revline'), p.normalize('/mnt/nas/Revline'));
    expect(f.rootFor('/mnt/nas/revline/'), p.normalize('/mnt/nas/revline'));
    expect(
      f.rootFor('/mnt/Revline backups'),
      p.normalize(p.join('/mnt/Revline backups', 'Revline')),
    );
  });

  test("a new recording file that can't be opened is reported and written under the fallback root", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    final root = p.join(tmp.path, 'R', 'Revline');
    await f.choose(root);
    var notified = 0;
    f.addListener(() => notified++);

    // A file where a folder should be: nothing can be created inside it.
    put(p.join(tmp.path, 'blocked'), 'not a folder');
    final v = VehicleRepository()
      ..csvDir = (() async => p.join(tmp.path, 'blocked', 'csv'))
      ..drivesDir = (() async => p.join(tmp.path, 'blocked', 'drives'))
      ..onWriteFailure = f.fallbackFor;
    await v.connect(
      TransportSpec(
        'Demo car',
        () => DemoTransport(latency: const Duration(milliseconds: 1)),
      ),
    );
    await v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric));
    await waitFor(() => v.logRows > 2);
    final csv = await v.stopLog();
    await v.disconnect();

    expect(p.dirname(csv!), p.join(support, 'Revline', 'csv'));
    expect(p.dirname(v.sessionPath!), p.join(support, 'Revline', 'drives'));
    expect(v.sessionError, isNull);
    expect(File(csv).readAsLinesSync().length, greaterThan(2));
    expect(f.root, root, reason: 'the root itself stays');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
    expect(f.fallbackReason, contains('blocked'));
    expect(notified, greaterThan(0));
    expect(warnings().map((r) => r.message), contains(contains('blocked')));

    // ensure() falls back the same way when a subfolder can't be created.
    Directory(p.join(root, 'exports')).deleteSync();
    put(p.join(root, 'exports'), 'not a folder');
    expect(
      await f.ensure(DataKind.exports),
      p.join(support, 'Revline', 'exports'),
    );
    expect(Directory(p.join(support, 'Revline', 'exports')).existsSync(), isTrue);
  });

  test(
    "a saved root that isn't there → fallback, and it is not created",
    () async {
      // A share whose mountpoint is there but nothing is mounted on it.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final mountpoint = p.join(tmp.path, 'mnt', 'nas');
      final share = p.join(mountpoint, 'Revline');
      Directory(mountpoint).createSync(recursive: true);
      SharedPreferences.setMockInitialValues({
        DataFolder.prefRoot: share,
        DataFolder.prefChosen: true,
      });
      final f = await folder();
      expect(f.root, p.join(support, 'Revline'));
      expect(f.fallbackReason, contains("$share isn't there"));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
      expect(warnings().map((r) => r.message), contains(contains(share)));
      expect(
        names(mountpoint),
        isEmpty,
        reason: 'nothing is created on the local disk under the mountpoint',
      );

      // Mounted again: the next launch uses it.
      Directory(share).createSync();
      final back = await folder();
      expect(back.root, share);
      expect(back.fallbackReason, isNull);
    },
  );

  test('files left in the fallback move back once the root is reachable, after init', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final root = p.join(tmp.path, 'R', 'Revline');
    final fb = p.join(support, 'Revline');
    SharedPreferences.setMockInitialValues({
      DataFolder.prefRoot: root,
      DataFolder.prefChosen: true,
      DataFolder.prefMigrated: '0.1.10',
    });
    final prefs = await SharedPreferences.getInstance();

    // Launch 1: the chosen folder isn't there, so files go to the fallback.
    final away = await folder();
    expect(away.root, fb);
    expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
    put(p.join(await away.ensure(DataKind.drives), 'a.revline'), 'drive a');
    put(
      p.join(await away.ensure(DataKind.drives), 'clash.revline'),
      'from the fallback',
    );
    put(p.join(await away.ensure(DataKind.csv), 'b.csv'), 'csv b');
    put(
      p.join(await away.ensure(DataKind.debug), 'revline-20261127-090000.log'),
      'log',
    );

    // Launch 2: the folder is back (with a different clash.revline in it).
    put(p.join(root, 'drives', 'clash.revline'), 'already here');
    final gate = Completer<void>();
    final f = await folder(ops: _FaultyOps(gate: gate.future));
    expect(f.root, root);
    expect(names(p.join(fb, 'drives')), [
      'a.revline',
      'clash.revline',
    ], reason: 'init returned without waiting for the move');

    gate.complete();
    await f.settled; // only the run init started, nothing on demand
    expect(names(p.join(root, 'drives')), [
      'a.revline',
      'clash (2).revline',
      'clash.revline',
    ]);
    expect(
      File(p.join(root, 'drives', 'clash.revline')).readAsStringSync(),
      'already here',
    );
    expect(names(p.join(root, 'csv')), ['b.csv']);
    expect(names(p.join(root, 'debug')), ['revline-20261127-090000.log']);
    for (final k in DataKind.values) {
      expect(names(p.join(fb, k.folder)), isEmpty, reason: k.folder);
    }
    expect(
      records
          .where(
            (r) => r.level == Level.INFO && r.loggerName == 'revline.storage',
          )
          .map((r) => r.message),
      contains(contains('moved 4 files back from the fallback folder')),
    );
    expect(
      prefs.getBool(DataFolder.prefFallbackUsed),
      isNull,
      reason: 'cleared after a clean reclaim',
    );
  });

  test(
    'a reclaim with a failing file keeps the flag and retries next launch',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final root = p.join(tmp.path, 'R', 'Revline');
      Directory(root).createSync(recursive: true);
      SharedPreferences.setMockInitialValues({
        DataFolder.prefRoot: root,
        DataFolder.prefChosen: true,
        DataFolder.prefMigrated: '0.1.10',
      });
      final prefs = await SharedPreferences.getInstance();

      // Launch 1: a recording file can't be opened, so it goes to the fallback.
      final first = await folder();
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isNull);
      final d = await first.fallbackFor(
        DataKind.csv,
        const FileSystemException('No space left on device'),
      );
      expect(d, p.join(support, 'Revline', 'csv'));
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
      put(p.join(d, 'good.csv'), 'good');
      put(p.join(d, 'bad.csv'), 'bad');

      // Launch 2: one file won't move.
      final second = await folder(ops: _FaultyOps(failOn: 'bad.csv'));
      await second.settled;
      expect(names(p.join(root, 'csv')), ['good.csv']);
      expect(names(d), ['bad.csv']);
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);

      // Launch 3: it moves, and the flag is cleared.
      final third = await folder();
      await third.settled;
      expect(names(p.join(root, 'csv')), ['bad.csv', 'good.csv']);
      expect(names(d), isEmpty);
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isNull);

      // Launch 4: a run that itself wrote to the fallback may bring files
      // back on demand, but keeps the flag (its files may still be open).
      final fourth = await folder();
      final again = await fourth.fallbackFor(
        DataKind.csv,
        const FileSystemException('No space left on device'),
      );
      put(p.join(again, 'later.csv'), 'later');
      final r = await fourth.reclaimFallback();
      expect(r.moved, 1);
      expect(names(p.join(root, 'csv')), ['bad.csv', 'good.csv', 'later.csv']);
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
    },
  );

  test("Start empty away from Revline's own folder leaves its files there", () async {
    // Android: Revline's own folder is the fallback path, and a normal choice.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final own = p.join(sd, 'Android', 'data', 'x', 'files', 'Revline');
    final documents = p.join(sd, 'Documents', 'Revline');
    final prefs = await SharedPreferences.getInstance();
    final f = await folder();
    await f.choose(own);
    expect(f.root, own);
    expect(f.fallbackReason, isNull);
    expect(prefs.getBool(DataFolder.prefFallbackUsed), isNull);
    put(p.join(own, 'drives', 'a.revline'), 'drive a');
    put(p.join(own, 'csv', 'a.csv'), 'csv a');

    final r = await f.changeRoot(documents, moveFiles: false);
    expect(r.moved, 0);
    expect(f.root, documents);

    final again = await folder();
    expect(again.root, documents);
    await again.settled;
    expect(names(p.join(own, 'drives')), ['a.revline']);
    expect(names(p.join(own, 'csv')), ['a.csv']);
    for (final k in DataKind.values) {
      expect(names(again.dir(k)), isEmpty, reason: k.folder);
    }
    expect(prefs.getBool(DataFolder.prefFallbackUsed) ?? false, isFalse);
    expect(
      records.map((r) => r.message),
      isNot(contains(contains('back from the fallback'))),
    );

    // On demand (a future "bring back files" button) it still works.
    final back = await again.reclaimFallback();
    expect(back.moved, 2);
    expect(names(p.join(documents, 'drives')), ['a.revline']);
    expect(names(p.join(documents, 'csv')), ['a.csv']);
  });

  test(
    'choose() landing on the fallback leaves the 0.1.9 move to run again',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final nas = p.join(tmp.path, 'nas', 'Revline');
      put(p.join(docs, 'Revline', 'logs', 'l.csv'), 'time_s\n');
      final f = await folder(ops: _FaultyOps(unwritable: [nas]));
      await f.choose(nas);
      expect(f.root, p.join(support, 'Revline'));
      expect(f.fallbackReason, contains(nas));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(DataFolder.prefMigrated), isNull);
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isTrue);
      expect(names(p.join(support, 'Revline', 'csv')), [
        'l.csv',
      ], reason: 'meanwhile it is in the folder in use');

      // Next launch with the folder there: the move is finished and the
      // file comes back from the fallback.
      Directory(nas).createSync(recursive: true);
      final again = await folder();
      expect(again.root, nas);
      await again.reclaimFallback();
      expect(prefs.getString(DataFolder.prefMigrated), '0.1.10');
      expect(names(p.join(nas, 'csv')), ['l.csv']);
      expect(names(p.join(support, 'Revline', 'csv')), isEmpty);
      expect(prefs.getBool(DataFolder.prefFallbackUsed), isNull);
    },
  );

  test(
    'move across volumes: copy, size check, then the source is deleted',
    () async {
      Logger.root.level = Level.ALL;
      final ops = _OtherVolumeOps();
      final from = p.join(tmp.path, 'internal', 'a.revline');
      final to = p.join(tmp.path, 'card', 'Revline', 'drives', 'a.revline');
      put(from, 'drive data');
      await ops.move(from, to);
      expect(ops.renames, 1);
      expect(ops.copies, 1);
      expect(File(to).readAsStringSync(), 'drive data');
      expect(File(from).existsSync(), isFalse);
      expect(
        records.where((r) => r.level == Level.FINE).map((r) => r.message),
        contains('copied $from → $to, deleted the original'),
      );
    },
  );

  test('a short copy is removed and the source kept', () async {
    final ops = _OtherVolumeOps(short: true);
    final from = p.join(tmp.path, 'internal', 'a.revline');
    final to = p.join(tmp.path, 'card', 'Revline', 'drives', 'a.revline');
    put(from, 'drive data');
    final short = isA<FileSystemException>().having(
      (e) => e.message,
      'message',
      'Copied 5 of 10 bytes',
    );
    await expectLater(ops.move(from, to), throwsA(short));
    expect(File(to).existsSync(), isFalse);
    expect(File(from).readAsStringSync(), 'drive data');
    // The same check guards copy(), which a root change uses.
    await expectLater(ops.copy(from, to), throwsA(short));
    expect(File(to).existsSync(), isFalse);
    expect(File(from).readAsStringSync(), 'drive data');
  });

  group('own folder on Android (0.1.17)', () {
    test("Revline's own folders say they go with the app; the choices are logged", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final f = await folder();
      final c = await f.choices();
      expect(c.map((x) => x.note), [null, null, ownFolderNote, ownFolderNote]);
      final line = records
          .where((r) => r.loggerName == 'revline.storage' && r.message.startsWith('folder choices: '))
          .last
          .message;
      expect(line, contains('Documents ok, 1.0 GB free (default)'));
      expect(line, contains("Revline's own folder ok"));
      expect(line, contains("Revline's own folder on SD card ok"));
    });

    test('a greyed-out Documents is logged with its reason, and the own folder becomes the default', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      sdk = 29;
      permission = false;
      final f = await folder();
      final c = await f.choices();
      expect(c[0].writable, isFalse);
      expect(c[2].isDefault, isTrue);
      expect(c[2].note, ownFolderNote, reason: 'the default still warns');
      final line = records.where((r) => r.message.startsWith('folder choices: ')).last.message;
      expect(line, contains('Documents greyed out: Needs storage permission'));
      expect(line, contains("Revline's own folder ok"));
      expect(line, contains('(default)'));
    });

    test("only Revline's own folders count as deleted on uninstall", () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final f = await folder();
      expect(f.root, p.join(sd, 'Documents', 'Revline'));
      expect(await f.rootDeletedOnUninstall(), isFalse);
      await f.choose(p.join(sd, 'Android', 'data', 'x', 'files', 'Revline'));
      expect(await f.rootDeletedOnUninstall(), isTrue);
      await f.choose(p.join(sd1, 'Android', 'data', 'x', 'files', 'Revline'));
      expect(await f.rootDeletedOnUninstall(), isTrue, reason: 'the SD card own folder goes too');
      await f.choose(p.join(sd, 'Download', 'Revline'));
      expect(await f.rootDeletedOnUninstall(), isFalse);

      final d = await f.documentsChoice();
      expect(d?.path, p.join(sd, 'Documents', 'Revline'));
      expect(d?.writable, isTrue);

      expect(f.ownFolderNoticeShown, isFalse);
      await f.markOwnFolderNoticeShown();
      expect(f.ownFolderNoticeShown, isTrue);
      expect((await folder()).ownFolderNoticeShown, isTrue, reason: 'kept across launches');
    });

    test('desktop: never flagged, no Documents choice to offer', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final f = await folder();
      expect(await f.rootDeletedOnUninstall(), isFalse);
      expect(await f.documentsChoice(), isNull);
      expect((await f.choices()).map((x) => x.note), everyElement(isNull));
    });
  });
}
