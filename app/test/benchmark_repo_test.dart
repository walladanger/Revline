import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/units.dart';

/// PROD-040.18: the adapter benchmark runs on the connected link, holds live
/// data while it runs, and never gets in the way of a recording.

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 15)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() {
    ElmSession.rejectedByAdapter.clear();
    tmp = Directory.systemTemp.createTempSync('revline_bench');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<(VehicleRepository, DemoTransport)> demo() async {
    final v = VehicleRepository()
      ..csvDir = (() async => '${tmp.path}/csv')
      ..drivesDir = (() async => '${tmp.path}/drives');
    addTearDown(v.disconnect);
    DemoTransport? t;
    await v.connect(TransportSpec('Demo car', () => t = DemoTransport(latency: const Duration(milliseconds: 1))));
    expect(v.state, ConnState.connected);
    return (v, t!);
  }

  const short = Duration(milliseconds: 300);

  test('runBench on the demo ELM returns three steps for this adapter', () async {
    final (v, _) = await demo();
    final r = await v.runBench(counts: quickCounts, perStep: short, quick: true);
    expect(r, isNotNull);
    expect(r!.steps, hasLength(3));
    expect(r.steps.first.sensors, 1);
    expect(r.steps.first.hz, greaterThan(0));
    expect(r.demo, isTrue);
    expect(r.adapterKey, v.currentAdapterKey);
    expect(r.adapterKey, isNot(contains(v.vin ?? '@@')));
    expect(v.benchmarking, isFalse);
  });

  test('refuses while recording', () async {
    final (v, _) = await demo();
    await v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric));
    expect(await v.runBench(counts: quickCounts, perStep: short, quick: true), isNull);
    expect(v.benchmarkNote, 'Stop recording first');
    await v.stopLog();
  });

  test('disconnect mid-benchmark stops it and live data resumes after reconnect', () async {
    final (v, t) = await demo();
    final run = v.runBench(counts: quickCounts, perStep: const Duration(seconds: 3), quick: true);
    await waitFor(() => v.benchmarking);
    await t.disconnect();
    expect(await run, isNull);
    expect(v.benchmarkNote, 'benchmark stopped');
    expect(v.benchmarking, isFalse);
    await waitFor(() => v.state == ConnState.connected);
    final before = v.hz;
    v.values.remove(0x0C);
    await waitFor(() => v.values[0x0C] != null);
    expect(before, isNotNull);
  });

  test('pressing Record during a benchmark cancels it and records normally', () async {
    final (v, _) = await demo();
    final run = v.runBench(counts: quickCounts, perStep: const Duration(seconds: 3), quick: true);
    await waitFor(() => v.benchmarking);
    await v.startLog([pidById[0x0C]!], const Units(UnitSystem.metric));
    expect(await run, isNull);
    expect(v.logging, isTrue);
    await waitFor(() => v.logRows > 3);
    await v.stopLog();
  });
}
