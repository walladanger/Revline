import 'dart:async';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/repositories/care_repository.dart';
import 'data/repositories/drive_library.dart';
import 'data/repositories/garage_repository.dart';
import 'data/repositories/link_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/repositories/simulator_repository.dart';
import 'data/repositories/pack_repository.dart';
import 'data/repositories/vehicle_repository.dart';
import 'data/services/export/exporter.dart';
import 'data/services/frame_stats.dart';
import 'data/services/log/debug_log.dart';
import 'data/services/log/scan_recorder.dart';
import 'data/services/log/debug_settings.dart';
import 'data/services/log/error_hooks.dart';
import 'data/services/platform/io_bits.dart' show homeAndUser;
import 'data/services/reminder_service.dart';
import 'data/services/storage/data_folder.dart';
import 'data/services/storage/platform_storage.dart';
import 'ui/core/log_route_observer.dart';
import 'ui/core/tokens.dart';
import 'ui/core/units.dart';
import 'ui/features/storage/first_launch_view.dart';
import 'ui/shell.dart';
import 'version.dart';

final _app = RevLog.of('app');

Future<void> main() async {
  // The debug log listens from the first line, so start-up and any crash are
  // in it. Records stay in memory until the log has a folder (attachLog).
  final log = DebugLog.instance..start();
  installErrorHooks(log);
  await runZonedGuarded(_run, (e, st) => _app.severe('uncaught error (zone)', e, st));
}

