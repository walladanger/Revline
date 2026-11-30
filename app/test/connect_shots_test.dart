// Screenshots of the connect sheet per platform, for visual review.
// Run: flutter test --update-goldens --tags shots test/connect_shots_test.dart
@Tags(['shots'])
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/platform/io_api.dart';
import 'package:revline/data/services/platform/serial_api.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/connect/connect_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shot_fonts.dart';

Future<void> _loadFonts() async {
  final dir = materialFontsDir();
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.view(File('$dir/$f').readAsBytesSync().buffer)));
    }
    await l.load();
  }

  const roboto = ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf'];
  await load('Roboto', roboto);
  await load('FlutterTest', roboto);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  final dm = FontLoader('DMSans')..addFont(Future.value(ByteData.view(File('assets/fonts/DMSans.ttf').readAsBytesSync().buffer)));
  await dm.load();
  RevTokens.debugFontFamily = 'Roboto';
}

Future<void> _pump(WidgetTester tester, Size size, {String preset = 'garage', String tab = 'demo'}) async {
  SharedPreferences.setMockInitialValues({'lastTab': tab});
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsRepository(prefs);
  final p = Presets.byId(preset);
  settings.setPreset(p);
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: VehicleRepository()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      // The chip theme names no font; on devices the system font applies, in
      // tests the block font would, so point it at the loaded one.
      theme: () {
        final th = p.toTheme();
        return th.copyWith(
            chipTheme: th.chipTheme.copyWith(
                labelStyle: th.chipTheme.labelStyle?.copyWith(fontFamily: p.fontFamily ?? 'Roboto')));
      }(),
      home: Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.only(top: 16), child: const ConnectSheet()))),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  const usb = MethodChannel('revline/usb');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockStreamHandler(
      const EventChannel('revline/usb/events'), MockStreamHandler.inline(onListen: (_, _) {})));

  testWidgets('phone: USB over OTG', (tester) async {
    messenger.setMockMethodCallHandler(usb, (call) async {
      if (call.method == 'list') {
        return [
          {'id': '/dev/bus/usb/001/004', 'vid': 0x0403, 'pid': 0x6015, 'product': 'OBDLink SX', 'serial': 'DN05XK2Q', 'chip': 'FTDI', 'supported': true, 'permitted': true},
          {'id': '/dev/bus/usb/001/005', 'vid': 0x1A86, 'pid': 0x7523, 'product': 'USB Serial', 'chip': 'WCH CH340', 'supported': true, 'permitted': false},
          {'id': '/dev/bus/usb/001/006', 'vid': 0x0403, 'pid': 0x6001, 'product': 'KKL 409.1', 'chip': 'FTDI', 'supported': true, 'permitted': true},
          {'id': '/dev/bus/usb/001/003', 'vid': 0x046D, 'pid': 0xC52B, 'product': 'USB Receiver', 'chip': '', 'supported': false, 'permitted': false},
        ];
      }
      return null;
    });
    await _pump(tester, const Size(412, 900), tab: 'usb');
    await _settle(tester);
    expect(find.text('OBDLink SX'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_phone_usb.png'));
    messenger.setMockMethodCallHandler(usb, null);
  });

  testWidgets('phone: Wi-Fi Find', (tester) async {
    debugFindWifi = () async => [FoundWifiAdapter('192.168.0.10', 35000, 'ELM327 v1.5')];
    await _pump(tester, const Size(412, 900), tab: 'wifi');
    await tester.tap(find.text('Find'));
    await _settle(tester);
    expect(find.text('ELM327 v1.5'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_phone_wifi.png'));
  });

  testWidgets('Windows: USB and Bluetooth COM ports', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    debugDesktopSerial = true;
    debugListDesktopPorts = () async => [
          DesktopPort(path: 'COM5', label: 'OBDLink SX (COM5)', detail: 'FTDI · 0403:6015 · S/N DN05XK2Q', kind: DesktopPortKind.usb, rememberKey: 'a', likelyObd: true),
          DesktopPort(path: 'COM4', label: 'USB-SERIAL CH340 (COM4)', detail: 'WCH CH340 · 1A86:7523', kind: DesktopPortKind.usb, rememberKey: 'b', likelyObd: true),
          DesktopPort(path: 'COM1', label: 'Communications Port (COM1)', detail: 'COM1', kind: DesktopPortKind.other, rememberKey: 'c', likelyObd: false),
          DesktopPort(path: 'COM6', label: 'OBDII (COM6)', detail: 'Bluetooth 00:1D:A5:68:98:8B', kind: DesktopPortKind.bluetooth, rememberKey: 'd', likelyObd: true),
          DesktopPort(path: 'COM8', label: 'OBDLink MX+ (COM8)', detail: 'Bluetooth 00:04:3E:9A:21:7C', kind: DesktopPortKind.bluetooth, rememberKey: 'e', likelyObd: true),
        ];
    await _pump(tester, const Size(1000, 720), preset: 'studio', tab: 'usb');
    await _settle(tester);
    expect(find.text('OBDLink SX (COM5)'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_windows_usb.png'));
    await tester.tap(find.text('Bluetooth'));
    await _settle(tester);
    expect(find.text('OBDII (COM6)'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_windows_bluetooth.png'));
    await tester.tap(find.text('Setup & adapter options'));
    await _settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_windows_options.png'));
    debugDefaultTargetPlatformOverride = null;
    debugDesktopSerial = null;
  });

  testWidgets('phone: Protocol menu open', (tester) async {
    await _pump(tester, const Size(412, 900));
    await tester.ensureVisible(find.text('Setup & adapter options'));
    await tester.tap(find.text('Setup & adapter options'));
    await _settle(tester);
    await tester.ensureVisible(find.text('Detect').first);
    await tester.tap(find.text('Detect').first);
    await tester.pumpAndSettle();
    expect(find.text('B · USER1 CAN (11/125 by default)'), findsWidgets);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/connect_phone_protocols.png'));
  });
}
