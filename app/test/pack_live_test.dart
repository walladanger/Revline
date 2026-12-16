import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/live/pack_live_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

BrandLivePid _row(Map<String, Object?> j) => BrandLivePid.parse(j)!;

final _oil = _row({
  'id': 'OIL_T',
  'did': '11BE',
  'name': 'Engine oil temperature',
  'unit': '°C',
  'tx': '7E0',
  'session': '03',
  'group': 'Engine',
  'len': 16,
  'div': 10,
  'add': -273.1,
});
final _service = _row({'id': 'SERVICE', 'did': '2203', 'name': 'Oil service in', 'unit': 'km', 'tx': '714', 'rx': '77E', 'bytes': 2, 'group': 'Instruments'});
final _gear = _row({
  'id': 'GEAR',
  'did': '1003',
  'name': 'Gear',
  'tx': '7E1',
  'group': 'Drivetrain',
  'len': 8,
  'map': {'1': 'Reverse', '3': 'First gear'},
});
final _odd = _row({'id': 'ODD', 'did': '2204', 'name': 'Unread value', 'tx': '714', 'bytes': 2});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VehicleRepository.readPackLive', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('revline_pack_live');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('reads one group with the adapter to itself and keeps the readings', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      expect(v.state, ConnState.connected);

      final read = v.readPackLive('Engine', [_oil, _service]);
      expect(v.packLiveGroup, 'Engine', reason: 'the group shows as being read');
      await read;

      expect(v.packLiveGroup, isNull);
      expect(v.packLiveError, isNull);
      expect(v.packLive[packLiveKey(_oil)]!.value, closeTo(90.0, 1e-9));
      expect(v.packLive[packLiveKey(_service)]!.ok, isTrue);
      expect(v.packLiveAt['Engine'], isNotNull);
      expect(v.isConnected, isTrue, reason: 'live polling carries on afterwards');
      await v.disconnect();
    });

    test('does nothing when not connected', () async {
      final v = VehicleRepository();
      await v.readPackLive('Engine', [_oil]);
      expect(v.packLive, isEmpty);
      expect(v.packLiveGroup, isNull);
    });
  });

  test('a pack in the converter\'s shape installs and its live rows are the active pack\'s', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final tmp = Directory.systemTemp.createTempSync('revline_pack_live_install');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final repo = PackRepository(prefs, dir: () async => tmp.path);
    // What tools/obdb_to_pack.py writes to a .pack file: gzipped JSON.
    final bytes = gzip.encode(utf8.encode(jsonEncode({
      'meta': {
        'format': 'revline-pack',
        'schema': 1,
        'id': 'vag-audi-a5-2014',
        'make': 'Volkswagen Group',
        'title': 'Audi A5 2014 live values (OBDb)',
        'wmi': ['WAU'],
        'version': '2026.12.15',
        'counts': {'live': 1},
        'notice': 'Live-value definitions from OBDb, CC BY-SA 4.0.',
      },
      'uds': {
        'live': [
          {'id': 'A5_OIL_T', 'did': '11BE', 'name': 'Engine oil temperature', 'unit': '°C', 'tx': '7E0', 'rx': '7E8', 'group': 'Engine', 'len': 16, 'div': 10, 'add': -273.1, 'min': -273.1, 'max': 6280.4},
        ],
      },
    })));
    await repo.installBytes(bytes);
    repo.setVin('WAUZZZ8T0EA000000');
    final live = repo.active!.data.uds!.livePids;
    expect(repo.activeMatchesVin, isTrue);
    expect(live.single.group, 'Engine');
    expect(live.single.decode([0x0E, 0x2F]), closeTo(90.0, 1e-9));
  });

  group('PackLiveView', () {
    Widget wrap(Widget child) => MaterialApp(
          theme: Presets.garage.toTheme(),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        );

    testWidgets('groups rows, shows values, states and refusals, and reads a group on tap', (tester) async {
      String? asked;
      await tester.pumpWidget(wrap(PackLiveView(
        title: 'Audi A5 2014 live values (OBDb)',
        notice: 'Live-value definitions from OBDb, CC BY-SA 4.0.',
        rows: [_oil, _service, _gear, _odd],
        readings: {
          packLiveKey(_oil): BrandLiveReading(_oil, value: 90.0),
          packLiveKey(_gear): BrandLiveReading(_gear, value: 3, text: 'First gear'),
          packLiveKey(_service): BrandLiveReading(_service, nrc: 0x31, error: 'Request out of range'),
        },
        readingGroup: null,
        onRead: (g) => asked = g,
      )));

      expect(find.text('Engine'), findsOneWidget);
      expect(find.text('Instruments'), findsOneWidget);
      expect(find.text('Drivetrain'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget, reason: 'rows without a group');
      expect(find.text('90.0'), findsOneWidget);
      expect(find.text('First gear'), findsOneWidget);
      expect(find.textContaining('Not supported'), findsOneWidget, reason: 'NRC 31 reads as not supported');
      expect(find.textContaining('CC BY-SA'), findsOneWidget, reason: 'the pack licence is shown');

      await tester.tap(find.byKey(const ValueKey('pack-live-read-Engine')));
      expect(asked, 'Engine');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a group being read shows progress and blocks other reads', (tester) async {
      String? asked;
      await tester.pumpWidget(wrap(PackLiveView(
        title: 'Pack',
        notice: '',
        rows: [_oil, _service],
        readings: const {},
        readingGroup: 'Engine',
        onRead: (g) => asked = g,
      )));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pack-live-read-Instruments')));
      expect(asked, isNull);
    });
  });
}
