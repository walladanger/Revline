import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/drive_library.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/units.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 8)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('revline_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('drop mid-log → auto-reconnect, one CSV with markers, computed values, alarms, self-test', () async {
    final v = VehicleRepository();
    DemoTransport? current;
    var alarmCalls = 0;
    v.onAlarm = (_) => alarmCalls++;
    v.setAlarmRules(const [AlarmRule(pid: 0x0C, above: 500)]); // demo idles ~780 rpm
    v.setWatched({0x0C, CPid.boost}); // watching a computed value must pull in MAP + baro

    await v.connect(TransportSpec('Demo car', () => current = DemoTransport(latency: const Duration(milliseconds: 1))));
    expect(v.state, ConnState.connected);

    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], const Units(UnitSystem.metric));
    await waitFor(() => v.logRows > 5);

    // Computed values and the trip computer run every cycle.
    await waitFor(() => v.values[CPid.tripDistance] != null && v.values[CPid.fuelRate] != null);
    expect(v.values[CPid.boost], isNotNull);

    // Alarm fires once and can be silenced.
    await waitFor(() => alarmCalls > 0);
    expect(alarmCalls, 1);
    expect(v.visibleAlarms, hasLength(1));
    v.silenceAlarm(v.visibleAlarms.first.rule.key);
    expect(v.visibleAlarms, isEmpty);

    // Simulate the adapter vanishing (BLE drop).
    final first = current!;
    await first.disconnect();
    await waitFor(() => v.state == ConnState.reconnecting);
    expect(v.stale, isTrue);
    expect(v.values[0x0C], isNotNull, reason: 'last-known values stay on screen while reconnecting');

    await waitFor(() => v.state == ConnState.connected);
    expect(v.reconnects, 1);
    expect(identical(current, first), isFalse, reason: 'a fresh transport was created');

    final rowsAfter = v.logRows;
    await waitFor(() => v.logRows > rowsAfter + 5);

    // Self-test pauses polling and gets the adapter to itself.
    final report = await v.exclusive((c) => runAdapterSelfTest(c.session, supported: c.supportedPids, samples: 3));
    expect(report.grade, 'A');

    // Codes read mid-drive go into the drive file.
    await v.readCodes();

    final path = await v.stopLog();
    final csv = File(path!).readAsLinesSync();
    expect(csv.first, contains('event'));
    final lost = csv.indexWhere((l) => l.endsWith('link lost'));
    final back = csv.indexWhere((l) => l.contains('reconnected after'));
    expect(lost, greaterThan(1));
    expect(back, greaterThan(lost));
    expect(csv.length - back, greaterThan(3), reason: 'data rows continue in the same file');

    // The same drive as a .revline session, beside it in Revline/drives, in metric.
    final sp = v.sessionPath!;
    expect(sp, endsWith('.revline'));
    expect(sp, contains('${Platform.pathSeparator}drives${Platform.pathSeparator}'));
    expect(File(sp).uri.pathSegments.last.replaceAll('.revline', ''),
        File(path).uri.pathSegments.last.replaceAll('.csv', ''), reason: 'CSV and session share a name');
    final s = DriveSession.parse(File(sp).readAsStringSync());
    expect(s.complete, isTrue);
    expect(s.header.demo, isTrue);
    expect(s.header.adapter.name, 'Demo car');
    expect(s.channels.map((c) => c.key), ['0C', '0D', 'volt']);
    expect(s.length, csv.length - 1 - s.events.length, reason: 'one sample per CSV data row');
    expect(s.events.map((e) => e.text.split(' ').take(2).join(' ')), containsAllInOrder(['link lost', 'reconnected after']));
    expect(s.car.vin, isNotNull, reason: 'identity read after connect lands in the session');
    expect(s.codes, isNotNull);
    expect(s.readiness, isNotNull);
    expect(s.stats(0).min, greaterThan(400), reason: 'RPM stored as read');
    expect(v.sessionError, isNull);

    await v.disconnect();
    expect(v.state, ConnState.idle);
  });

  test('service functions: gates refuse with the engine running, run once it is off', () async {
    final v = VehicleRepository();
    late DemoTransport car;
    await v.connect(TransportSpec('Demo car', () => car = DemoTransport(latency: const Duration(milliseconds: 1))));
    expect(v.isDemo, isTrue);
    final oil = demoServiceFunctions.firstWhere((f) => f.slot == 'oil_reset');

    final blocked = await v.runService(oil);
    expect(blocked!.blocked, isTrue);
    expect(car.elm.oilServiceKm, 640);

    v.setDemoEngine(false);
    expect(v.demoEngineRunning, isFalse);
    await v.checkServiceConditions();
    expect(v.serviceConditions!.rpm, 0);

    final run = await v.runService(oil);
    expect(run!.success, isTrue, reason: v.serviceLog.map((l) => l.text).join('\n'));
    expect(car.elm.oilServiceKm, 15000);
    expect(v.lastServiceSlot, 'oil_reset');
    expect(v.runningService, isNull);

    // Live polling carries on afterwards on normal OBD addressing.
    await waitFor(() => v.values.containsKey(0x0D));
    await v.disconnect();
  });

  test('recording writes the CSV into csv/ and Drives lists the drive once', () async {
    final root = '${tmp.path}/data/Revline';
    final drives = '$root/drives', csvDir = '$root/csv';
    SharedPreferences.setMockInitialValues({});
    final lib = DriveLibrary(await SharedPreferences.getInstance(), defaultDir: () async => drives);
    final v = VehicleRepository()
      ..drivesDir = (() async => drives)
      ..csvDir = (() async => csvDir);
    await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], const Units(UnitSystem.metric));
    await Future<void>.delayed(const Duration(seconds: 2));
    final path = await v.stopLog();
    await v.disconnect();

    List<String> names(String dir) => Directory(dir).listSync().map((e) => e.uri.pathSegments.last).toList();
    expect(names(csvDir), hasLength(1));
    expect(names(csvDir).single, endsWith('.csv'));
    expect(path, startsWith(csvDir));
    expect(names(drives), hasLength(1));
    expect(names(drives).single, endsWith('.revline'));
    expect(Directory('${tmp.path}/Revline/logs').existsSync(), isFalse, reason: 'not the old CSV folder');

    await lib.refresh();
    expect(lib.entries.length, 1);
    expect(lib.entries.single.path, v.sessionPath);
  });
}
