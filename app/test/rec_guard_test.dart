import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_test_fakes.dart';

/// 0.1.17: a forgotten recording stops on its own (Warwick, 2026-12-01: the
/// overnight demo recording "was definitely NOT meant to be left on all
/// night"), and Android phones on Revline's own folder are offered the move.

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 15)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// The demo ELM327 behind a link that reports itself as Wi-Fi, so Revline
/// treats it as a real car (the demo-car rule doesn't apply).
class _CarTransport extends DemoTransport {
  _CarTransport(DemoElm327 elm) : super(elm: elm, latency: const Duration(milliseconds: 1));
  @override
  TransportKind get kind => TransportKind.wifi;
}

/// An adapter that never answers the connect (keeps a reconnect failing).
class _DeadTransport implements ObdTransport {
  @override
  TransportKind get kind => TransportKind.wifi;
  @override
  String get name => 'Dead adapter';
  @override
  Stream<Uint8List> get incoming => const Stream.empty();
  @override
  bool get isConnected => false;
  @override
  Future<void> get done => Completer<void>().future;
  @override
  Future<void> connect() async => throw StateError('No adapter answered');
  @override
  Future<void> write(Uint8List data) async {}
  @override
  Future<void> disconnect() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ElmSession.rejectedByAdapter.clear);

  group('forgotten recordings stop on their own', () {
    late Directory tmp;
    late DebugLog log;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('revline_guard');
      log = DebugLog()..start();
    });
    tearDown(() {
      log.dispose();
      tmp.deleteSync(recursive: true);
    });

    VehicleRepository repo({Duration quiet = const Duration(seconds: 1)}) => VehicleRepository()
      ..csvDir = (() async => '${tmp.path}/csv')
      ..drivesDir = (() async => '${tmp.path}/drives')
      ..autoStopQuiet = quiet
      ..demoOffScreenStop = const Duration(seconds: 1)
      ..autoStopCheckEvery = const Duration(milliseconds: 50);

    Future<void> record(VehicleRepository v) async {
      await v.startLog([pidById[0x0C]!, pidById[0x0D]!], const Units(UnitSystem.metric));
      await waitFor(() => v.logRows > 1);
    }

    test('real car: engine off and standing still for the quiet time → stopped, marked, said once', () async {
      final elm = DemoElm327();
      final v = repo();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('A5', () => _CarTransport(elm)));
      await record(v);
      final drive = v.sessionPath!;

      // Engine running: nothing happens, even well past the quiet time.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(v.logging, isTrue);

      elm.engineRunning = false;
      // The note is set once the files are closed (logging goes false first).
      await waitFor(() => v.autoStopNote != null);
      expect(v.logging, isFalse);
      expect(v.state, ConnState.connected, reason: 'only the recording stops, not the connection');
      expect(v.diagnosticsReport(), contains('recording stopped automatically: the engine was off for 1 s'));
      expect(log.recent.any((l) => l.text.contains('stopped automatically: the engine was off for 1 s')), isTrue);
      expect(File(drive).readAsStringSync(), contains('auto stop: car quiet'));
      expect(v.takeAutoStopNote(), 'Recording stopped on its own: the engine was off for 1 s.');
      expect(v.takeAutoStopNote(), isNull, reason: 'said once');
    });

    test('real car: the engine starting again restarts the count', () async {
      final elm = DemoElm327();
      final v = repo(quiet: const Duration(milliseconds: 1500));
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('A5', () => _CarTransport(elm)));
      await record(v);
      for (var i = 0; i < 3; i++) {
        elm.engineRunning = false;
        await Future<void>.delayed(const Duration(milliseconds: 900));
        elm.engineRunning = true;
        await waitFor(() => (v.values[0x0C] ?? 0) > 100);
      }
      expect(v.logging, isTrue, reason: '3 × 0.9 s off is never 1.5 s in a row');
    });

    test('real car: the setting off keeps recording', () async {
      final elm = DemoElm327()..engineRunning = false;
      final v = repo()..autoStopRecording = false;
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('A5', () => _CarTransport(elm)));
      await record(v);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      expect(v.logging, isTrue);
    });

    test('real car: a link lost and not back for the quiet time → stopped', () async {
      var made = 0;
      _CarTransport? first;
      final v = repo();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('A5', () {
        if (made++ == 0) return first = _CarTransport(DemoElm327());
        return _DeadTransport();
      }));
      await record(v);
      await first!.disconnect();
      await waitFor(() => !v.logging);
      expect(v.diagnosticsReport(), contains('recording stopped automatically: the adapter link was lost for 1 s'));
    });

    test('demo car: off screen for the limit → stopped; on screen it keeps going', () async {
      final v = repo();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      await record(v);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(v.logging, isTrue, reason: 'on screen');

      v.setOnScreen(false);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      v.setOnScreen(true);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(v.logging, isTrue, reason: 'coming back on screen resets the clock');

      v.setOnScreen(false);
      await waitFor(() => !v.logging);
      expect(v.diagnosticsReport(), contains('recording stopped automatically: demo car, Revline off screen for 1 s'));
      expect(v.autoStopNote, contains('demo car'));
    });

    test('a recording stopped by hand leaves no guard behind', () async {
      final elm = DemoElm327();
      final v = repo();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(TransportSpec('A5', () => _CarTransport(elm)));
      await record(v);
      await v.stopLog();
      elm.engineRunning = false;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(v.autoStopNote, isNull);
      expect(v.diagnosticsReport(), isNot(contains('stopped automatically')));
    });

    test('the setting is saved and defaults to on', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = SettingsRepository(prefs);
      expect(s.autoStopRecording, isTrue);
      s.setAutoStopRecording(false);
      expect(SettingsRepository(prefs).autoStopRecording, isFalse);
    });
  });

  group('shell', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<VehicleRepository> pumpApp(WidgetTester tester, FakeFolder folder) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = SettingsRepository(prefs);
      final care = CareRepository(prefs, imperial: false);
      final v = VehicleRepository();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: care),
          ChangeNotifierProvider.value(value: care.garage),
          ChangeNotifierProvider.value(value: LinkRepository()),
          ChangeNotifierProvider.value(value: v),
          ChangeNotifierProvider.value(value: PackRepository(prefs)),
          ChangeNotifierProvider.value(value: DriveLibrary(prefs)),
          ChangeNotifierProvider<DataFolder>.value(value: folder),
          ChangeNotifierProvider<DebugLog>.value(value: FakeLog(path: '${folder.root}/debug/revline-x.log')),
        ],
        child: RevlineApp(folder: folder),
      ));
      await tester.pumpAndSettle();
      return v;
    }

    testWidgets('an automatic stop shows once as a snack bar', (tester) async {
      final v = await pumpApp(tester, FakeFolder(prefs, chosen: true));
      v.autoStopNote = 'Recording stopped on its own: the engine was off for 5 min.';
      // Any change notifies; a disconnect while idle is the cheapest one.
      await tester.runAsync(() => v.disconnect(reason: DisconnectBy.topBar));
      await tester.pump();
      await tester.pump();
      expect(find.text('Recording stopped on its own: the engine was off for 5 min. The drive is saved in Drives.'), findsOneWidget);
      expect(v.autoStopNote, isNull);
    });

    testWidgets("own folder: the notice offers Documents once, and Move moves there", (tester) async {
      final folder = _OwnFolder(prefs);
      await pumpApp(tester, folder);
      expect(find.byKey(const ValueKey('ownFolderNotice')), findsOneWidget);
      expect(find.textContaining('Android deletes this folder if Revline is uninstalled'), findsOneWidget);
      await tester.tap(find.text('Move to Documents'));
      await tester.pumpAndSettle();
      expect(folder.changed, ('/storage/emulated/0/Documents/Revline', true));
      expect(folder.skipped, {'${_OwnFolder.own}/debug/revline-x.log'}, reason: 'the open log stays put');
      expect(find.text('Folder changed: 3 files moved.'), findsOneWidget);
      expect(folder.ownFolderNoticeShown, isTrue);

      // Next launch: not again.
      final again = _OwnFolder(prefs);
      await pumpApp(tester, again);
      expect(find.byKey(const ValueKey('ownFolderNotice')), findsNothing);
    });

    testWidgets('own folder: Keep here keeps it and never asks again', (tester) async {
      final folder = _OwnFolder(prefs);
      await pumpApp(tester, folder);
      await tester.tap(find.text('Keep here'));
      await tester.pumpAndSettle();
      expect(folder.changed, isNull);
      expect(folder.ownFolderNoticeShown, isTrue);
    });

    testWidgets("own folder: a Documents that can't be used says why", (tester) async {
      final folder = _OwnFolder(prefs, docsWhyNot: "Can't write to this folder");
      await pumpApp(tester, folder);
      await tester.tap(find.text('Move to Documents'));
      await tester.pumpAndSettle();
      expect(folder.changed, isNull);
      expect(find.textContaining("Documents can't be used on this phone (Can't write to this folder)"), findsOneWidget);
    });

    testWidgets('a folder that stays with the app shows no notice', (tester) async {
      await pumpApp(tester, FakeFolder(prefs, chosen: true));
      expect(find.byKey(const ValueKey('ownFolderNotice')), findsNothing);
    });
  });
}

/// A phone whose data folder is Revline's own (deleted on uninstall).
class _OwnFolder extends FakeFolder {
  _OwnFolder(super.prefs, {this.docsWhyNot}) : super(chosen: true) {
    _here = own;
  }

  static const own = '/storage/emulated/0/Android/data/com.revline.revline/files/Revline';
  final String? docsWhyNot;
  late String _here;

  @override
  String get root => changed?.$1 ?? _here;

  @override
  Future<bool> rootDeletedOnUninstall() async => root == own;

  @override
  Future<FolderChoice?> documentsChoice() async => FolderChoice(
    path: '/storage/emulated/0/Documents/Revline',
    label: 'Documents',
    isDefault: true,
    writable: docsWhyNot == null,
    whyNot: docsWhyNot,
  );
}
