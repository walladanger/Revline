import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/units.dart';

import 'sim_dongle.dart';

/// PROD-040.18: every recorded value is marked fresh / stale / timeout /
/// no data; low quality is written into the drive; System data adds the
/// adapter traffic and link stats.

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 15)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

const metric = Units(UnitSystem.metric);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() {
    ElmSession.rejectedByAdapter.clear();
    tmp = Directory.systemTemp.createTempSync('revline_quality');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  VehicleRepository repo() => VehicleRepository()
    ..csvDir = (() async => '${tmp.path}/csv')
    ..drivesDir = (() async => '${tmp.path}/drives')
    ..linkEvery = const Duration(milliseconds: 300);

  Future<VehicleRepository> demo({DemoTransport? Function()? hold}) async {
    final v = repo();
    addTearDown(v.disconnect);
    await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    expect(v.state, ConnState.connected);
    return v;
  }

  DriveSession drive(VehicleRepository v) => DriveSession.parse(File(v.sessionPath!).readAsStringSync());

  test('stale cells are blank and marked', () async {
    final v = await demo();
    v
      ..staleAfter = const Duration(milliseconds: 1)
      ..slowPerCycle = 1;
    // Many slow PIDs read one per cycle: each is old most of the time.
    final slow = [for (final id in [0x05, 0x0F, 0x2F, 0x33, 0x46, 0x5C]) pidById[id]!];
    await v.startLog([pidById[0x0C]!, ...slow], metric);
    await waitFor(() => v.logRows > 20);
    final csvPath = await v.stopLog();
    final d = drive(v);
    expect(d.header.staleAfterMs, 1);
    expect(d.quality, isNotNull);
    final coolant = d.channelIndex('05');
    expect(d.quality![coolant], contains(CellQuality.stale));
    final csv = File(csvPath!).readAsLinesSync();
    final head = csv.first.split(',');
    final qCol = head.indexWhere((h) => h == '${pidById[0x05]!.label} q');
    expect(qCol, greaterThan(0), reason: head.join(' | '));
    final staleRow = csv.skip(1).map((l) => l.split(',')).firstWhere((c) => c.length > qCol && c[qCol] == 'stale');
    expect(staleRow[qCol - 1], isEmpty, reason: 'a stale value is not repeated');
  });

  test('a low-quality spell writes events and calls onQualityLow once', () async {
    final v = await demo();
    var calls = 0;
    List<String>? worst;
    v
      ..staleAfter = const Duration(milliseconds: 1)
      ..slowPerCycle = 1
      ..thresholds = const QualityThresholds(lowFresh: 0.99, recoverFresh: 1.01)
      ..onQualityLow = (low, w) {
        calls++;
        worst = w;
      };
    await v.startLog([pidById[0x0C]!, pidById[0x05]!, pidById[0x0F]!, pidById[0x46]!], metric);
    await waitFor(() => v.logRows > 15);
    expect(v.qualityLow, isTrue);
    await v.stopLog();
    expect(calls, 1);
    expect(worst, isNotEmpty);
    final d = drive(v);
    expect(d.events.where((e) => e.text.startsWith('quality low:')), hasLength(1));
    expect(d.qualitySummary, isNotNull);
    expect(d.qualitySummary!.lowSpells, 1);
    expect(v.lastSummary!.lowSpells, 1);
  });

  test('the summary is saved and the drive list can read it', () async {
    final v = await demo();
    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], metric);
    await waitFor(() => v.logRows > 5);
    await v.stopLog();
    final text = File(v.sessionPath!).readAsStringSync();
    final q = DriveSession.parse(text).qualitySummary!;
    expect(q.fresh, greaterThan(0.5));
    expect(SessionSummary.scan(text).quality!.fresh, q.fresh);
  });

  test('system data writes traffic and link snapshots', () async {
    final v = await demo();
    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], metric, system: true);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await v.stopLog();
    final d = drive(v);
    expect(d.system, isTrue);
    expect(d.traffic.where((t) => t.dir == '>' && t.text.contains('010C')), isNotEmpty);
    expect(d.traffic.where((t) => t.dir == '<'), isNotEmpty);
    expect(d.traffic.where((t) => t.dir == '<' && t.ms != null), isNotEmpty);
    final link = d.snapshots.where((s) => s.kind == 'link').toList();
    expect(link, isNotEmpty);
    expect(link.first.data['hz'], isA<num>());
  });

  test('system data on a native dongle: link snapshots, no traffic, no error', () async {
    final transport = SimDongle(respond: (request) {
      if (request[0] == 0x01 && request[1] == 0x00) return [0x41, 0x00, 0, 0x10, 0, 0];
      if (request[0] == 0x01 && request[1] == 0x0C) return [0x41, 0x0C, 0x0C, 0x80];
      return [0x7F, request[0], 0x11];
    });
    final v = repo();
    addTearDown(v.disconnect);
    await v.connect(TransportSpec('Native test', () => transport, isDongle: true));
    await waitFor(() => v.values[0x0C] != null);
    await v.startLog([pidById[0x0C]!], metric, system: true);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await v.stopLog();
    final d = drive(v);
    expect(d.system, isTrue);
    expect(d.traffic, isEmpty);
    expect(d.snapshots.where((s) => s.kind == 'link'), isNotEmpty);
    expect(v.sessionError, isNull);
  });

  test('link lost marks values timed out; after reconnect they are fresh again', () async {
    final v = repo();
    addTearDown(v.disconnect);
    DemoTransport? current;
    await v.connect(TransportSpec('Demo car', () => current = DemoTransport(latency: const Duration(milliseconds: 1))));
    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], metric);
    await waitFor(() => v.logRows > 5);
    await current!.disconnect();
    await waitFor(() => v.state == ConnState.reconnecting);
    expect(v.qualityOf(0x0C), CellQuality.timeout);
    await waitFor(() => v.state == ConnState.connected);
    final after = v.logRows;
    await waitFor(() => v.logRows > after + 5);
    expect(v.qualityOf(0x0C), CellQuality.fresh);
    await v.stopLog();
    final d = drive(v);
    final back = d.events.firstWhere((e) => e.text.startsWith('reconnected')).s;
    final i = d.t.indexWhere((t) => t > back);
    expect(d.quality == null || d.quality![0][i + 1] == CellQuality.fresh, isTrue);
  });

  test('stopping cancels the traffic; a second recording without system data has none', () async {
    final v = await demo();
    await v.startLog([pidById[0x0C]!], metric, system: true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await v.stopLog();
    final first = File(v.sessionPath!).readAsLinesSync();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(File(v.sessionPath!).readAsLinesSync().length, first.length, reason: 'nothing written after the end line');
    expect(first.last, startsWith('{"end"'));
    await v.startLog([pidById[0x0C]!], metric);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await v.stopLog();
    expect(drive(v).traffic, isEmpty);
    expect(drive(v).system, isFalse);
  });

  test('quality columns off leaves the CSV header as before', () async {
    final v = await demo();
    v.csvQualityCols = false;
    final path0 = await (() async {
      await v.startLog([pidById[0x0C]!, pidById[0x0D]!], metric);
      await waitFor(() => v.logRows > 2);
      return v.stopLog();
    })();
    expect(File(path0!).readAsLinesSync().first, 'time_s,RPM (rpm),Speed (km/h),voltage (V),event');
  });

  test('changing CSV columns or stale-after mid-recording keeps the CSV in line', () async {
    final v = await demo();
    await v.startLog([pidById[0x0C]!, pidById[0x0D]!], metric);
    await waitFor(() => v.logRows > 3);
    v
      ..csvQualityCols = false
      ..staleAfter = const Duration(milliseconds: 1);
    final before = v.logRows;
    await waitFor(() => v.logRows > before + 5);
    final path = await v.stopLog();
    final lines = File(path!).readAsLinesSync();
    final n = lines.first.split(',').length;
    for (final l in lines.skip(1)) {
      expect(l.split(',').length, n, reason: l);
    }
    expect(drive(v).header.staleAfterMs, 2000);
    expect(drive(v).quality, isNull, reason: 'marks follow the stale-after the drive was started with');
  });

  test('a second stop keeps what the last recording was', () async {
    final v = await demo();
    await v.startLog([pidById[0x0C]!], metric, system: true);
    await waitFor(() => v.logRows > 3);
    final first = await v.stopLog();
    final summary = v.lastSummary;
    expect(v.lastWasSystem, isTrue);
    final again = await v.stopLog();
    expect(again, first);
    expect(v.lastWasSystem, isTrue, reason: 'still warn before sharing this System drive');
    expect(v.lastSummary, same(summary));
  });

  test('the poll shape counts what each cycle really reads', () async {
    final v = await demo();
    v.setWatched({0x05, 0x0F});
    final fast = [pidById[0x0C]!, pidById[0x0D]!];
    final (f, slow) = v.pollShapeFor(fast);
    expect(f, greaterThanOrEqualTo(2));
    expect(slow, greaterThanOrEqualTo(2), reason: 'watched gauges are read in turn too');
  });

  group('extras', () {
    test('stop after a set time ends the recording and says so', () async {
      final v = await demo();
      v
        ..stopAfter = const Duration(milliseconds: 400)
        ..autoStopCheckEvery = const Duration(milliseconds: 50);
      await v.startLog([pidById[0x0C]!], metric);
      await waitFor(() => !v.logging);
      expect(drive(v).events.where((e) => e.text.startsWith('auto stop: time')), hasLength(1));
      expect(v.takeAutoStopNote(), contains('after'));
    });

    test('markers are numbered events in the drive and the CSV', () async {
      final v = await demo();
      await v.startLog([pidById[0x0C]!], metric);
      await waitFor(() => v.logRows > 2);
      v.addMarker();
      v.addMarker();
      final csv = await v.stopLog();
      final ev = [for (final e in drive(v).events) e.text];
      expect(ev, containsAllInOrder(['marker 1', 'marker 2']));
      expect(File(csv!).readAsStringSync(), contains('marker 2'));
      v.addMarker();
      expect(v.markerCount, 2, reason: 'no marker without a recording');
    });

    test('read codes and readiness at start puts fresh snapshots in the drive', () async {
      final v = await demo();
      v.readAtStart = true;
      await v.startLog([pidById[0x0C]!], metric);
      await waitFor(() => v.logRows > 10);
      await v.stopLog();
      final kinds = drive(v).snapshots.where((s) => s.s > 0).map((s) => s.kind).toSet();
      expect(kinds, containsAll([SnapKind.codes, SnapKind.readiness]));
    });

    test('start when the car moves: starts once, re-arms only after 30 s still', () async {
      final v = await demo();
      var starts = 0;
      v
        ..startWhenMoving = true
        ..stillToRearm = const Duration(milliseconds: 300)
        ..onAutoStart = () async {
          starts++;
          await v.startLog([pidById[0x0C]!], metric);
        };
      v.checkAutoStart(speed: 30);
      await waitFor(() => v.logging);
      expect(starts, 1);
      await v.stopLog();
      v.checkAutoStart(speed: 30);
      expect(v.logging, isFalse, reason: 'stopped while moving: not straight back on');
      v.checkAutoStart(speed: 0);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      v.checkAutoStart(speed: 0);
      v.checkAutoStart(speed: 12);
      await waitFor(() => v.logging);
      expect(starts, 2);
      await v.stopLog();
    });

    test('start when moving is off by default', () async {
      final v = await demo();
      var starts = 0;
      v.onAutoStart = () async => starts++;
      v.checkAutoStart(speed: 50);
      expect(starts, 0);
    });
  });
}
