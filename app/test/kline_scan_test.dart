import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/codes/module_scan_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The K-line (KKL cable) module scan through the repository, on the
/// simulated K-line bus with a virtual clock.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('scanModulesKLine finds a KW1281 cluster and a KWP2000 engine, reports progress, closes the cable', () async {
    final clock = VirtualKLineClock();
    final link = KLineSimLink(clock, [
      Kw1281SimModule(0x17, identText: '1J0920905N  KOMBI+WEGFAHRSP VDO V01 ', faults: const [(1314, 0x23)]),
      KwpKLineSimModule(0x01, handler: (r) {
        if (r.length == 2 && r[0] == 0x1A) {
          return [0x5A, 0x9B, ...'06A906032HN '.codeUnits, ...'3940'.codeUnits, ...List.filled(10, 0), ...'ME7.5'.padRight(20).codeUnits];
        }
        if (r.isNotEmpty && r[0] == 0x18) return const [0x58, 0x00];
        if (r.length == 1 && r[0] == 0x82) return const [0xC2];
        return null;
      }),
    ]);
    final v = VehicleRepository();
    final statuses = <String>[];
    v.addListener(() => statuses.add(v.scanStatus));
    await v.scanModulesKLine(link, clock: clock);
    expect(v.scanError, isNull);
    final found = {for (final r in v.moduleScan!.where((r) => r.present)) r.module.address: r};
    expect(found.keys, ['01', '17']);
    expect(found['17']!.transport, 'K-line KW1281');
    expect(found['17']!.dtcs.single.code, '01314');
    expect(found['01']!.transport, 'K-line KWP2000');
    expect(found['01']!.partNumber, '06A906032HN');
    expect(v.scanDone, klineScanAddresses().length);
    expect(statuses, contains('17 Instrument cluster: found (K-line KW1281)'));
    expect(link.isOpen, isFalse);
    expect(v.scanningModules, isFalse);
  });

  test('live measurements reopen the scanned ECU and release the port', () async {
    final clock = VirtualKLineClock();
    KLineSimLink cable(String part) => KLineSimLink(clock, [
      Kw1281SimModule(1, identText: '$part  Engine', groups: const {
        2: [1, 200, 0, 33, 133, 133, 15, 41, 0, 18, 250, 90],
      }),
    ]);
    final scan = cable('030906032E');
    var live = cable('030906032E');
    final v = VehicleRepository();
    await v.scanModulesKLine(scan, clock: clock, reopen: () => live);
    final module = v.moduleScan!.firstWhere((module) => module.present);
    expect(v.canReadKLineMeasurements(module), isTrue);
    final fields = await v.readKLineMeasurements(module, clock: clock).first;
    expect(fields.map((field) => field.value), [0, 100, 0, 900]);
    expect(live.isOpen, isFalse);

    live = cable('030906032E');
    expect(await v.readKLineMeasurements(module, clock: clock).first, hasLength(4));
    expect(live.isOpen, isFalse);

    live = cable('030906033E');
    await expectLater(v.readKLineMeasurements(module, clock: clock).first,
        throwsA(isA<KLineException>()));
    expect(live.isOpen, isFalse);
  });

  test('pilot decoder preserves unknown formats and rejects an incomplete group', () {
    final fields = decodeKw1281PilotGroup([(99, 1, 2), (33, 133, 133), (15, 41, 0), (18, 250, 90)]);
    expect(fields.first.value, isNull);
    expect(fields.first.raw, (99, 1, 2));
    expect(() => decodeKw1281PilotGroup([(1, 200, 0)]), throwsA(isA<KLineException>()));
  });

  testWidgets('the module card shows the K-line address and speed, not CAN ids', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final v = VehicleRepository()
      ..moduleScan = [
        ModuleResult(UdsModule('17', 'Instrument cluster', 0, 0))
          ..present = true
          ..transport = 'K-line KW1281'
          ..channel = '0x17 at 10400 baud'
          ..partNumber = '1J0920905N',
      ];
    tester.view.physicalSize = const Size(700, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: v),
        ChangeNotifierProvider.value(value: PackRepository(prefs)),
      ],
      child: MaterialApp(
          theme: Presets.byId('garage').toTheme(),
          home: const Scaffold(body: SingleChildScrollView(child: ModuleScanCard()))),
    ));
    expect(find.text('1J0920905N · K-line KW1281'), findsOneWidget);
    await tester.tap(find.text('Instrument cluster'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('K-line'), findsOneWidget);
    expect(find.text('0x17 at 10400 baud'), findsOneWidget);
    expect(find.text('CAN ids'), findsNothing);
  });

  test('a port that cannot send a break says so', () async {
    final v = VehicleRepository();
    await v.scanModulesKLine(_NoBreakLink(), clock: VirtualKLineClock());
    expect(v.scanError, contains('can\'t hold the line low'));
  });
}

class _NoBreakLink extends DemoSerialLink {
  _NoBreakLink() : super(elm: DemoElm327());
  @override
  Future<void> setBreak(bool on) async => throw UnsupportedError('no break on this chip');
}
