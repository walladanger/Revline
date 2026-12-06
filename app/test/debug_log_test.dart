import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/log/error_hooks.dart';
import 'package:revline/data/services/log/log_store.dart';

import 'test_io.dart';

void main() {
  late Directory tmp;
  late String dir;
  final logs = <DebugLog>[];

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('revline_log');
    dir = p.join(tmp.path, 'debug');
  });
  tearDown(() async {
    Logger.root.level = Level.INFO;
    for (final l in logs) {
      l.dispose();
    }
    logs.clear();
    await removeTree(tmp);
  });

  final launch = DateTime(2026, 11, 27, 14, 31, 2);

  DebugLog make({DateTime? at, LogStore? store, int rollover = 20 << 20}) {
    final log = DebugLog(
      now: () => at ?? launch,
      store: store,
      rolloverBytes: rollover,
    );
    logs.add(log);
    return log;
  }

  List<String> names([String? d]) =>
      Directory(d ?? dir).listSync().map((e) => p.basename(e.path)).toList()
        ..sort();

  int sizeOf(Iterable<String> files) =>
      files.fold(0, (s, n) => s + File('$dir/$n').lengthSync());

  /// Splits file text into records (continuation lines start with 2 spaces).
  List<String> records(String text) {
    final out = <String>[];
    for (final l in const LineSplitter().convert(text)) {
      if (l.startsWith('  ') && out.isNotEmpty) {
        out.last = '${out.last}\n$l';
      } else {
        out.add(l);
      }
    }
    return out;
  }

  final app = RevLog.of('app');

  test('lines logged before attach reach the file', () async {
    final log = make()..start();
    app.info('early');
    RevLog.of('connect').warning('early warning');
    expect(log.currentPath, isNull);

    await log.attach(dir, header: ['app: 0.1.10']);

    // Written right after the header, without waiting for a flush.
    expect(log.currentPath, p.join(dir, 'revline-20261127-143102.log'));
    final lines = File(log.currentPath!).readAsLinesSync();
    expect(lines, hasLength(4));
    expect(lines.take(2), ['# app: 0.1.10', '# previous run: none']);
    expect(lines[2], endsWith('  I  app      early'));
    expect(lines[2], hasLength(RevLog.prefixLength + 'early'.length));
    expect(lines[3], endsWith('  W  connect  early warning'));
  });

  test('header lines and previous-run line', () async {
    final log = make()..start();
    await log.attach(
      dir,
      header: ['app: 0.1.10', 'platform: linux', 'level: Basic'],
    );

    expect(log.previousRunClean, isNull);
    expect(
      File(log.currentPath!).readAsStringSync(),
      '# app: 0.1.10\n'
      '# platform: linux\n'
      '# level: Basic\n'
      '# previous run: none\n',
    );
    expect(log.recent, isEmpty);
  });

  test('previous run without end marker is reported', () async {
    Directory(dir).createSync(recursive: true);
    // An older clean run, and a newer one (clock moved back): neither is the
    // previous run of 14:31:02.
    File('$dir/revline-20261126-200000.log')
        .writeAsStringSync('# app: 0.1.9\n${DebugLog.endMarker}\n');
    File('$dir/revline-20261128-080000.log')
        .writeAsStringSync('# app: 0.1.10\n${DebugLog.endMarker}\n');
    // Run 09:10:00 in three parts (3..9 already deleted by the cap). Its last
    // part is -10, not -2.
    File('$dir/revline-20261127-091000.log').writeAsStringSync(
      '# app: 0.1.10\n'
      '2026-11-27 09:10:00.512  I  app      resumed\n',
    );
    File('$dir/revline-20261127-091000-2.log')
        .writeAsStringSync('2026-11-27 09:11:20.001  I  app      paused\n');
    File('$dir/revline-20261127-091000-10.log').writeAsStringSync(
      '2026-11-27 09:12:40.330  I  app      resumed\n'
      '2026-11-27 09:12:44.870  I  app      paused\n'
      '2026-11-27 09:12:50.000  I  ui       paused\n'
      '2026-11-27 09:12:51.000  I  app      paused again\n'
      '2026-11-27 09:13:02.114  W  connect  Link lost\n'
      '  continuation paused\n',
    );

    final log = make()..start();
    await log.attach(dir, header: ['app: 0.1.10']);

    expect(log.previousRunClean, isFalse);
    final text = File(log.currentPath!).readAsStringSync();
    expect(
      text,
      startsWith(
        '# app: 0.1.10\n'
        '# previous run: ended without closing '
        '(last paused 2026-11-27 09:12:44)\n',
      ),
    );
    final warnings = log.recent.where((l) => l.level == Level.WARNING);
    expect(warnings, hasLength(1));
    expect(warnings.single.area, 'app');
    const said =
        'W  app      previous run ended without closing '
        '(crash, or the system closed the app)';
    expect(warnings.single.text, endsWith(said));
    expect(text, contains(said)); // WARNING is written at once

    // The next launch: 14:31:02 never closed and has no `paused` record.
    log.dispose();
    final next = make(at: DateTime(2026, 11, 27, 14, 40))..start();
    await next.attach(dir, header: ['app: 0.1.10']);
    expect(next.previousRunClean, isFalse);
    expect(
      File(next.currentPath!).readAsLinesSync()[1],
      '# previous run: ended without closing',
    );
  });

  test('markEnded writes the end marker', () async {
    final log = make()..start();
    await log.attach(dir, header: ['app: 0.1.10']);
    app.info('detached');

    final ended = log.markEnded();
    // Written synchronously, before the future completes.
    final lines = File(log.currentPath!).readAsLinesSync();
    expect(lines.last, DebugLog.endMarker);
    expect(lines[lines.length - 2], endsWith('  I  app      detached'));
    await ended;

    final files = await log.files();
    expect(files, hasLength(1));
    expect(files.single.closedCleanly, isTrue);
    expect(files.single.current, isTrue);
    expect(files.single.run, '20261127-143102');
    expect(files.single.name, 'revline-20261127-143102.log');

    log.dispose();
    final next = make(at: DateTime(2026, 11, 27, 15))..start();
    await next.attach(dir, header: ['app: 0.1.10']);
    expect(next.previousRunClean, isTrue);
    expect(
      File(next.currentPath!).readAsLinesSync()[1],
      '# previous run: closed cleanly',
    );
    expect(next.recent, isEmpty);
    final both = await next.files();
    expect(both.map((f) => f.name), [
      'revline-20261127-150000.log',
      'revline-20261127-143102.log',
    ]);
    expect(both.map((f) => f.closedCleanly), [false, true]);
    expect(both.map((f) => f.current), [true, false]);
  });

  testWidgets('WARNING flushes at once; INFO waits for 250 ms or 200 lines', (
    tester,
  ) async {
    final store = MemStore();
    final log = make(store: store)..start();
    try {
      await log.attach('/mem/debug', header: ['app: 0.1.10']);
      expect(store.appends, hasLength(1)); // the header
      var notes = 0;
      log.addListener(() => notes++);

      app.info('a');
      await tester.pump(const Duration(milliseconds: 249));
      expect(store.appends, hasLength(1));
      expect(notes, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(store.appends, hasLength(2));
      expect(store.appends.last, endsWith('  I  app      a\n'));
      expect(notes, 1);

      app.warning('w');
      expect(store.appends, hasLength(3));
      expect(store.appends.last, endsWith('  W  app      w\n'));

      for (var i = 0; i < DebugLog.flushLines - 1; i++) {
        app.info('n$i');
      }
      expect(store.appends, hasLength(3));
      app.info('n199');
      expect(store.appends, hasLength(4));
      expect('\n'.allMatches(store.appends.last), hasLength(200));
      expect(store.appends.last, endsWith('  I  app      n199\n'));

      // Listeners hear about new records once per tick at most.
      notes = 0;
      for (var i = 0; i < 50; i++) {
        app.info('m$i');
      }
      expect(notes, 0);
      await tester.pump(const Duration(milliseconds: 250));
      expect(notes, 1);
      expect(store.appends.last, endsWith('  I  app      m49\n'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(notes, 1); // nothing new, no notification
    } finally {
      log.dispose();
    }
  });

  test('rollover at rolloverBytes continues in -2', () async {
    final log = make(rollover: 4096)..start();
    await log.attach(dir, header: ['app: 0.1.10']);
    for (var i = 0; i < 50; i++) {
      app.info('line $i ${'x' * 80}');
    }
    await log.flush();

    expect(names(), [
      'revline-20261127-143102-2.log',
      'revline-20261127-143102.log',
    ]);
    expect(log.currentPath, p.join(dir, 'revline-20261127-143102-2.log'));
    final first = File(p.join(dir, 'revline-20261127-143102.log'));
    expect(first.lengthSync(), greaterThanOrEqualTo(4096));
    expect(first.readAsLinesSync().last, endsWith('line 49 ${'x' * 80}'));

    app.info('after');
    await log.flush();
    expect(File(log.currentPath!).readAsLinesSync(), [
      endsWith('  I  app      after'),
    ]);
    final files = await log.files();
    expect(files.map((f) => f.name), [
      'revline-20261127-143102-2.log',
      'revline-20261127-143102.log',
    ]);
    expect(files.map((f) => f.current), [true, false]);
    expect(files.map((f) => f.run).toSet(), {'20261127-143102'});
  });

  test('cap keeps current and previous runs', () async {
    Directory(dir).createSync(recursive: true);
    const old = [
      '20261120-100000',
      '20261121-100000',
      '20261122-100000',
      '20261123-100000',
      '20261126-100000', // the previous run
    ];
    for (final run in old) {
      File('$dir/revline-$run.log').writeAsStringSync('${'x' * 10239}\n');
    }

    final log = make()..start();
    await log.attach(dir, header: ['app: 0.1.10'], capBytes: 32 * 1024);
    // 50 kB + header: the two oldest go, then it is under 32 kB.
    expect(names(), [
      'revline-20261122-100000.log',
      'revline-20261123-100000.log',
      'revline-20261126-100000.log',
      'revline-20261127-143102.log',
    ]);
    expect(sizeOf(names()), lessThanOrEqualTo(32 * 1024));
    for (var i = 0; i < 30; i++) {
      app.info('row $i ${'r' * 50}');
    }
    await log.flush();

    // Next launch with a 1 kB cap: every other run goes, but the current and
    // previous runs stay even though together they are over the cap.
    log.dispose();
    final next = make(at: DateTime(2026, 11, 27, 15))..start();
    await next.attach(dir, header: ['app: 0.1.10'], capBytes: 1024);
    expect(names(), [
      'revline-20261127-143102.log',
      'revline-20261127-150000.log',
    ]);
    expect(sizeOf(names()), greaterThan(1024));
  });

  test('one run over the cap loses its oldest parts only', () async {
    Directory(dir).createSync(recursive: true);
    File('$dir/revline-20261126-100000.log')
        .writeAsStringSync('# app: 0.1.9\n${DebugLog.endMarker}\n');
    const cap = 25 * 1024;
    final log = make(rollover: 4 * 1024)..start();
    await log.attach(dir, header: ['app: 0.1.10'], capBytes: cap);

    // 15 chunks of 41 × 100-byte lines (≈ 60 kB); each chunk fills a part.
    final rec = RevLog.of('record');
    var n = 0;
    for (var chunk = 0; chunk < 15; chunk++) {
      for (var i = 0; i < 41; i++) {
        rec.info('row ${(n++).toString().padLeft(5, '0')} ${'v' * 52}');
      }
      await log.flush();
    }

    expect(log.currentPath, p.join(dir, 'revline-20261127-143102-16.log'));
    final left = names();
    expect(left, contains('revline-20261126-100000.log')); // previous run
    expect(left, contains('revline-20261127-143102-16.log')); // active part
    expect(left, isNot(contains('revline-20261127-143102.log'))); // oldest
    final parts =
        left
            .where((f) => f.startsWith('revline-20261127-143102-'))
            .map((f) => int.parse(f.split('-').last.split('.').first))
            .toList()
          ..sort();
    expect(parts, [for (var p = 17 - parts.length; p <= 16; p++) p]);
    final total = sizeOf(left);
    expect(total, lessThanOrEqualTo(cap));
    expect(total + 4100, greaterThan(cap)); // no more deleted than needed
    expect(
      File('$dir/revline-20261127-143102-15.log').readAsLinesSync().last,
      contains('row 00614'),
    );
  });

  // Review Focus 2. Fake time (testWidgets): no 250 ms tick adds a notification.
  testWidgets('write error: no throw, one warning, ring keeps lines', (
    tester,
  ) async {
    final store = MemStore();
    final log = make(store: store)..start();
    try {
      await log.attach('/mem/debug', header: ['app: 0.1.10']);
      final file = p.join('/mem/debug', 'revline-20261127-143102.log');
      var notes = 0;
      log.addListener(() => notes++);
      final drives = RevLog.of('drives');
      drives.info('before');
      await log.flush();
      expect(store.text(file), endsWith('  I  drives   before\n'));

      store.fail = const FileSystemException('No space left on device');
      expect(() => drives.warning('disk getting full'), returnsNormally);
      expect(log.writeError, isA<FileSystemException>());
      final tries = store.attempts;
      await Future<void>.value(); // the notification is a microtask
      expect(notes, 1);

      for (var i = 0; i < 300; i++) {
        drives.info('later $i');
      }
      expect(() => drives.severe('still failing'), returnsNormally);
      await log.flush();
      await log.markEnded();
      expect(store.attempts, tries); // file writes are dropped

      final storage = log.recent.where((l) => l.area == 'storage');
      expect(storage, hasLength(1));
      expect(storage.single.level, Level.WARNING);
      expect(
        storage.single.text,
        contains(
          '  W  storage  debug log write failed: '
          'FileSystemException: No space left on device',
        ),
      );
      final texts = log.recent.map((l) => l.text).toList();
      for (final t in [
        'disk getting full',
        'later 0',
        'later 299',
        'still failing',
      ]) {
        expect(texts, contains(endsWith(' $t')));
      }
      expect(store.text(file), isNot(contains('write failed')));

      // A successful moveTo clears the error and writing resumes.
      store.fail = null;
      await log.moveTo('/mem/fallback');
      expect(log.writeError, isNull);
      expect(notes, 2);
      drives.warning('back');
      expect(
        store.text(p.join('/mem/fallback', 'revline-20261127-143102.log')),
        endsWith('  W  drives   back\n'),
      );
    } finally {
      log.dispose();
    }
  });

  test('same-second launch gets a suffix', () async {
    final a = make()..start();
    await a.attach(dir, header: ['n: a']);
    expect(a.currentPath, p.join(dir, 'revline-20261127-143102.log'));
    a.dispose();

    final b = make(rollover: 4096)..start();
    await b.attach(dir, header: ['n: b']);
    expect(b.currentPath, p.join(dir, 'revline-20261127-143102a.log'));
    for (var i = 0; i < 50; i++) {
      app.info('line $i ${'x' * 80}');
    }
    await b.flush();
    expect(b.currentPath, p.join(dir, 'revline-20261127-143102a-2.log'));
    b.dispose();

    final c = make()..start();
    await c.attach(dir, header: ['n: c']);
    expect(c.currentPath, p.join(dir, 'revline-20261127-143102b.log'));
    final files = await c.files();
    expect(files.map((f) => f.name), [
      'revline-20261127-143102b.log',
      'revline-20261127-143102a-2.log',
      'revline-20261127-143102a.log',
      'revline-20261127-143102.log',
    ]);
    expect(files.map((f) => f.run), [
      '20261127-143102b',
      '20261127-143102a',
      '20261127-143102a',
      '20261127-143102',
    ]);
  });

  test('ring keeps the last 5000 records', () async {
    final log = make()..start();
    for (var i = 0; i < DebugLog.ringSize + 10; i++) {
      app.info('n$i');
    }
    final recent = log.recent;
    expect(recent, hasLength(5000));
    expect(recent.first.text, endsWith('  I  app      n10'));
    expect(recent.first.area, 'app');
    expect(recent.first.level, Level.INFO);
    expect(recent.last.text, endsWith('  I  app      n5009'));

    // The pre-attach buffer is capped the same way.
    await log.attach(dir, header: ['app: 0.1.10']);
    final lines = File(log.currentPath!).readAsLinesSync();
    expect(lines, hasLength(2 + 5000));
    expect(lines[2], endsWith(' n10'));
    expect(lines.last, endsWith(' n5009'));
  });

  test('level change is live and logged', () async {
    final log = make()..start();
    var notes = 0;
    log.addListener(() => notes++);
    final elm = RevLog.of('elm');

    elm.fine('hidden at basic');
    expect(log.recent, isEmpty);
    expect(log.level, DebugLevel.basic);

    log.setLevel(DebugLevel.detailed);
    expect(log.level, DebugLevel.detailed);
    expect(Logger.root.level, Level.FINE);
    expect(notes, 1);
    elm.fine('shown at detailed');
    elm.finest('hidden at detailed');

    log.setLevel(DebugLevel.verbose);
    expect(Logger.root.level, Level.ALL);
    elm.finest('shown at verbose');

    expect(log.recent.map((l) => l.text), [
      endsWith('  I  app      log level → Detailed'),
      endsWith('  D  elm      shown at detailed'),
      endsWith('  I  app      log level → Verbose'),
      endsWith('  V  elm      shown at verbose'),
    ]);
  });

  test('FlutterError and zone errors land with stack traces', () async {
    final savedOnError = FlutterError.onError;
    final savedPresent = FlutterError.presentError;
    final savedPlatform = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = savedOnError;
      FlutterError.presentError = savedPresent;
      PlatformDispatcher.instance.onError = savedPlatform;
    });
    final presented = <FlutterErrorDetails>[];
    FlutterError.presentError = presented.add;

    final log = make()..start();
    await log.attach(dir, header: ['app: 0.1.10']);
    installErrorHooks(log);

    FlutterError.reportError(
      FlutterErrorDetails(
        exception: StateError('x'),
        stack: StackTrace.current,
      ),
    );
    expect(presented, hasLength(1)); // debug mode still reports to console

    final caught = Completer<void>();
    runZonedGuarded(() => Future<void>(() => throw 'boom'), (e, st) {
      onZoneError(e, st);
      caught.complete();
    });
    await caught.future;

    expect(
      PlatformDispatcher.instance.onError!(StateError('y'), StackTrace.current),
      isTrue,
    );

    // SEVERE is written at once: no flush().
    final recs = records(File(log.currentPath!).readAsStringSync());
    final flutter = recs.singleWhere((r) => r.contains('Flutter error'));
    expect(flutter, contains('  E  app      Flutter error'));
    expect(flutter, contains('\n  error: Bad state: x'));
    expect(flutter, contains('\n  #0 '));
    final zone = recs.singleWhere((r) => r.contains('uncaught error (zone)'));
    expect(zone, contains('  E  app      uncaught error (zone)'));
    expect(zone, contains('\n  error: boom'));
    expect(zone, contains('\n  #0 '));
    final platform = recs.singleWhere(
      (r) => r.contains('uncaught error (platform)'),
    );
    expect(platform, contains('\n  error: Bad state: y'));
    expect(platform, contains('\n  #0 '));
    expect(log.recent.where((l) => l.level == Level.SEVERE), hasLength(3));
  });

  test('moveTo moves the current file and keeps writing', () async {
    final log = make()..start();
    await log.attach(dir, header: ['app: 0.1.10']);
    app.info('before move');
    await log.flush();

    final elsewhere = p.join(tmp.path, 'elsewhere', 'debug');
    final moving = log.moveTo(elsewhere);
    app.info('during move');
    await moving;
    expect(log.currentPath, p.join(elsewhere, 'revline-20261127-143102.log'));
    expect(File(p.join(dir, 'revline-20261127-143102.log')).existsSync(), isFalse);

    app.info('after move');
    await log.flush();
    final lines = File(log.currentPath!).readAsLinesSync();
    expect(lines.first, '# app: 0.1.10');
    expect(lines.skip(2), [
      endsWith('  I  app      before move'),
      endsWith('  I  app      during move'),
      endsWith('  I  app      after move'),
    ]);
    expect(log.writeError, isNull);
    final files = await log.files();
    expect(files.single.path, log.currentPath);
    expect(files.single.current, isTrue);
  });

  test('an unformattable record still lands; error and stack are capped', () {
    final log = make()..start();
    expect(
      () => RevLog.of('ble').warning('bad', _ThrowingToString()),
      returnsNormally,
    );
    expect(
      log.recent.single.text,
      matches(
        RegExp(
          r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  E  app      '
          r'\(unformattable record: Bad state: no toString\)$',
        ),
      ),
    );

    RevLog.of('ble')
        .severe('long', 'e' * 5000, StackTrace.fromString('#0 ${'s' * 5000}'));
    final text = log.recent.last.text;
    expect(text, contains('\n  error: ${'e' * 4000}… (+1000 chars)\n'));
    expect(text, endsWith('\n  #0 ${'s' * 3997}… (+1003 chars)'));
  });

  test('a part that will not open goes on in fallbackDir', () async {
    final store = MemStore();
    final log = make(store: store, rollover: 4096)..start();
    final asked = <Object>[];
    log.fallbackDir = (e) async {
      asked.add(e);
      return '/mem/b';
    };
    await log.attach('/mem/a', header: ['app: 0.1.10']);
    store.failOpenUnder = '/mem/a';
    for (var i = 0; i < 50; i++) {
      app.info('line $i ${'x' * 80}');
    }
    await log.flush();

    expect(log.currentPath, p.join('/mem/b', 'revline-20261127-143102-2.log'));
    expect(log.writeError, isNull);
    expect(asked, hasLength(1));
    expect(asked.single, isA<FileSystemException>());
    final warnings = log.recent.where((l) => l.level == Level.WARNING);
    expect(warnings, hasLength(1));
    expect(warnings.single.area, 'storage');
    expect(
      warnings.single.text,
      contains('debug log moved to fallback /mem/b: FileSystemException'),
    );

    app.info('after');
    await log.flush();
    final moved = store.text(p.join('/mem/b', 'revline-20261127-143102-2.log'));
    expect(moved, contains('debug log moved to fallback /mem/b'));
    expect(moved, contains('  I  app      after'));
    expect(
      store.text(p.join('/mem/a', 'revline-20261127-143102.log')),
      contains('line 49'),
      reason: 'the first part stays where it was',
    );
    final files = await log.files();
    expect(files.map((f) => f.path), [p.join('/mem/b', 'revline-20261127-143102-2.log')]);
  });

  test('attach that will not open goes to fallbackDir; with none, writing stops as before', () async {
    final store = MemStore()..failOpenUnder = '/mem/a';
    final log = make(store: store)..start();
    log.fallbackDir = (_) async => '/mem/b';
    await log.attach('/mem/a', header: ['app: 0.1.10']);
    expect(log.currentPath, p.join('/mem/b', 'revline-20261127-143102.log'));
    expect(log.writeError, isNull);
    app.info('hello');
    await log.flush();
    expect(
      store.text(log.currentPath!),
      allOf(
        startsWith('# app: 0.1.10\n'),
        contains('debug log moved to fallback /mem/b'),
        contains('  I  app      hello'),
      ),
    );

    final stuck = make(store: MemStore()..failOpenUnder = '/mem/a')..start();
    stuck.fallbackDir = (_) async => null;
    await stuck.attach('/mem/a', header: ['app: 0.1.10']);
    expect(stuck.writeError, isA<FileSystemException>());
    expect(stuck.currentPath, isNull);
  });

  test(
    'moveTo whose new folder will not open goes on in fallbackDir',
    () async {
      final store = MemStore();
      final log = make(store: store)..start();
      log.fallbackDir = (_) async => '/mem/b';
      await log.attach('/mem/a', header: ['app: 0.1.10']);
      store.failOpenUnder = '/mem/x';
      await log.moveTo('/mem/x');
      expect(log.currentPath, p.join('/mem/b', 'revline-20261127-143102.log'));
      expect(log.writeError, isNull);
      final warnings = log.recent.where((l) => l.level == Level.WARNING);
      expect(warnings.map((l) => l.text), [
        contains('debug log moved to fallback /mem/b'),
      ]);
      app.info('still here');
      await log.flush();
      expect(
        store.text(log.currentPath!),
        contains('  I  app      still here'),
      );
    },
  );
}

