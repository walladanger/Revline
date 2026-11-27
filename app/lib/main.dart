import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/repositories/care_repository.dart';
import 'data/repositories/drive_library.dart';
import 'data/repositories/link_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/repositories/pack_repository.dart';
import 'data/repositories/vehicle_repository.dart';
import 'data/services/reminder_service.dart';
import 'ui/core/tokens.dart';
import 'ui/core/units.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Native Android code isn't seen by Flutter's licence collector; list it here.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['usb-serial-for-android'], await rootBundle.loadString('assets/licenses/usb-serial-for-android.txt'));
  });
  final prefs = await SharedPreferences.getInstance();

  final settings = SettingsRepository(prefs);
  final care = CareRepository(prefs, imperial: settings.units == UnitSystem.imperial);
  final link = LinkRepository();
  final drives = DriveLibrary(prefs);
  final vehicle = VehicleRepository()
    ..drivesDir = drives.dir
    ..onDrivenKm = (km) {
      if (settings.autoOdometer) care.addDrivenKm(km);
    }
    ..onFrame = link.sendFrame
    ..onAlarm = (_) {
      HapticFeedback.vibrate();
      if (settings.alarmSound) SystemSound.play(SystemSoundType.alert);
    };
  vehicle.setAlarmRules(settings.alarmRules);
  settings.addListener(() {
    if (!identical(vehicle.alarmRules, settings.alarmRules)) vehicle.setAlarmRules(settings.alarmRules);
  });

  // On-device maintenance notifications (ok → due soon → overdue).
  final reminders = ReminderService(prefs);
  Future<void> checkCare() => reminders.check(care.sorted, settings.unitsHelper.distance, enabled: settings.reminders);
  unawaited(reminders.init().then((_) async {
    if (settings.reminders && !(prefs.getBool('notifAsked') ?? false)) {
      await prefs.setBool('notifAsked', true);
      await reminders.requestPermission();
    }
    await checkCare();
  }));
  care.addListener(checkCare);

  // Data packs: per-make knowledge installed from a source or a file.
  final packs = PackRepository(prefs);
  unawaited(packs.init());
  vehicle.addListener(() => packs.setVin(vehicle.vin));

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: care),
      ChangeNotifierProvider.value(value: link),
      ChangeNotifierProvider.value(value: vehicle),
      ChangeNotifierProvider.value(value: packs),
      ChangeNotifierProvider.value(value: drives),
      Provider.value(value: reminders),
    ],
    child: const RevlineApp(),
  ));
}

class RevlineApp extends StatelessWidget {
  const RevlineApp({super.key});

  @override
  Widget build(BuildContext context) {
    final preset = context.select<SettingsRepository, RevTokens>((s) => s.preset);
    return MaterialApp(
      title: 'Revline',
      debugShowCheckedModeBanner: false,
      theme: preset.toTheme(),
      themeAnimationDuration: const Duration(milliseconds: 250),
      home: const Shell(),
    );
  }
}
