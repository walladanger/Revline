import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/link_repository.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/main.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('demo connect shows live gauges, every preset renders', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsRepository(prefs);
    final vehicle = VehicleRepository();
    final care = CareRepository(prefs, imperial: true);
    await tester.binding.setSurfaceSize(const Size(1280, 900));

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: care),
        ChangeNotifierProvider.value(value: care.garage),
        ChangeNotifierProvider(create: (_) => LinkRepository()),
        ChangeNotifierProvider.value(value: vehicle),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
      ],
      child: const RevlineApp(),
    ));
    expect(find.text('No adapter connected'), findsOneWidget);

    await tester.runAsync(() async {
      await vehicle.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      for (var i = 0; i < 100 && !vehicle.isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 600));
    expect(vehicle.isConnected, isTrue);
    expect(vehicle.values[0x0D], isNotNull);
    expect(find.textContaining('All ('), findsOneWidget);
    expect(find.text('Demo car'), findsOneWidget);

    for (final p in Presets.all) {
      settings.setPreset(p);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: 'preset ${p.id}');
    }

    await tester.runAsync(() => vehicle.disconnect());
    await tester.pump(const Duration(seconds: 1));
  });
}
