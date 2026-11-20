import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/repositories/care_repository.dart';
import 'data/repositories/link_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/repositories/vehicle_repository.dart';
import 'ui/core/tokens.dart';
import 'ui/core/units.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();

  final settings = SettingsRepository(prefs);
  final care = CareRepository(prefs, imperial: settings.units == UnitSystem.imperial);
  final link = LinkRepository();
  final vehicle = VehicleRepository()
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

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: care),
      ChangeNotifierProvider.value(value: link),
      ChangeNotifierProvider.value(value: vehicle),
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
