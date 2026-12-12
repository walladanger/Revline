import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/models/terminal_traffic.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/units.dart';
import 'package:revline/ui/features/terminal/terminal_view.dart';
import 'package:revline/version.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fixes from the 2026-12-01 A5 session (debug log + diagnostics text):
/// the diagnostics events, disconnect reasons, terminal commands at Basic,
/// and the console's Show polling switch.

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

TrafficEntry _tx(String t, {bool manual = false}) => TrafficEntry(TrafficDir.tx, t, manual: manual);
TrafficEntry _rx(String t, {bool manual = false}) => TrafficEntry(TrafficDir.rx, t, manual: manual);

/// The demo car's VIN, and its bytes as hex (with and without spaces).
const _demoVin = 'WVWBN7AN7EE512345';
final _vinHex = _demoVin.codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0').toUpperCase()).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ElmSession.rejectedByAdapter.clear);

  group('console filter', () {
    test('poll commands: Mode 01 (single or batched) and ATRV only', () {
      for (final c in ['010C', '010c', '010C0D', '010C0D11050B0F', '01 0C', 'ATRV', 'atrv']) {
        expect(isPollCommand(c), isTrue, reason: c);
      }
      for (final c in ['0902', '03', '07', '0A', '04', 'ATI', 'ATZ', 'ATSP6', '010', '0100X', '220F187']) {
        expect(isPollCommand(c), isFalse, reason: c);
      }
    });

    final traffic = [
      TrafficEntry(TrafficDir.info, 'Initialising adapter…'),
      _tx('010C0D'),
      _rx('7E8 06 41 0C 1A F8 0D 32'),
      _tx('ATRV'),
      _rx('12.4V'),
      _tx('03'),
      _rx('7E8 02 43 00'),
      _tx('010C', manual: true),
      _rx('7E8 04 41 0C 1A F8', manual: true),
      _tx('010D'),
      TrafficEntry(TrafficDir.error, 'timeout: 010D'),
      _tx('0105'),
      TrafficEntry(TrafficDir.error, 'write failed: link closed'),
    ];

    test('off hides poll requests with their replies and time-outs, nothing else', () {
      final shown = visibleTraffic(traffic, showPolling: false).map((e) => e.text).toList();
      expect(shown, [
        'Initialising adapter…',
        '03',
        '7E8 02 43 00',
        '010C', // typed, even though it looks like a poll
        '7E8 04 41 0C 1A F8',
        'write failed: link closed', // a dead link is never chatter
      ]);
    });

    test('before the fix: off hid only the requests, so every poll reply still showed', () {
      // The 0.1.16 filter, kept here to show what changed.
      final old = RegExp(r'^01[0-9A-F]{2,12}$|^ATRV$');
      final before = traffic.where((e) => !(e.dir == TrafficDir.tx && old.hasMatch(e.text))).map((e) => e.text);
      expect(before, contains('7E8 06 41 0C 1A F8 0D 32'));
      expect(before, contains('12.4V'));
      expect(before, isNot(contains('010C')), reason: 'and a typed 010C vanished');
      final now = visibleTraffic(traffic, showPolling: false).map((e) => e.text);
      expect(now, isNot(contains('7E8 06 41 0C 1A F8 0D 32')));
      expect(now, isNot(contains('12.4V')));
    });

    test('a reply whose request was trimmed off the front counts as polling', () {
      final cut = [
        _rx('7E8 10 0F 41 04 98 0B 53 0C'), // its 010C… request is gone
        _tx('ATI', manual: true),
        _rx('ELM327 v2.3', manual: true),
        _rx('7E8 06 41 0C 1A F8 0D 32'), // still the trimmed exchange's tail
        _tx('03'),
        _rx('7E8 02 43 00'),
      ];
      expect(visibleTraffic(cut, showPolling: false).map((e) => e.text), ['ATI', 'ELM327 v2.3', '03', '7E8 02 43 00']);
    });

    test('on shows everything', () {
      expect(visibleTraffic(traffic, showPolling: true), traffic);
    });

    test('trimming the buffer drops Revline\'s own entries first, typed ones survive', () {
      final list = <TrafficEntry>[
        _tx('ATI', manual: true),
        _rx('ELM327 v2.3', manual: true),
        for (var i = 0; i < 700; i++) i.isEven ? _tx('010C') : _rx('41 0C 1A F8'),
      ];
      trimTraffic(list);
      expect(list.length, 500);
      expect(list.first.text, 'ATI');
      expect(list[1].text, 'ELM327 v2.3');
      // The newest polling is what's kept.
      expect(list.last.text, '41 0C 1A F8');
    });

    test('typed entries are capped too, oldest first', () {
      final list = <TrafficEntry>[for (var i = 0; i < 650; i++) _tx('ATRV$i', manual: true)];
      trimTraffic(list);
      expect(list.length, 500);
      expect(list.first.text, 'ATRV150');
    });

    test('a short buffer is left alone', () {
      final list = [for (var i = 0; i < 600; i++) _tx('010C')];
      trimTraffic(list);
      expect(list.length, 600);
    });
  });

  group('terminal reply summary (Basic log)', () {
    test('OBD replies give a line count or the error word, never bytes', () {
      expect(terminalReplySummary('010C', '7E8 04 41 0C 1A F8'), '1 line');
      expect(terminalReplySummary('0902', '7E8 10 14 49 02 01 57 56 57\n7E8 21 42 4E 37 41 4E 37 45\n7E8 22 45 35 31 32 33 34 35'),
          '3 lines');
      expect(terminalReplySummary('22F187', 'NO DATA'), 'NO DATA');
      expect(terminalReplySummary('0100', 'SEARCHING...\nUNABLE TO CONNECT'), 'UNABLE TO CONNECT');
      expect(terminalReplySummary('010C', '(timeout)'), 'timeout');
      expect(terminalReplySummary('010C', ''), 'no reply');
      expect(terminalReplySummary('XYZ', '?'), '? (not understood)');
    });

    test('adapter replies are shown (cut to 40), except the device strings', () {
      expect(terminalReplySummary('ATI', 'ELM327 v2.3'), 'ELM327 v2.3');
      expect(terminalReplySummary('ATRV', '12.4V'), '12.4V');
      expect(terminalReplySummary('ATSP6', 'OK'), 'OK');
      expect(terminalReplySummary('AT@2', 'VL-2208-0042317'), '1 line');
      expect(terminalReplySummary('ATDP', 'A' * 50), '${'A' * 40}…');
    });
  });

  group('repository', () {
    late DebugLog log;
    List<String> texts() => [for (final l in log.recent) l.text];
    bool has(Pattern p) => texts().any((t) => t.contains(p));
    Iterable<String> area(String a) => [for (final l in log.recent) if (l.area == a) l.text];

    setUp(() {
      log = DebugLog()..start();
      log.setLevel(DebugLevel.basic);
    });
    tearDown(() {
      log.dispose();
      Logger.root.level = Level.INFO;
    });

    TransportSpec demo({void Function(DemoTransport)? made, DemoElm327? elm}) => TransportSpec('Demo car', () {
          final t = DemoTransport(elm: elm, latency: const Duration(milliseconds: 1));
          made?.call(t);
          return t;
        });

    test('typed commands are logged at Basic, the VIN never', () async {
      final v = VehicleRepository();
      addTearDown(v.disconnect);
      await v.connect(demo());
      expect(v.state, ConnState.connected);
      await v.sendRaw('ati');
      await v.sendRaw('0902');
      final term = area('terminal').toList();
      expect(term.any((t) => t.contains(' I  terminal ATI → ELM327') && t.contains('(live data running)')), isTrue,
          reason: term.join('\n'));
      expect(term.any((t) => t.contains('0902 → ') && t.contains('line')), isTrue, reason: term.join('\n'));
      for (final t in term) {
        expect(t, isNot(contains(_demoVin)));
        expect(t, isNot(contains(_vinHex.join(' '))));
        expect(t, isNot(contains(_vinHex.join())));
      }
      // Both are in the diagnostics events too.
      expect(v.diagnosticsReport(), contains('terminal: ATI → ELM327'));
      // And the console's traffic is tagged as typed.
      expect(v.traffic.where((e) => e.manual && e.dir == TrafficDir.tx).map((e) => e.text), ['ATI', '0902']);
    });

    test('a disconnect says who asked, in the log and the events', () async {
      final v = VehicleRepository();
      await v.connect(demo());
      await v.disconnect(reason: DisconnectBy.topBar);
      expect(has('disconnect (was connected): Disconnect tapped (top bar)'), isTrue, reason: texts().join('\n'));
      expect(v.diagnosticsReport(), contains('disconnect: Disconnect tapped (top bar)'));

      await v.connect(demo());
      await v.connect(demo());
      expect(has('disconnect (was connected): new connection to Demo car'), isTrue);
      await v.disconnect(reason: DisconnectBy.waitingScreen);
      expect(v.diagnosticsReport(), contains('disconnect: Disconnect tapped (waiting for the car)'));
      // Disconnecting while idle logs nothing.
      final before = texts().length;
      await v.disconnect(reason: DisconnectBy.topBar);
      expect(texts().where((t) => t.contains('disconnect (')).length,
          texts().take(before).where((t) => t.contains('disconnect (')).length);
    });

    test('a link closed by the adapter side says so', () async {
      DemoTransport? t;
      final v = VehicleRepository();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(demo(made: (x) => t = x));
      await t!.disconnect();
      await waitFor(() => v.state == ConnState.reconnecting);
      expect(has('link lost: the adapter connection closed'), isTrue, reason: texts().join('\n'));
      expect(v.diagnosticsReport(), contains('link lost: the adapter connection closed'));
    });

    test('a link Revline closes after the adapter loses its prompt says why', () async {
      final elm = DemoElm327();
      final v = VehicleRepository();
      addTearDown(() => v.disconnect(reason: DisconnectBy.topBar));
      await v.connect(demo(elm: elm));
      await waitFor(() => v.values[0x0C] != null);
      elm.muteReplies = 1 << 20;
      await waitFor(() => v.state == ConnState.reconnecting, timeout: const Duration(seconds: 40));
      expect(has('link lost: the adapter prompt did not return after a timeout'), isTrue,
          reason: texts().join('\n'));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('diagnostics: everything while connected, last session once disconnected', () async {
      final tmp = Directory.systemTemp.createTempSync('revline_diag');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final v = VehicleRepository()
        ..csvDir = (() async => '${tmp.path}/csv')
        ..drivesDir = (() async => '${tmp.path}/drives');
      await v.connect(demo());
      await waitFor(() => v.vin != null);

      final live = v.diagnosticsReport();
      expect(live, contains('app: Revline $appVersion'));
      expect(live, contains('\ntransport: demo\n'));
      expect(live, contains('\nadapter: Demo car\n'));
      expect(live, contains('\nvin: $_demoVin\n'));
      expect(live, isNot(contains('last session')));
      expect(RegExp(r'captured: \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\n').hasMatch(live), isTrue, reason: live);

      await v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric));
      await waitFor(() => v.logRows > 2);
      await v.disconnect(reason: DisconnectBy.topBar);

      final after = v.diagnosticsReport();
      expect(after, contains('state: idle'));
      expect(after, contains('\ntransport: none\nlast session (not connected now):\n  link: demo\n  dongle: no\n'));
      expect(after, contains('\n  adapter: Demo car\n'));
      expect(after, contains('\n  firmware: '));
      expect(after, contains('\n  vin: $_demoVin\n'));
      expect(after, contains('\n  module scan: not run\n'));
      // The whole story is in the events, in order.
      final events = after.substring(after.indexOf('events:'));
      final order = [
        'connect Demo car',
        'connected: ',
        'recording started: 1 channels',
        'disconnect: Disconnect tapped (top bar)',
        'recording stopped: ',
      ];
      var at = 0;
      for (final o in order) {
        final i = events.indexOf(o, at);
        expect(i, greaterThanOrEqualTo(0), reason: 'missing or out of order: $o\n$events');
        at = i;
      }
    });

    test('a fresh app with no connection has no last-session block', () {
      final r = VehicleRepository().diagnosticsReport();
      expect(r, contains('\ntransport: none\ndongle: no\nadapter: -\nvin: -\nmodule scan: not run\n'));
      expect(r, isNot(contains('last session')));
    });

    test('a new connection forgets the old adapter\'s protocol and firmware', () async {
      final v = VehicleRepository();
      await v.connect(demo());
      expect(v.info, isNotNull);
      await v.connect(TransportSpec('Dead adapter', _DeadTransport.new));
      expect(v.state, ConnState.failed);
      final r = v.diagnosticsReport();
      expect(r, contains('  adapter: Dead adapter'));
      expect(r, isNot(contains('firmware:')));
      expect(r, contains('  link: -'));
    });
  });

  group('console screen', () {
    testWidgets('Show polling off hides replies too, and sending leaves it off', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final v = _ConsoleVehicle()
        ..traffic.addAll([
          _tx('010C0D'),
          _rx('7E8 06 41 0C 1A F8 0D 32'),
          _tx('ATRV'),
          _rx('12.4V'),
          _tx('03'),
          _rx('7E8 02 43 00'),
        ]);
      await tester.binding.setSurfaceSize(const Size(500, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ChangeNotifierProvider<VehicleRepository>.value(
        value: v,
        child: MaterialApp(theme: Presets.byId('garage').toTheme(), home: const Scaffold(body: TerminalView())),
      ));
      await tester.pumpAndSettle();

      Switch sw() => tester.widget<Switch>(find.byType(Switch));
      expect(sw().value, isFalse);
      expect(find.text('> 03'), findsOneWidget);
      expect(find.text('< 7E8 02 43 00'), findsOneWidget);
      expect(find.text('> 010C0D'), findsNothing);
      expect(find.text('< 7E8 06 41 0C 1A F8 0D 32'), findsNothing);
      expect(find.text('< 12.4V'), findsNothing);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('> 010C0D'), findsOneWidget);
      expect(find.text('< 12.4V'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(sw().value, isFalse);

      await tester.enterText(find.byType(TextField), '010C');
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(v.sent, ['010C']);
      expect(sw().value, isFalse, reason: 'sending no longer turns Show polling on');
      expect(find.text('> 010C'), findsOneWidget, reason: 'a typed 010C always shows');
      expect(find.text('< 7E8 04 41 0C 1A F8'), findsOneWidget);
      expect(find.text('> 010C0D'), findsNothing);
    });
  });
}

/// An adapter that never answers the connect.
class _DeadTransport implements ObdTransport {
  @override
  TransportKind get kind => TransportKind.wifi;
  @override
  String get name => 'Dead adapter';
  @override
  Stream<Uint8List> get incoming => const Stream.empty();
  @override
  bool get isConnected => false;
  @override
  Future<void> get done => Completer<void>().future;
  @override
  Future<void> connect() async => throw StateError('No adapter answered');
  @override
  Future<void> write(Uint8List data) async {}
  @override
  Future<void> disconnect() async {}
}

/// A connected-looking repository whose terminal answers locally.
class _ConsoleVehicle extends VehicleRepository {
  final sent = <String>[];

  @override
  bool get adapterReady => true;

  @override
  Future<String> sendRaw(String cmd) async {
    final up = cmd.trim().toUpperCase();
    sent.add(up);
    traffic
      ..add(TrafficEntry(TrafficDir.tx, up, manual: true))
      ..add(TrafficEntry(TrafficDir.rx, '7E8 04 41 0C 1A F8', manual: true));
    notifyListeners();
    return '7E8 04 41 0C 1A F8';
  }
}
