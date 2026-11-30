import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/export/exporter.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/drives/drives_view.dart';
import 'package:revline/ui/features/storage/first_launch_view.dart';
import 'package:revline/ui/features/storage/storage_view.dart';
import 'package:revline/ui/shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_test_fakes.dart';

const _docs = FolderChoice(path: '/home/u/Documents/Revline', label: 'Documents', isDefault: true, freeBytes: 40 << 30);
const _nas = FolderChoice(
  path: '/mnt/nas/Revline',
  label: 'NAS',
  writable: false,
  whyNot: "Can't write there (read-only)",
);
const _usb = FolderChoice(path: '/media/usb/Revline', label: 'USB stick', freeBytes: 8 << 30);
const _picker = FolderChoice(path: '', label: 'Choose a folder…');

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> pumpApp(WidgetTester tester, FakeFolder folder, {VoidCallback? onChosen}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsRepository(prefs);
    final care = CareRepository(prefs, imperial: false);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider.value(value: LinkRepository()),
        ChangeNotifierProvider.value(value: VehicleRepository()),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
        ChangeNotifierProvider.value(value: DriveLibrary(prefs)),
        ChangeNotifierProvider<DataFolder>.value(value: folder),
      ],
      child: RevlineApp(folder: folder, onFolderChosen: () async => onChosen?.call()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> pumpPage(WidgetTester tester, Widget page, {required FakeFolder folder, FakeExporter? exporter}) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final log = FakeLog(path: '/home/u/Documents/Revline/debug/revline-20261130-101500.log');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: SettingsRepository(prefs)),
        ChangeNotifierProvider<DataFolder>.value(value: folder),
        ChangeNotifierProvider<DebugLog>.value(value: log),
        Provider<Exporter>.value(value: exporter ?? FakeExporter(folder, log, prefs)),
      ],
      child: MaterialApp(theme: Presets.byId('garage').toTheme(), home: page),
    ));
    await tester.pumpAndSettle();
  }

  group('first launch', () {
    testWidgets('shows until a folder is chosen; Continue saves it and opens the app', (tester) async {
      final folder = FakeFolder(prefs, choices: const [_docs, _usb, _picker]);
      var chosen = 0;
      await pumpApp(tester, folder, onChosen: () => chosen++);
      expect(find.text('Where should Revline keep its files?'), findsOneWidget);
      expect(find.byType(Shell), findsNothing);
      expect(find.text('40.0 GB free'), findsOneWidget);
      expect(find.text('Choose a folder…'), findsOneWidget);

      await tester.tap(find.text('USB stick'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('firstLaunch:continue')));
      await tester.pumpAndSettle();
      expect(folder.chosenRoot, '/media/usb/Revline');
      expect(chosen, 1);
      expect(find.byType(FirstLaunchView), findsNothing);
      expect(find.byType(Shell), findsOneWidget);
    });

    testWidgets('a folder already chosen goes straight to the app', (tester) async {
      await pumpApp(tester, FakeFolder(prefs, choices: const [_docs], chosen: true));
      expect(find.byType(FirstLaunchView), findsNothing);
      expect(find.byType(Shell), findsOneWidget);
    });

    testWidgets('a greyed choice shows why and cannot be picked', (tester) async {
      final folder = FakeFolder(prefs, choices: const [_docs, _nas]);
      await pumpApp(tester, folder);
      expect(find.text("Can't write there (read-only)"), findsOneWidget);
      await tester.tap(find.text('NAS'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('firstLaunch:continue')));
      await tester.pumpAndSettle();
      expect(folder.chosenRoot, '/home/u/Documents/Revline'); // the default, not the NAS
    });
  });

  group('Settings → Storage', () {
    testWidgets('shows the folder, free space and what is in it', (tester) async {
      final folder = FakeFolder(prefs, choices: const [_docs, _usb], chosen: true);
      await pumpPage(tester, const StorageView(), folder: folder);
      expect(find.text('/home/u/Documents/Revline'), findsOneWidget);
      expect(find.text('40.0 GB free on this drive'), findsOneWidget);
      expect(find.text('Debug logs'), findsOneWidget);
      expect(find.text('3.0 MB · 3 files'), findsOneWidget); // debug is index 2
      expect(find.byKey(const ValueKey('storage:fallback')), findsNothing);
    });

    testWidgets('the fallback reason shows as a banner', (tester) async {
      final folder = FakeFolder(prefs, chosen: true, fallback: "The SD card isn't there, so Revline is using its own folder for now.");
      await pumpPage(tester, const StorageView(), folder: folder);
      expect(find.byKey(const ValueKey('storage:fallback')), findsOneWidget);
      expect(find.textContaining("SD card isn't there"), findsOneWidget);
    });

    testWidgets('Change folder → Start empty switches without moving, skipping the live log', (tester) async {
      final folder = FakeFolder(prefs, choices: const [_docs, _usb], chosen: true);
      await pumpPage(tester, const StorageView(), folder: folder);
      await tester.tap(find.byKey(const ValueKey('storage:change')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USB stick'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('storage:useFolder')));
      await tester.pumpAndSettle();
      expect(find.text('Move your files?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('storage:startEmpty')));
      await tester.pumpAndSettle();
      expect(folder.changed, ('/media/usb/Revline', false));
      expect(folder.skipped, {'/home/u/Documents/Revline/debug/revline-20261130-101500.log'});
      expect(find.text('/media/usb/Revline'), findsOneWidget);
      expect(find.textContaining('Folder changed.'), findsOneWidget);
    });

    testWidgets('Move files moves them', (tester) async {
      final folder = FakeFolder(prefs, choices: const [_docs, _usb], chosen: true);
      await pumpPage(tester, const StorageView(), folder: folder);
      await tester.tap(find.byKey(const ValueKey('storage:change')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USB stick'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('storage:useFolder')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('storage:move')));
      await tester.pumpAndSettle();
      expect(folder.changed, ('/media/usb/Revline', true));
      expect(find.textContaining('3 files moved'), findsOneWidget);
    });

    testWidgets('Export all data passes only the ticked folders', (tester) async {
      final folder = FakeFolder(prefs, chosen: true);
      final exporter = FakeExporter(folder, FakeLog(), prefs);
      await pumpPage(tester, const StorageView(), folder: folder, exporter: exporter);
      await tester.tap(find.byKey(const ValueKey('storage:exportAll')));
      await tester.pumpAndSettle();
      expect(find.textContaining('It is not redacted'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exportAll:packs')));
      await tester.tap(find.byKey(const ValueKey('exportAll:csv')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exportAll:go')));
      await tester.pumpAndSettle();
      expect(exporter.allInclude, {DataKind.drives, DataKind.debug, DataKind.terminal});
    });
  });

  testWidgets('the Drives menu offers Storage settings…', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final folder = FakeFolder(prefs, chosen: true);
    final log = FakeLog();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: SettingsRepository(prefs)),
        ChangeNotifierProvider.value(value: DriveLibrary(prefs)),
        ChangeNotifierProvider<DataFolder>.value(value: folder),
        ChangeNotifierProvider<DebugLog>.value(value: log),
        Provider<Exporter>.value(value: FakeExporter(folder, log, prefs)),
      ],
      child: MaterialApp(theme: Presets.byId('garage').toTheme(), home: const DrivesView()),
    ));
    // The library keeps a spinner going while it looks for its folder.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.tap(find.byTooltip('Drives folder'));
    await settle();
    await tester.tap(find.text('Storage settings…'));
    await settle();
    expect(find.byType(StorageView), findsOneWidget);
  });
}
