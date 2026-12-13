// Screenshots of the first-launch folder screen, Settings → Storage and
// Settings → Debug log, for visual review.
// Run: flutter test --update-goldens --tags shots test/storage_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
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
import 'package:revline/data/services/export/exporter.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/logging/logging_view.dart';
import 'package:revline/ui/features/storage/first_launch_view.dart';
import 'package:revline/ui/features/storage/storage_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shot_fonts.dart';
import 'storage_test_fakes.dart';

Future<void> _loadFonts() async {
  final dir = materialFontsDir();
  Future<void> load(String family, List<String> paths) async {
    final l = FontLoader(family);
    for (final f in paths) {
      l.addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await l.load();
  }

  final roboto = [for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) '$dir/$f'];
  await load('Roboto', roboto);
  await load('FlutterTest', roboto);
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  await load('monospace', File(mono).existsSync() ? [mono] : roboto);
  await load('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
  await load('DMSans', ['assets/fonts/DMSans.ttf']);
  RevTokens.debugFontFamily = 'Roboto';
}

const _phone = Size(390, 844);
const _desktop = Size(1280, 820);

const _choicesPhone = [
  FolderChoice(path: '/storage/emulated/0/Documents/Revline', label: 'Documents (phone)', isDefault: true, freeBytes: 41 << 30),
  FolderChoice(path: '/storage/1A2B-3C4D/Documents/Revline', label: 'SD card', freeBytes: 112 << 30),
  FolderChoice(
    path: '/storage/emulated/0/Android/data/com.revline.app/files/Revline',
    label: "Revline's own folder",
    freeBytes: 41 << 30,
    note: ownFolderNote,
  ),
];
const _choicesDesktop = [
  FolderChoice(path: '/home/warwick/Documents/Revline', label: 'Documents', isDefault: true, freeBytes: 310 << 30),
  FolderChoice(path: '/mnt/nas/car/Revline', label: 'NAS', writable: false, whyNot: "Can't reach it (no answer after 3 s)"),
  FolderChoice(path: '', label: 'Choose a folder…'),
];

LogLine _line(int s, Level level, String area, String msg) {
  final t = DateTime(2026, 11, 30, 10, 15, s);
  String two(int n) => n.toString().padLeft(2, '0');
  return LogLine(
    time: t,
    level: level,
    area: area,
    text: '2026-11-30 10:15:${two(s)}.${(s * 37 % 1000).toString().padLeft(3, '0')}  '
        '${RevLog.letter(level)}  ${area.padRight(8)} $msg',
  );
}

final _lines = [
  _line(1, Level.INFO, 'app', 'start: Revline 0.1.16'),
  _line(1, Level.FINE, 'app', 'start: preferences (+38 ms)'),
  _line(1, Level.FINE, 'storage', 'data folder ready (+112 ms)'),
  _line(2, Level.INFO, 'connect', 'connect: vLinker MC+'),
  _line(2, Level.FINE, 'ble', 'vLinker MC+: layout ffe1/ffe1, MTU 247'),
  _line(3, Level.FINE, 'connect', 'Initialising adapter… (+640 ms)'),
  _line(3, Level.FINEST, 'elm', 'TX ATZ'),
  _line(3, Level.FINEST, 'elm', 'RX ELM327 v2.3'),
  _line(4, Level.FINE, 'connect', 'Finding supported sensors… (+1820 ms)'),
  _line(5, Level.INFO, 'connect', 'connected to vLinker MC+ (ble) in 3.12 s, ISO 15765-4 (CAN 11/500), 38 sensors'),
  _line(5, Level.INFO, 'codes', 'identity: VIN WVWZZZ3CZEE012345, ECU ECM-EngineControl, MIL off'),
  _line(6, Level.INFO, 'connect', 'polling 8 PIDs'),
  _line(16, Level.FINE, 'connect', '12.4 Hz, 124 cycles, 0 timeouts, slowest 142 ms'),
  _line(21, Level.WARNING, 'connect', 'link lost'),
  _line(21, Level.INFO, 'connect', 'reconnect attempt 1 in 1 s'),
  _line(23, Level.INFO, 'connect', 'reconnected after 2.3 s (attempt 1)'),
  _line(30, Level.SEVERE, 'app', 'uncaught error: Bad state: example only'),
];

final _files = [
  LogFileInfo(
    path: '/home/warwick/Documents/Revline/debug/revline-20261130-101501.log',
    name: 'revline-20261130-101501.log',
    bytes: 182 << 10,
    modified: DateTime(2026, 11, 30, 10, 21),
    closedCleanly: false,
    current: true,
    run: '20261130-101501',
  ),
  LogFileInfo(
    path: '/home/warwick/Documents/Revline/debug/revline-20261129-191204.log',
    name: 'revline-20261129-191204.log',
    bytes: 3 << 20,
    modified: DateTime(2026, 11, 29, 20, 3),
    closedCleanly: false,
    current: false,
    run: '20261129-191204',
  ),
  LogFileInfo(
    path: '/home/warwick/Documents/Revline/debug/revline-20261128-083010.log',
    name: 'revline-20261128-083010.log',
    bytes: 640 << 10,
    modified: DateTime(2026, 11, 28, 8, 52),
    closedCleanly: true,
    current: false,
    run: '20261128-083010',
  ),
];

class _ShotLog extends FakeLog {
  _ShotLog() : super(fileList: _files, lines: _lines, path: _files.first.path);
  @override
  bool? get previousRunClean => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'debugLevel': 'detailed'});
    prefs = await SharedPreferences.getInstance();
  });

  Future<void> shoot(
    WidgetTester tester,
    String name, {
    required Size size,
    required String preset,
    required Widget home,
    List<FolderChoice> choices = _choicesDesktop,
    String? fallback,
    Future<void> Function()? before,
  }) async {
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsRepository(prefs)..setPreset(Presets.byId(preset));
    final folder = FakeFolder(prefs, choices: choices, chosen: true, fallback: fallback);
    final log = _ShotLog();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider<DataFolder>.value(value: folder),
        ChangeNotifierProvider<DebugLog>.value(value: log),
        Provider<Exporter>.value(value: FakeExporter(folder, log, prefs)),
      ],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: Presets.byId(preset).toTheme(), home: home),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await before?.call();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
  }

  testWidgets('first launch', (tester) async {
    await shoot(tester, 'storage_first_launch_phone',
        size: _phone,
        preset: 'garage',
        choices: _choicesPhone,
        home: FirstLaunchView(folder: FakeFolder(prefs, choices: _choicesPhone), onDone: () {}));
    await shoot(tester, 'storage_first_launch_desktop',
        size: _desktop,
        preset: 'studio',
        home: FirstLaunchView(folder: FakeFolder(prefs, choices: _choicesDesktop), onDone: () {}));
  });

  testWidgets('storage page', (tester) async {
    await shoot(tester, 'storage_page_studio', size: _desktop, preset: 'studio', home: const StorageView());
    await shoot(tester, 'storage_page_garage',
        size: _phone,
        preset: 'garage',
        fallback: "The SD card isn't there, so Revline is using its own folder for now.",
        home: const StorageView());
  });

  testWidgets('debug log', (tester) async {
    await shoot(tester, 'debuglog_page_phone', size: _phone, preset: 'garage', home: const LoggingView(initialTab: 3));
    await shoot(tester, 'debuglog_page_desktop', size: _desktop, preset: 'studioNight', home: const LoggingView(initialTab: 3));
    await shoot(tester, 'debuglog_live_studio', size: _desktop, preset: 'studio', home: const LoggingView(initialTab: 3), before: () async {
      await tester.tap(find.byKey(const ValueKey('debug:tab:live')));
    });
    await shoot(tester, 'debuglog_files_phone', size: _phone, preset: 'telemetry', home: const LoggingView(initialTab: 3), before: () async {
      await tester.tap(find.byKey(const ValueKey('debug:tab:files')));
    });
    await shoot(tester, 'debuglog_export_phone', size: _phone, preset: 'garage', home: const LoggingView(initialTab: 3), before: () async {
      await tester.tap(find.byKey(const ValueKey('debug:export')));
    });
  });

  testWidgets('data logging & diagnostics (PROD-040.18)', (tester) async {
    for (final (i, name) in [(0, 'recording'), (1, 'quality'), (2, 'benchmark')]) {
      await shoot(tester, 'logging_${name}_phone', size: _phone, preset: 'studioNight', home: LoggingView(initialTab: i));
    }
    await shoot(tester, 'logging_recording_desktop', size: _desktop, preset: 'garage', home: const LoggingView());
    await shoot(tester, 'logging_recording_extras_desktop', size: const Size(1280, 2000), preset: 'studioNight', home: const LoggingView());
  });

  testWidgets('sidebar mark is the Flutter logo for now', (tester) async {
    await tester.binding.setSurfaceSize(_desktop);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsRepository(prefs)..setPreset(Presets.byId('studio'));
    final care = CareRepository(prefs, imperial: false);
    final folder = FakeFolder(prefs, chosen: true);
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
      child: RevlineApp(folder: folder),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FlutterLogo), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/brand_flutter_logo.png'));
  });
}