class _ThrowingToString {
  @override
  String toString() => throw StateError('no toString');
}

/// In-memory [LogStore] that records every append and can be made to fail.
class MemStore implements LogStore {
  final files = <String, StringBuffer>{};
  final appends = <String>[];
  int attempts = 0;
  Object? fail;

  /// Opening any path that starts with this fails (a read-only or gone folder).
  String? failOpenUnder;
  String? _open;

  String text(String path) => files[path].toString();

  @override
  Future<void> open(String path) async {
    final under = failOpenUnder;
    if (under != null && path.startsWith(under)) {
      throw FileSystemException('Read-only file system', path);
    }
    _open = path;
    files.putIfAbsent(path, StringBuffer.new);
  }

  @override
  int get length => _open == null ? 0 : files[_open]!.length;

  @override
  void append(String text) {
    attempts++;
    final f = fail;
    if (f != null) throw f;
    files[_open!]!.write(text);
    appends.add(text);
  }

  @override
  Future<void> close() async {
    _open = null;
  }

  @override
  Future<List<(String, int, DateTime)>> list(String dir) async => [
    for (final e in files.entries)
      if (p.equals(p.dirname(e.key), dir))
        (e.key, e.value.length, DateTime(2026, 11, 27)),
  ];

  @override
  Future<String> tail(String path, int bytes) async {
    final s = text(path);
    return s.length > bytes ? s.substring(s.length - bytes) : s;
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
  }

  @override
  Future<void> move(String from, String to) async {
    files[to] = files.remove(from)!;
  }
}
