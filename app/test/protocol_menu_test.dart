// The connect sheet's Protocol menu lists every ELM protocol, including the
// user CAN protocols B and C, and says J1939 trucks are not supported yet.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/connect/connect_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockStreamHandler(
      const EventChannel('revline/usb/events'), MockStreamHandler.inline(onListen: (_, _) {})));

  test('menu labels', () {
    expect(protocolMenuLabel(ObdProtocol.can11_500), '6 · ISO 15765-4 (CAN 11/500)');
    expect(protocolMenuLabel(ObdProtocol.user1), 'B · USER1 CAN (11/125 by default)');
    expect(protocolMenuLabel(ObdProtocol.user2), 'C · USER2 CAN (11/50 by default)');
    expect(protocolMenuLabel(ObdProtocol.j1939), 'A · SAE J1939 trucks (not supported yet)');
  });

  testWidgets('Protocol menu offers Detect and all twelve protocols', (tester) async {
    SharedPreferences.setMockInitialValues({'lastTab': 'demo'});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: SettingsRepository(prefs)),
        ChangeNotifierProvider.value(value: VehicleRepository()),
      ],
      child: MaterialApp(
          theme: Presets.byId('garage').toTheme(),
          home: const Scaffold(body: SingleChildScrollView(child: ConnectSheet()))),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.text('Setup & adapter options'));
    await tester.tap(find.text('Setup & adapter options'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Detect finds the nine OBD-II car protocols'), findsOneWidget);

    await tester.ensureVisible(find.text('Detect').first);
    await tester.tap(find.text('Detect').first);
    await tester.pumpAndSettle();
    for (final p in ObdProtocol.values.where((p) => p != ObdProtocol.auto)) {
      expect(find.text(protocolMenuLabel(p)), findsWidgets, reason: p.name);
    }

    await tester.tap(find.text(protocolMenuLabel(ObdProtocol.user1)).last);
    await tester.pumpAndSettle();
    expect(find.text(protocolMenuLabel(ObdProtocol.user1)), findsOneWidget, reason: 'USER1 can be chosen');
  });
}