Future<void> _run() async {
  final sw = Stopwatch()..start();
  void step(String what) => _app.fine('start: $what (+${sw.elapsedMilliseconds} ms)');
  final log = DebugLog.instance;
  WidgetsFlutterBinding.ensureInitialized();
  _app.info('start: Revline $appVersion');
  // Frame timings for Settings → See-through bars (Live screen only).
  FrameStats.instance.start();
  // Native Android code isn't seen by Flutter's licence collector; list it here.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['usb-serial-for-android'], await rootBundle.loadString('assets/licenses/usb-serial-for-android.txt'));
  });
  final prefs = await SharedPreferences.getInstance();
  step('preferences');

  final settings = SettingsRepository(prefs);
  bindDebugSettings(settings, log);

  // Where drives, CSVs, debug logs, exports and packs go (Settings → Storage).
  final platform = PlatformStorage();
  final folder = DataFolder(prefs, platform: platform);
  await folder.init();
  step('data folder');
  final (home, user) = homeAndUser();
  if (home != null) log.redactor.noteHome(home, user: user);
  log.fallbackDir = (e) => folder.fallbackFor(DataKind.debug, e);
  final exporter = Exporter(folder: folder, log: log, prefs: prefs);

  final imperial = settings.units == UnitSystem.imperial;
  // The garage: every car with its own Care and last-read data. Care follows
  // the loaded car.
  final garage = GarageRepository(prefs, imperial: imperial);
  final care = CareRepository(prefs, imperial: imperial, garage: garage);
  final link = LinkRepository();
  final simulator = SimulatorRepository();
  final drives = DriveLibrary(prefs, defaultDir: () => folder.ensure(DataKind.drives));
  final vehicle = VehicleRepository()
    ..drivesDir = drives.dir
    ..csvDir = (() => folder.ensure(DataKind.csv))
    ..terminalDir = (() => folder.ensure(DataKind.terminal))
    ..onDrivenKm = (km) {
      if (settings.autoOdometer) care.addDrivenKm(km);
    }
    ..onFrame = link.sendFrame
    ..onAlarm = (fresh) {
      RevLog.of('alarms').info('fired: ${fresh.map((a) => 'PID ${a.rule.pid.toRadixString(16).toUpperCase()} ${a.high ? 'high' : 'low'} at ${a.value.toStringAsFixed(1)}').join(', ')}');
      HapticFeedback.vibrate();
      if (settings.alarmSound) SystemSound.play(SystemSoundType.alert);
    };
  garage.attach(vehicle);
  vehicle.setAlarmRules(settings.alarmRules);
  vehicle.autoStopRecording = settings.autoStopRecording;
  settings.addListener(() {
    if (!identical(vehicle.alarmRules, settings.alarmRules)) vehicle.setAlarmRules(settings.alarmRules);
    vehicle.autoStopRecording = settings.autoStopRecording;
  });

  // On-device maintenance notifications (ok → due soon → overdue).
  final reminders = ReminderService(prefs);
  Future<void> checkCare() => reminders.check(garage.cars, settings.unitsHelper.distance,
      enabled: settings.reminders, migratedCarId: garage.migratedCarId);
  unawaited(reminders.init().then((_) async {
    if (settings.reminders && !(prefs.getBool('notifAsked') ?? false)) {
      await prefs.setBool('notifAsked', true);
      await reminders.requestPermission();
    }
    await checkCare();
  }));
  garage.addListener(checkCare);

  // Data packs: per-make knowledge installed from a source or a file.
  final packs = PackRepository(prefs, dir: () => folder.ensure(DataKind.packs));
  unawaited(packs.init());
  // Pack data follows the car on the line, else the loaded garage car.
  void followVin() => packs.setVin(vehicle.isConnected ? (vehicle.vin ?? garage.loaded?.vin) : garage.loaded?.vin);
  vehicle.addListener(followVin);
  garage.addListener(followVin);
  followVin();
  step('repositories');

  // The log file opens once a folder is chosen (now, or on the first-launch
  // screen); everything logged until then goes into it first.
  Future<void> attachLog() async {
    if (log.currentPath != null) return;
    final now = DateTime.now();
    final offset = now.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final hh = offset.inHours.abs().toString().padLeft(2, '0');
    final mm = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    await log.attach(await folder.ensure(DataKind.debug), capBytes: settings.debugCapMb << 20, header: [
      'app: Revline $appVersion',
      'platform: ${await platform.deviceDescription()}',
      'locale: ${PlatformDispatcher.instance.locale.toLanguageTag()} · time zone: ${now.timeZoneName} (UTC$sign$hh:$mm)',
      'data folder: ${folder.root}',
      'level: ${settings.debugLevel.label}',
      'launched: ${_stamp(now)}',
    ]);
    step('debug log ${log.currentPath}');
  }

  if (folder.chosen) await attachLog();

  // Session end goes into the log; a run without it shows as "ended early".
  AppLifecycleListener(
    onResume: () {
      _app.info('resumed');
      vehicle.setOnScreen(true);
    },
    onPause: () {
      _app.info('paused');
      vehicle.setOnScreen(false);
    },
    onDetach: () {
      _app.info('detached');
      unawaited(simulator.shutdown());
      unawaited(log.markEnded());
    },
    onExitRequested: () async {
      _app.info('exit requested');
      await simulator.shutdown();
      await log.markEnded();
      return AppExitResponse.exit;
    },
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => _app.fine('first frame after ${sw.elapsedMilliseconds} ms'));

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: garage),
      ChangeNotifierProvider.value(value: care),
      ChangeNotifierProvider.value(value: link),
      ChangeNotifierProvider.value(value: simulator),
      ChangeNotifierProvider.value(value: vehicle),
      ChangeNotifierProvider.value(value: packs),
      ChangeNotifierProvider.value(value: drives),
      ChangeNotifierProvider.value(value: folder),
      ChangeNotifierProvider.value(value: log),
      Provider.value(value: exporter),
      Provider.value(value: ScanRecorder(vehicle: vehicle, debug: log, dir: () => folder.ensure(DataKind.debug))),
      Provider.value(value: reminders),
      Provider.value(value: platform),
    ],
    child: RevlineApp(folder: folder, onFolderChosen: attachLog),
  ));
}

String _stamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class RevlineApp extends StatelessWidget {
  /// [folder] null (tests): straight to the app. Otherwise the first-launch
  /// folder screen comes first until a folder is chosen, then
  /// [onFolderChosen] runs (the debug log opens its file there).
  const RevlineApp({super.key, this.folder, this.onFolderChosen});

  final DataFolder? folder;
  final Future<void> Function()? onFolderChosen;

  static final _routes = LogRouteObserver();

  @override
  Widget build(BuildContext context) {
    final preset = context.select<SettingsRepository, RevTokens>((s) => s.preset);
    final f = folder;
    return MaterialApp(
      title: 'Revline',
      debugShowCheckedModeBanner: false,
      theme: preset.toTheme(),
      themeAnimationDuration: const Duration(milliseconds: 250),
      navigatorObservers: [_routes],
      home: f == null
          ? const Shell()
          : ListenableBuilder(
              listenable: f,
              builder: (context, _) => f.chosen
                  ? const Shell()
                  : FirstLaunchView(folder: f, onDone: () => unawaited(onFolderChosen?.call())),
            ),
    );
  }
}
