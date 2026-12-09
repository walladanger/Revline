import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:revline/data/services/export/exporter.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/data/services/storage/platform_storage.dart';
import 'package:revline/version.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tmp;
  late DataFolder folder;
  late DebugLog log;
  late SharedPreferences prefs;
  var clock = DateTime(2026, 11, 27, 14, 31, 2);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('revline_export');
    clock = DateTime(2026, 11, 27, 14, 31, 2);
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(
      pathChannel,
      (c) async => switch (c.method) {
        'getApplicationDocumentsDirectory' => '${tmp.path}/docs',
        'getApplicationSupportDirectory' => '${tmp.path}/support',
        _ => '${tmp.path}/other',
      },
    );
    messenger.setMockMethodCallHandler(
      PlatformStorage.channel,
      (c) async => null,
    );
    prefs = await SharedPreferences.getInstance();
    folder = DataFolder(prefs);
    await folder.init();
    for (final k in DataKind.values) {
      await folder.ensure(k);
    }
    log = DebugLog(now: () => clock);
    log.start();
    await log.attach(folder.dir(DataKind.debug), header: ['app: test']);
  });

  tearDown(() async {
    Logger.root.level = Level.INFO;
    messenger.setMockMethodCallHandler(pathChannel, null);
    messenger.setMockMethodCallHandler(PlatformStorage.channel, null);
    log.dispose();
    await removeTree(tmp);
  });

  Exporter make() =>
      Exporter(folder: folder, log: log, prefs: prefs, now: () => clock);

  void put(DataKind k, String name, String text) =>
      File(p.join(folder.dir(k), name)).writeAsStringSync(text);

  Archive open(String path) =>
      ZipDecoder().decodeBytes(File(path).readAsBytesSync());

  String text(Archive a, String name) {
    final f = a.findFile(name);
    expect(f, isNotNull, reason: 'missing $name');
    return utf8.decode(f!.content as List<int>);
  }

  List<String> names(Archive a) => a.files.map((f) => f.name).toList()..sort();

  List<String> zips() =>
      Directory(folder.dir(DataKind.exports))
          .listSync()
          .map((e) => p.basename(e.path))
          .where((n) => n.endsWith('.zip'))
          .toList()
        ..sort();

  test(
    'debug zip: chosen logs + README; VIN redacted in zip, source unchanged',
    () async {
      log.redactor.note(RedactKind.vin, 'WVWZZZ1JZXW000001');
      RevLog.of('app').info('car WVWZZZ1JZXW000001 connected');
      await log.flush();
      final file = log.files().then((l) => l.single);
      final src = await file;
      final before = File(src.path).readAsStringSync();

      final r = await make().exportDebugLogs([src.path], {RedactKind.vin});

      expect(p.basename(r.path), 'revline-debug-20261127-1431.zip');
      expect(File(r.path).existsSync(), isTrue);
      expect(r.files, 2);
      expect(r.bytes, File(r.path).lengthSync());
      final a = open(r.path);
      expect(names(a), ['README.txt', src.name]);
      final z = text(a, src.name);
      expect(z, contains('car <VIN-1> connected'));
      expect(z, isNot(contains('WVWZZZ1JZXW000001')));
      final readme = text(a, 'README.txt');
      expect(readme, contains(appVersion));
      expect(readme, contains(src.name));
      expect(readme, contains('Redacted: VIN'));
      expect(File(src.path).readAsStringSync(), startsWith(before));
      expect(File(src.path).readAsStringSync(), contains('WVWZZZ1JZXW000001'));
      expect(
        Directory(p.join(folder.dir(DataKind.exports), '.tmp')).existsSync(),
        isFalse,
      );
    },
  );

  test('README says nothing redacted when no kinds are chosen', () async {
    RevLog.of('app').info('hello');
    await log.flush();
    final src = (await log.files()).single;
    final r = await make().exportDebugLogs([src.path], {});
    expect(
      text(open(r.path), 'README.txt'),
      contains('Redacted: nothing (the Link code is always removed)'),
    );
  });

  test('export during active writing has every line, no half lines', () async {
    Logger.root.level = Level.ALL;
    var n = 0;
    final logged = <String>[];
    final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
      final line = 'tick-${n++}';
      RevLog.of('app').finest(line);
      logged.add(line);
    });
    while (n < 50) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final src = (await log.files()).single;
    final r = await make().exportDebugLogs([src.path], {});
    final loggedAtReturn = List<String>.of(logged);
    final sizeAtReturn = File(src.path).lengthSync();
    while (n < loggedAtReturn.length + 30) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await log.flush();
    timer.cancel();

    final z = text(open(r.path), src.name);
    expect(z.endsWith('\n'), isTrue);
    final lines = const LineSplitter().convert(z);
    final last = lines.last;
    expect(
      last,
      matches(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  V  ')),
    );
    expect(last, matches(RegExp(r' tick-\d+$')));
    // Every line is complete: right prefix, and the ticks run without gaps.
    final ticks = <int>[];
    for (final l in lines) {
      if (!l.contains(' tick-')) continue;
      expect(
        l,
        matches(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  V  ')),
      );
      ticks.add(int.parse(l.substring(l.lastIndexOf('tick-') + 5)));
    }
    expect(ticks.length, greaterThanOrEqualTo(50));
    for (var i = 0; i < ticks.length; i++) {
      expect(ticks[i], i);
    }
    // The last zipped line was logged before export returned.
    expect(loggedAtReturn, contains('tick-${ticks.last}'));
    // The live file kept growing.
    expect(File(src.path).lengthSync(), greaterThan(sizeAtReturn));
  });

  test('all zip: drives/ csv/ debug/ packs/ + backup.json + README', () async {
    put(DataKind.drives, 'd1.json', '{"d":1}');
    put(DataKind.csv, 'd1.csv', 'a,b\n1,2\n');
    put(DataKind.packs, 'bmw.json', '{"p":1}');
    Directory(p.join(folder.dir(DataKind.drives), 'sub')).createSync();
    put(DataKind.drives, '.hidden', 'x');
    RevLog.of('app').info('one line');
    SharedPreferences.setMockInitialValues({'units': 'metric'});
    prefs = await SharedPreferences.getInstance();
    final dbg = (await log.files()).single;

    final r = await make().exportAll(
      include: DataKind.values.where((k) => k != DataKind.exports).toSet(),
    );

    expect(p.basename(r.path), 'revline-all-20261127-1431.zip');
    final a = open(r.path);
    expect(names(a), [
      'README.txt',
      'backup.json',
      'csv/d1.csv',
      'debug/${dbg.name}',
      'drives/d1.json',
      'packs/bmw.json',
    ]);
    expect(r.files, 6);
    expect(text(a, 'csv/d1.csv'), 'a,b\n1,2\n');
    expect(text(a, 'debug/${dbg.name}'), contains('one line'));
    expect(
      text(a, 'README.txt'),
      startsWith('Personal backup — not redacted.'),
    );
    final b = jsonDecode(text(a, 'backup.json')) as Map<String, Object?>;
    expect(b['format'], 'revline-backup');
    expect(b['version'], 1);
    expect(b['app'], appVersion);
    expect(b['exported'], clock.toUtc().toIso8601String());
    expect(b['prefs'], isA<Map<String, Object?>>());
  });

  test('unticked packs are left out', () async {
    put(DataKind.drives, 'd1.json', '{}');
    put(DataKind.packs, 'bmw.json', '{}');
    final r = await make().exportAll(include: {DataKind.drives});
    final n = names(open(r.path));
    expect(n, ['README.txt', 'backup.json', 'drives/d1.json']);
    expect(n.any((e) => e.startsWith('packs/')), isFalse);
  });

  test('backup.json has every prefs key except token/secret ones', () async {
    SharedPreferences.setMockInitialValues({
      'units': 'imperial',
      'careItems': '[{"a":1}]',
      'linkToken': 'x',
      'ApiSecret': 'y',
    });
    prefs = await SharedPreferences.getInstance();
    final r = await make().exportAll(include: {});
    final b =
        jsonDecode(text(open(r.path), 'backup.json')) as Map<String, Object?>;
    final keys = (b['prefs'] as Map<String, Object?>).keys.toSet();
    expect(keys, {'units', 'careItems'});
    expect((b['prefs'] as Map)['units'], 'imperial');
    expect(make().backupJson().keys.toSet(), {
      'format',
      'version',
      'app',
      'exported',
      'prefs',
    });
  });

  test('prune keeps the newest 5 zips', () async {
    final dir = folder.dir(DataKind.exports);
    for (var i = 0; i < 8; i++) {
      final f = File(p.join(dir, 'revline-all-2026010$i-0000.zip'))
        ..writeAsBytesSync([i]);
      f.setLastModifiedSync(DateTime(2026, 1, 1 + i));
    }
    File(p.join(dir, 'notes.txt')).writeAsStringSync('keep');
    await make().prune();
    expect(zips(), [
      for (var i = 3; i < 8; i++) 'revline-all-2026010$i-0000.zip',
    ]);
    expect(File(p.join(dir, 'notes.txt')).existsSync(), isTrue);
  });

  test('same-minute exports get -2, -3 and prune runs after each', () async {
    final e = make();
    final a = await e.exportAll(include: {});
    final b = await e.exportAll(include: {});
    expect(p.basename(a.path), 'revline-all-20261127-1431.zip');
    expect(p.basename(b.path), 'revline-all-20261127-1431-2.zip');
    for (var i = 0; i < 6; i++) {
      await e.exportAll(include: {});
    }
    expect(zips().length, Exporter.keepZips);
  });

  test('cancel removes the partial zip', () async {
    for (var i = 0; i < 5; i++) {
      put(DataKind.drives, 'd$i.json', '{}');
    }
    final cancel = ExportCancel();
    final seen = <double>[];
    await expectLater(
      make().exportAll(
        include: {DataKind.drives},
        cancel: cancel,
        progress: (v) {
          seen.add(v);
          if (v > 0) cancel.cancelled = true;
        },
      ),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'cancelled'),
      ),
    );
    expect(seen.first, 0.0);
    expect(zips(), isEmpty);
    expect(
      Directory(folder.dir(DataKind.exports)).listSync().whereType<File>(),
      isEmpty,
    );
  });

  test('progress runs from 0 to 1', () async {
    put(DataKind.drives, 'd1.json', '{}');
    final seen = <double>[];
    await make().exportAll(include: {DataKind.drives}, progress: seen.add);
    expect(seen.first, 0.0);
    expect(seen.last, 1.0);
    expect(seen, orderedEquals([...seen]..sort()));
  });
}
