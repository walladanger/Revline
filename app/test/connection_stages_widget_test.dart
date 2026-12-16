import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/connect/connect_sheet.dart';
import 'package:revline/ui/features/connect/connection_stages_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HangingTransport extends DemoTransport {
  _HangingTransport() : super(latency: const Duration(milliseconds: 1));
  final started = Completer<void>();
  final release = Completer<void>();
  int disconnects = 0;

  @override
  Future<void> connect() async {
    if (!started.isCompleted) started.complete();
    await release.future;
    await super.connect();
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    await super.disconnect();
  }
}

Future<void> _pumpSheet(
  WidgetTester tester,
  VehicleRepository repo, {
  bool showConnectionOnOpen = false,
}) async {
  tester.view.physicalSize = const Size(412, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [ChangeNotifierProvider<VehicleRepository>.value(value: repo)],
    child: MaterialApp(
      theme: Presets.byId('garage').toTheme(),
      home: Scaffold(body: ConnectSheet(showConnectionOnOpen: showConnectionOnOpen)),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ok, {int steps = 40}) async {
  for (var i = 0; i < steps && !ok(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ok(), isTrue, reason: 'condition was not reached');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({'lastTab': 'demo'});
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        ClipboardCapture.last = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    ClipboardCapture.last = null;
  });

  testWidgets('idle sheet stays clean, Connect keeps sheet open and renders 8 stages, expand, semantics, copy', (tester) async {
    final repo = VehicleRepository();
    final semantics = tester.ensureSemantics();
    await _pumpSheet(tester, repo);
    expect(find.byType(ConnectionStagesChecklist), findsNothing);
    expect(find.text('Demo'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pump();
    expect(find.byType(ConnectSheet), findsOneWidget);
    expect(find.byType(ConnectionStagesChecklist), findsOneWidget);
    expect(find.byKey(const ValueKey('simulated-banner')), findsOneWidget);
    expect(find.text('SIMULATED / DEMO — NOT REAL VEHICLE HARDWARE'), findsOneWidget);
    for (final id in HandshakeStageId.values) {
      expect(find.text('${id.order}. ${id.title}'), findsOneWidget, reason: id.name);
    }
    expect(find.bySemanticsLabel(RegExp(r'1 of 8, Discover diagnostic adapter')), findsWidgets);

    await _pumpUntil(tester, () => repo.state == ConnState.connected);
    await _pumpUntil(tester, () => repo.identityRead);
    await tester.pump();
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const ValueKey('connect-copy-diagnostics')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('stage-toggle-discoverAdapter')));
    await tester.tap(find.byKey(const ValueKey('stage-toggle-discoverAdapter')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stage-details-discoverAdapter')), findsOneWidget);
    expect(find.textContaining('[INFO] Selected Demo car'), findsOneWidget);
    expect(find.textContaining('Passed'), findsWidgets);

    await tester.ensureVisible(find.byKey(const ValueKey('connect-copy-diagnostics')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('connect-copy-diagnostics')));
    await tester.pump();
    final copied = ClipboardCapture.last;
    expect(copied, isNotNull);
    expect(copied, contains('Revline connection diagnostics'));
    expect(copied, contains('8. Vehicle connected — diagnostics ready'));
    expect(copied, contains('SIMULATED: YES'));
    expect(copied, isNot(contains(DemoElm327.vin)));
    expect(copied, contains('0902 VIN <redacted>'));
    semantics.dispose();
    unawaited(repo.disconnect());
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  });

  testWidgets('failed connection expands error/recovery and Retry starts a fresh successful attempt', (tester) async {
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    var calls = 0;
    final spec = TransportSpec('Retry adapter', () {
      calls++;
      if (calls == 1) throw StateError('Adapter missing');
      return DemoTransport(latency: const Duration(milliseconds: 1));
    });
    await repo.connect(spec);
    expect(repo.state, ConnState.failed);
    final firstAttempt = repo.handshakeAttemptId;
    await _pumpSheet(tester, repo, showConnectionOnOpen: true);
    expect(find.byKey(const ValueKey('connect-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('connect-cancel')), findsNothing);
    expect(find.text('1. Discover diagnostic adapter'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('stage-toggle-discoverAdapter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stage-toggle-discoverAdapter')));
    await tester.pump();
    expect(find.textContaining('Error:'), findsOneWidget);
    expect(find.textContaining('Recovery:'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('connect-retry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('connect-retry')));
    await tester.pump();
    for (var i = 0; i < 40 && repo.state != ConnState.connected; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(repo.state, ConnState.connected, reason: 'calls=$calls error=${repo.error}');
    expect(calls, 2);
    await tester.pump();
    expect(repo.handshakeAttemptId, greaterThan(firstAttempt));
    expect(repo.handshake!.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.passed);
    expect(find.byKey(const ValueKey('connect-done')), findsOneWidget);
    expect(find.byKey(const ValueKey('connect-retry')), findsNothing);
    unawaited(repo.disconnect());
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  });

  testWidgets('Cancel is available during connecting and late completion cannot change diagnostics', (tester) async {
    final repo = VehicleRepository();
    final radio = _HangingTransport();
    var opened = false;
    repo.connect(TransportSpec('Hanging adapter', () => radio)).then((_) => opened = true);
    for (var i = 0; i < 10 && !radio.started.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(radio.started.isCompleted, isTrue);
    final before = repo.handshake!.formatDiagnosticsReport();
    final attempt = repo.handshakeAttemptId;
    await _pumpSheet(tester, repo, showConnectionOnOpen: true);
    expect(find.byKey(const ValueKey('connect-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('connect-retry')), findsNothing);
    expect(repo.handshake!.stage(HandshakeStageId.establishTransport).status, HandshakeStageStatus.running);

    await tester.ensureVisible(find.byKey(const ValueKey('connect-cancel')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('connect-cancel')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(radio.disconnects, greaterThan(0), reason: 'cancel must close the pending transport');
    expect(repo.state, ConnState.idle);
    expect(find.byType(ConnectionStagesChecklist), findsNothing);
    expect(find.text('Demo'), findsOneWidget);
    radio.release.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(opened, isTrue);
    unawaited(repo.disconnect());
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(repo.handshakeAttemptId, attempt);
    expect(repo.handshake!.formatDiagnosticsReport(), before);
    expect(repo.handshake!.stage(HandshakeStageId.vehicleReady).status, HandshakeStageStatus.pending);
  });
}

class ClipboardCapture {
  static String? last;
}
