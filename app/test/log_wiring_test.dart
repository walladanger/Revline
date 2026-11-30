import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/settings_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/platform/io_bits.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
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
  Future<void> connect() async => throw StateError('No adapter answered at 192.168.0.10:35000');
  @override
  Future<void> write(Uint8List data) async {}
  @override
  Future<void> disconnect() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DebugLog log;
  List<String> texts() => [for (final l in log.recent) l.text];
  bool has(Pattern p) => texts().any((t) => t.contains(p));

  setUp(() {
    log = DebugLog()..start();
  });
  tearDown(() {
    log.dispose();
    Logger.root.level = Level.INFO;
  });

  TransportSpec demo([void Function(DemoTransport)? made]) => TransportSpec('Demo car', () {
    final t = DemoTransport(latency: const Duration(milliseconds: 1));
    made?.call(t);
    return t;
  });

  test('demo connect at Detailed logs each step with ms and the result', () async {
    log.setLevel(DebugLevel.detailed);
    final v = VehicleRepository();
    addTearDown(v.disconnect);
    await v.connect(demo());
    expect(v.state, ConnState.connected);
    await waitFor(() => has('polling'));
    expect(has('connect: Demo car'), isTrue);
    expect(has(RegExp(r'Initialising adapter… \(\+\d+ ms\)')), isTrue);
    expect(has(RegExp(r'Finding supported sensors… \(\+\d+ ms\)')), isTrue);
    expect(has(RegExp(r'connected to .* \(demo\) in \d+\.\d\d s, ')), isTrue);
    await v.disconnect();
    await waitFor(() => has('stopped polling after'));
    expect(has('disconnect (was connected)'), isTrue);
  });

  test('Basic has no FINE lines from connect', () async {
    final v = VehicleRepository();
    addTearDown(v.disconnect);
    await v.connect(demo());
    await waitFor(() => has('polling'));
    final connect = [for (final l in log.recent) if (l.area == 'connect') l];
    expect(connect, isNotEmpty);
    expect(connect.where((l) => l.level < Level.INFO), isEmpty);
    expect(has('Initialising adapter…'), isFalse);
  });

  test('a failed connect logs the friendly reason and the exception', () async {
    final v = VehicleRepository();
    await v.connect(TransportSpec('Dead adapter', _DeadTransport.new));
    expect(v.state, ConnState.failed);
    final line = texts().firstWhere((t) => t.contains('failed after'));
    expect(line, contains('  W  connect'));
    expect(line, contains('No adapter answered at 192.168.0.10:35000'));
  });

  test('a dropped link logs lost, the attempt and reconnected', () async {
    final v = VehicleRepository();
    addTearDown(v.disconnect);
    DemoTransport? current;
    await v.connect(demo((t) => current = t));
    await waitFor(() => v.isConnected);
    await current!.disconnect();
    await waitFor(() => has('reconnected after'));
    expect(has('link lost'), isTrue);
    expect(has('reconnect attempt 1 in 1 s'), isTrue);
  });

  test('the VIN read is noted for redaction', () async {
    final v = VehicleRepository();
    addTearDown(v.disconnect);
    await v.connect(demo());
    await waitFor(() => v.identityRead);
    final vin = v.vin!;
    expect(vin, hasLength(17));
    expect(has('identity: VIN $vin'), isTrue);
    final pass = DebugLog.instance.redactor.pass({RedactKind.vin});
    final out = pass.line('2026-11-30 10:15:00.000  I  codes    identity: VIN $vin');
    expect(out, isNot(contains(vin)));
    expect(out, contains('<VIN-1>'));
  });

  test('the Link pairing code never reaches the log, and is always scrubbed', () async {
    log.setLevel(DebugLevel.verbose);
    final host = createLinkHost();
    await host.start();
    addTearDown(host.stop);
    await waitFor(() => has('host started on port'));
    expect(texts().any((t) => t.contains(host.code)), isFalse);
    // Even with nothing ticked, the code is removed on export.
    final out = DebugLog.instance.redactor.pass({}).line('pairing code ${host.code}');
    expect(out, isNot(contains(host.code)));
    expect(out, contains('<SECRET>'));
  });

  test('recording start and stop are logged with the row count', () async {
    final tmp = Directory.systemTemp.createTempSync('revline_rec');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final v = VehicleRepository()
      ..csvDir = (() async => tmp.path)
      ..drivesDir = (() async => tmp.path);
    addTearDown(v.disconnect);
    await v.connect(demo());
    await waitFor(() => v.isConnected);
    await v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric));
    await waitFor(() => v.logRows > 3);
    await v.stopLog();
    expect(has(RegExp(r'start: 1 channels → .*\.csv \+ .*\.revline')), isTrue);
    expect(has(RegExp(r'stop: \d+ rows in \d+\.\d s')), isTrue);
  });

  test('a settings change is logged at Detailed', () async {
    log.setLevel(DebugLevel.detailed);
    SharedPreferences.setMockInitialValues({'units': 'imperial'});
    final s = SettingsRepository(await SharedPreferences.getInstance());
    s.setUnits(UnitSystem.metric);
    await waitFor(() => has('units: imperial → metric'));
  });
}
