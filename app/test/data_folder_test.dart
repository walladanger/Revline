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

/// Real file operations, except that [move] fails for files named [failMove]
/// and [writable] says no below any of [unwritable].
class _FaultyOps extends IoStorageOps {
  _FaultyOps({this.failMove, this.unwritable = const []});
  final String? failMove;
  final List<String> unwritable;

  @override
  Future<void> move(String from, String to) async {
    if (p.basename(from) == failMove) {
      throw FileSystemException('disk said no', from);
    }
    return super.move(from, to);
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

/// A NAS that never answers: the write check never completes.
class _HangingOps extends IoStorageOps {
  @override
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  }) => Completer<bool>().future;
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
    docs = '${tmp.path}/docs';
    support = '${tmp.path}/support';
    sd = '${tmp.path}/sd';
    sd1 = '${tmp.path}/sd1';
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
        _ => '${tmp.path}/other',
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
            'documents': '$sd/Documents',
            'download': '$sd/Download',
            'appExternal': '$sd/Android/data/x/files',
            'sdCards': ['$sd1/Android/data/x/files'],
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
    tmp.deleteSync(recursive: true);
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
    expect(f.root, '$sd/Documents/Revline');
    expect(f.chosen, isFalse);
    expect(f.fallbackReason, isNull);
    expect(f.dir(DataKind.csv), '$sd/Documents/Revline/csv');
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
      '$sd/Documents/Revline',
      '$sd/Download/Revline',
      '$sd/Android/data/x/files/Revline',
      '$sd1/Android/data/x/files/Revline',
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
    expect(ios.root, '$docs/Revline');
    final one = await ios.choices();
    expect(one, hasLength(1));
    expect(one.single.path, '$docs/Revline');
    expect(one.single.isDefault, isTrue);
    expect(one.single.writable, isTrue);
    expect(one.single.freeBytes, 1 << 30);

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final linux = await folder();
    expect(linux.root, '$docs/Revline');
    final two = await linux.choices();
    expect(two.map((c) => c.label), ['Documents', 'Choose a folder…']);
    expect(two.first.path, '$docs/Revline');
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
    final mine = '${tmp.path}/nas/Revline';
    var notified = 0;
    f.addListener(() => notified++);
    await f.choose(mine);
    expect(f.root, mine);
    expect(f.chosen, isTrue);
    expect(notified, greaterThan(0));
    expect(names(mine), ['csv', 'debug', 'drives', 'exports', 'packs']);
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
    expect(again.dir(DataKind.packs), '$mine/packs');
    expect(await again.ensure(DataKind.exports), '$mine/exports');
  });

  test('unreachable root at launch → fallback within 3 s, banner reason, warning logged', () async {
    // Desktop with a NAS that never answers.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final nas = '${tmp.path}/nas/Revline';
    SharedPreferences.setMockInitialValues({
      DataFolder.prefRoot: nas,
      DataFolder.prefChosen: true,
    });
    final sw = Stopwatch()..start();
    final f = await folder(ops: _HangingOps());
    expect(sw.elapsed, lessThan(const Duration(seconds: 4)));
    expect(f.root, '$support/Revline');
    expect(f.chosen, isTrue);
    expect(f.fallbackReason, contains(nas));
    expect(warnings().map((r) => r.message), contains(contains(nas)));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(DataFolder.prefRoot),
      nas,
      reason: 'the choice is kept for when the folder is back',
    );

    // Android with the SD card removed: Revline's own folder on internal storage.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final card = '$sd1/Android/data/x/files/Revline';
    SharedPreferences.setMockInitialValues({
      DataFolder.prefRoot: card,
      DataFolder.prefChosen: true,
    });
    records.clear();
    final a = await folder(ops: _FaultyOps(unwritable: [sd1]));
    expect(a.root, '$sd/Android/data/x/files/Revline');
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
    expect(own.path, '$sd/Android/data/x/files/Revline');
    expect(byLabel["Revline's own folder on SD card"]!.writable, isTrue);

    // Choosing Documents anyway asks again, and lands in the own folder.
    await f.choose('$sd/Documents/Revline');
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
    final legacyDrives = '$docs/Revline/drives';
    final legacyLogs = '$docs/Revline/logs';
    final legacyPacks = '$support/packs';
    put('$legacyDrives/a.revline', 'drive a');
    put('$legacyDrives/old.csv', 'time_s,rpm\n0,800\n');
    put('$legacyDrives/clash.revline', 'a longer drive');
    put('$legacyDrives/same.revline', 'xx');
    put('$legacyLogs/l1.csv', 'time_s\n');
    put('$legacyPacks/revline-vag.pack', 'pack');
    put('$legacyPacks/broken.pack', 'bad');

    final f = await folder(ops: _FaultyOps(failMove: 'broken.pack'));
    final root = f.root;
    expect(root, '$sd/Documents/Revline');
    put('$root/drives/clash.revline', 'short');
    put('$root/drives/same.revline', 'yy');

    final r = await f.migrateLegacy();
    expect(r.moved, 5);
    expect(r.skipped, 1, reason: 'same.revline: same size already there');
    expect(r.failed, ['$legacyPacks/broken.pack']);

    expect(names('$root/drives'), [
      'a.revline',
      'clash (2).revline',
      'clash.revline',
      'old.csv',
      'same.revline',
    ]);
    expect(File('$root/drives/a.revline').readAsStringSync(), 'drive a');
    expect(File('$root/drives/clash.revline').readAsStringSync(), 'short');
    expect(
      File('$root/drives/clash (2).revline').readAsStringSync(),
      'a longer drive',
    );
    expect(names('$root/csv'), ['l1.csv']);
    expect(names('$root/packs'), ['revline-vag.pack']);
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
    docs = '${tmp.path}/docs2';
    support = '${tmp.path}/support2';
    SharedPreferences.setMockInitialValues({});
    put('$docs/Revline/drives/keep.revline', 'kept');
    put('$docs/Revline/logs/l2.csv', 'time_s\n');
    final d = await folder();
    expect(d.root, '$docs/Revline');
    final same = await d.migrateLegacy();
    expect(same.moved, 1);
    expect(same.skipped, 0);
    expect(same.failed, isEmpty);
    expect(names('$docs/Revline/drives'), ['keep.revline']);
    expect(names('$docs/Revline/csv'), ['l2.csv']);
    expect(Directory('$docs/Revline/logs').existsSync(), isFalse);
    expect(Directory('$docs/Revline').existsSync(), isTrue);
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
    final f = await folder();
    final a = '${tmp.path}/A/Revline';
    await f.choose(a);
    put('$a/drives/d.revline', 'drive');
    put('$a/csv/c.csv', 'csv');
    put('$a/debug/old.log', 'old');
    put('$a/debug/current.log', 'current');
    put('$a/exports/e.zip', 'zip');
    put('$a/packs/p.pack', 'pack');

    // Move, skipping the log that is being written.
    final b = '${tmp.path}/B/Revline';
    final progress = <(int, int)>[];
    final r = await f.changeRoot(
      b,
      moveFiles: true,
      skip: {'$a/debug/current.log'},
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(r.moved, 5);
    expect(r.skipped, 1);
    expect(r.failed, isEmpty);
    expect(progress, [for (var i = 0; i <= 5; i++) (i, 5)]);
    expect(f.root, b);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(DataFolder.prefRoot), b);
    expect(names('$b/drives'), ['d.revline']);
    expect(names('$b/csv'), ['c.csv']);
    expect(names('$b/debug'), ['old.log']);
    expect(names('$b/exports'), ['e.zip']);
    expect(names('$b/packs'), ['p.pack']);
    expect(names('$a/debug'), ['current.log']);
    expect(names(a), ['debug'], reason: 'emptied subfolders are removed');
    expect(
      records
          .where(
            (r) => r.level == Level.FINE && r.loggerName == 'revline.storage',
          )
          .map((r) => r.message),
      contains(contains('d.revline')),
      reason: 'each move is logged at FINE',
    );
    expect(
      records.where((r) => r.level == Level.INFO).map((r) => r.message),
      contains(allOf(contains(b), contains('5 moved'))),
    );

    // Start empty: nothing moves, the new root has empty subfolders.
    final c = '${tmp.path}/C/Revline';
    final empty = await f.changeRoot(c, moveFiles: false);
    expect(empty.moved, 0);
    expect(f.root, c);
    expect(names(c), ['csv', 'debug', 'drives', 'exports', 'packs']);
    for (final k in DataKind.values) {
      expect(names(f.dir(k)), isEmpty);
    }
    expect(names('$b/drives'), ['d.revline'], reason: 'old files untouched');

    // A failing file: the rest move, the old folder keeps the failed file.
    final g = await folder(ops: _FaultyOps(failMove: 'c.csv'));
    await g.choose(b);
    final d = '${tmp.path}/D/Revline';
    final failed = await g.changeRoot(d, moveFiles: true);
    expect(failed.moved, 4);
    expect(failed.failed, ['$b/csv/c.csv']);
    expect(names('$b/csv'), ['c.csv']);
    expect(Directory('$b/drives').existsSync(), isTrue);
    expect(names('$d/drives'), ['d.revline']);
    expect(g.root, d);
  });

  test('usage counts bytes and files per kind', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    final u = '${tmp.path}/U/Revline';
    await f.choose(u);
    put('$u/drives/a.revline', 'abc');
    put('$u/drives/b.revline', 'defg');
    put('$u/csv/c.csv', '12345');
    put('$u/packs/p.pack', '1');
    expect(await f.usage(), {
      DataKind.drives: (7, 2),
      DataKind.csv: (5, 1),
      DataKind.debug: (0, 0),
      DataKind.exports: (0, 0),
      DataKind.packs: (1, 1),
    });
    expect(await f.freeBytes(), greaterThan(0));
  });

  test('rootFor appends Revline unless already named Revline', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    expect(f.rootFor('/mnt/nas'), '/mnt/nas/Revline');
    expect(f.rootFor('/mnt/nas/'), '/mnt/nas/Revline');
    expect(f.rootFor('/mnt/nas/Revline'), '/mnt/nas/Revline');
    expect(f.rootFor('/mnt/nas/revline/'), '/mnt/nas/revline');
    expect(f.rootFor('/mnt/Revline backups'), '/mnt/Revline backups/Revline');
  });

  test("a new recording file that can't be opened is reported and written under the fallback root", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final f = await folder();
    final root = '${tmp.path}/R/Revline';
    await f.choose(root);
    var notified = 0;
    f.addListener(() => notified++);

    // A file where a folder should be: nothing can be created inside it.
    put('${tmp.path}/blocked', 'not a folder');
    final v = VehicleRepository()
      ..csvDir = (() async => '${tmp.path}/blocked/csv')
      ..drivesDir = (() async => '${tmp.path}/blocked/drives')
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

    expect(p.dirname(csv!), '$support/Revline/csv');
    expect(p.dirname(v.sessionPath!), '$support/Revline/drives');
    expect(v.sessionError, isNull);
    expect(File(csv).readAsLinesSync().length, greaterThan(2));
    expect(f.root, root, reason: 'the root itself stays');
    expect(f.fallbackReason, contains('blocked'));
    expect(notified, greaterThan(0));
    expect(warnings().map((r) => r.message), contains(contains('blocked')));

    // ensure() falls back the same way when a subfolder can't be created.
    Directory('$root/exports').deleteSync();
    put('$root/exports', 'not a folder');
    expect(await f.ensure(DataKind.exports), '$support/Revline/exports');
    expect(Directory('$support/Revline/exports').existsSync(), isTrue);
  });
}
