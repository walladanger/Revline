import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Build a small session in memory and return the file text.
String _record({bool end = true, void Function(SessionWriter w)? extra}) {
  final lines = <String>[];
  final chans = [SessionChannel.forPid(pidById[0x0C]!), SessionChannel.forPid(pidById[0x0D]!), SessionChannel.voltage];
  final w = SessionWriter(
    lines.add,
    SessionHeader(
      started: DateTime(2026, 11, 27, 8, 10, 0),
      app: '0.1.9',
      source: 'android',
      adapter: const SessionAdapter(name: 'OBDLink MX+', kind: 'ble', version: 'STN2255 v5.10.3', protocol: 'ISO 15765-4 CAN'),
      channels: chans,
    ),
  );
  w.snapshot(0.2, SnapKind.identity, encodeIdentity(vin: 'WVWZZZ3CZEE123456', ecu: 'ECM-EngineControl', calId: '06J906026CQ'));
  for (var i = 0; i < 50; i++) {
    final s = i * 0.1;
    w.sample(s, [800 + i * 20.0, i < 10 ? null : i.toDouble(), 13.912345]);
  }
  w.event(5.0, 'link lost');
  w.event(9.5, 'reconnected after 4.5 s (attempt 2)');
  for (var i = 0; i < 10; i++) {
    w.sample(9.6 + i * 0.1, [900, 30, 14.0]);
  }
  w.snapshot(10.0, SnapKind.codes, encodeCodes(const [Dtc('P0301', DtcKind.stored, ecu: '7E8'), Dtc('P0420', DtcKind.pending)]));
  w.snapshot(10.1, SnapKind.freeze, encodeFreeze(FreezeFrame('P0301', {pidById[0x0C]!: 2450.0, pidById[0x05]!: 88.0})));
  w.snapshot(
      10.2,
      SnapKind.readiness,
      encodeReadiness(MonitorStatus(milOn: true, dtcCount: 1, isDiesel: false, monitors: {
        'Misfire': (true, true),
        'Catalyst': (true, false),
      })));
  extra?.call(w);
  if (end) w.end(10.5);
  return lines.join('\n');
}

void main() {
  group('session file', () {
    test('round trip: header, samples, events, snapshots', () {
      final s = DriveSession.parse(_record());
      expect(s.complete, isTrue);
      expect(s.skippedLines, 0);
      expect(s.header.app, '0.1.9');
      expect(s.header.adapter.name, 'OBDLink MX+');
      expect(s.header.started, DateTime(2026, 11, 27, 8, 10, 0));
      expect(s.channels.map((c) => c.key), ['0C', '0D', 'volt']);
      expect(s.length, 60);
      expect(s.series('0C')![3], 860);
      // Missing values come back as NaN, voltage rounded to decimals + 2.
      expect(s.series('0D')![3].isNaN, isTrue);
      expect(s.series('volt')![0], 13.9123);
      expect(s.events.map((e) => e.text), ['link lost', 'reconnected after 4.5 s (attempt 2)']);
      expect(s.events.first.isLinkLost, isTrue);
      expect(s.car.vin, 'WVWZZZ3CZEE123456');
      expect(s.car.calId, '06J906026CQ');
      expect(s.codes!.map((d) => '${d.code}/${d.kind.name}/${d.ecu}'), ['P0301/stored/7E8', 'P0420/pending/']);
      expect(s.freezeFrame!.triggerDtc, 'P0301');
      expect(s.freezeFrame!.values[pidById[0x05]!], 88.0);
      expect(s.readiness!.milOn, isTrue);
      expect(s.readiness!.monitors['Catalyst'], (true, false));
      expect(s.duration, closeTo(10.5, 1e-9));
    });

    test('channels stay metric and map back to the PID table', () {
      final s = DriveSession.parse(_record());
      expect(s.channels[0].pidDef, same(pidById[0x0C]));
      expect(s.channels[2].pidDef, isNull);
    });

    test('a file cut off mid-line still opens, marked incomplete', () {
      final text = _record(end: false);
      final cut = text.substring(0, text.length - 25); // chops the readiness snapshot in half
      final s = DriveSession.parse(cut);
      expect(s.complete, isFalse);
      expect(s.skippedLines, 1);
      expect(s.length, 60);
      expect(s.codes, isNotNull);
      expect(s.readiness, isNull);
    });

    test('module scan snapshot round trip', () {
      final r = ModuleResult(vagUdsModules.first)
        ..present = true
        ..partNumber = '06J906026CQ'
        ..softwareVersion = '0040';
      r.dtcs.add(UdsDtc('P0301', 0x00, 0x09));
      final s = DriveSession.parse(_record(extra: (w) => w.snapshot(10.3, SnapKind.modules, encodeModules([r]))));
      final m = s.modules!.single;
      expect(m.module.address, vagUdsModules.first.address);
      expect(m.present, isTrue);
      expect(m.partNumber, '06J906026CQ');
      expect(m.dtcs.single.confirmed, isTrue);
    });

    test('not a session file is refused', () {
      expect(() => DriveSession.parse('{"hello":1}'), throwsFormatException);
      expect(() => DriveSession.parse(''), throwsFormatException);
    });

    test('nothing is written after end', () {
      final lines = <String>[];
      final w = SessionWriter(lines.add, SessionHeader(started: DateTime(2026), channels: const [SessionChannel.voltage]));
      w.sample(0, [12]);
      w.end();
      w.sample(1, [12]);
      w.event(1, 'x');
      expect(lines.length, 3);
    });
  });

  group('lookups', () {
    final s = DriveSession.parse(_record());

    test('indexAt / valueAt find the nearest real value', () {
      expect(s.indexAt(-1), 0);
      expect(s.indexAt(0.25), 2);
      expect(s.indexAt(999), s.length - 1);
      expect(s.valueAt(0, 0.21), 840); // sample at 0.2
      // Speed isn't read until 1.0 s: found with the default 2 s window, not with 0.5 s.
      expect(s.valueAt(1, 0.3), 10);
      expect(s.valueAt(1, 0.3, within: 0.5), isNull);
      expect(s.valueAt(1, 1.04), 10, reason: 'nearest of 1.0 and 1.1 s');
    });

    test('stats over a window', () {
      final all = s.stats(0);
      expect(all.min, 800);
      expect(all.max, 1780);
      final w = s.stats(0, 0.0, 0.45);
      expect(w.count, 5);
      expect(w.avg, closeTo(840, 1e-9));
      expect(s.stats(1, 0, 0.5).isEmpty, isTrue);
    });
  });

  group('summary scan', () {
    test('reads header, VIN, codes and duration without the samples', () {
      final sum = SessionSummary.scan(_record());
      expect(sum.car.vin, 'WVWZZZ3CZEE123456');
      expect(sum.codeCount, 2);
      expect(sum.complete, isTrue);
      expect(sum.duration, 10.5);
      expect(sum.channelCount, 3);
      expect(sum.carKey, 'WVWZZZ3CZEE123456');
      expect(sum.carLabel, startsWith('Volkswagen'));
    });

    test('incomplete file: duration from the last time stamp', () {
      final sum = SessionSummary.scan(_record(end: false));
      expect(sum.complete, isFalse);
      expect(sum.duration, closeTo(10.2, 1e-9));
    });

    test('demo and unknown cars group on their own', () {
      final lines = <String>[];
      SessionWriter(lines.add, SessionHeader(started: DateTime(2026), channels: const [], demo: true)).end(1);
      expect(SessionSummary.scan(lines.join('\n')).carLabel, 'Demo car');
      lines.clear();
      SessionWriter(lines.add, SessionHeader(started: DateTime(2026), channels: const [])).end(1);
      expect(SessionSummary.scan(lines.join('\n')).carKey, 'unknown');
    });
  });

  group('CSV logs from 0.1.x', () {
    const csv = 'time_s,RPM (rpm),Speed (mph),Coolant temp (°F),"Odd, name (x)",voltage (V),event\n'
        '0.000,812.0,0.0,70.0,1,12.41,\n'
        '0.250,900.0,5.0,71.0,2,12.40,\n'
        '0.300,,,,,,link lost\n'
        '4.100,950.0,6.2,72.0,3,12.39,\n';

    test('imports values as written, keeps units, events and the start time', () {
      final s = DriveSession.fromCsv(csv, fileName: 'revline_20261126_174200.csv');
      expect(s.header.source, 'csv');
      expect(s.header.started, DateTime(2026, 11, 26, 17, 42));
      expect(s.length, 3);
      expect(s.channels.map((c) => c.key), ['0C', '0D', '05', 'csv:Odd, name', 'volt']);
      // Speed in mph is not the PID's metric unit, so no PID conversion is applied.
      expect(s.channels[1].unit, 'mph');
      expect(s.channels[1].pidDef, isNull);
      expect(s.channels[0].pidDef, same(pidById[0x0C]));
      expect(s.series('0D')![1], 5.0);
      expect(s.events.single.text, 'link lost');
      expect(s.duration, 4.1);
    });

    test('summary of a CSV', () {
      final sum = SessionSummary.scanCsv(csv, fileName: 'revline_20261126_174200.csv');
      expect(sum.isCsv, isTrue);
      expect(sum.carKey, 'csv');
      expect(sum.duration, 4.1);
      expect(sum.channelCount, 5);
    });

    test('a non-Revline CSV is refused', () {
      expect(() => DriveSession.fromCsv('a,b\n1,2'), throwsFormatException);
    });

    test('export back to CSV keeps events in time order', () {
      final s = DriveSession.parse(_record());
      final out = s.toCsv().split('\n');
      expect(out.first, 'time_s,RPM (rpm),Speed (km/h),Voltage (V),event');
      final lost = out.indexWhere((l) => l.endsWith('link lost'));
      expect(out[lost - 1], startsWith('4.900,'));
      final again = DriveSession.fromCsv(s.toCsv(), fileName: 'revline_20261127_081000.csv');
      expect(again.length, s.length);
      expect(again.events.length, 2);
    });
  });

  test('file names carry the start time', () {
    final t = DateTime(2026, 1, 2, 3, 4, 5);
    expect(sessionBaseName(t), 'revline_20260102_030405');
    expect(startFromFileName('${sessionBaseName(t)}$sessionExtension'), t);
    expect(startFromFileName('drive.revline'), isNull);
  });

  group('format 2 (PROD-040.18)', () {
    String fmt2() {
      final lines = <String>[];
      final w = SessionWriter(
        lines.add,
        SessionHeader(
          started: DateTime(2026, 12, 12, 9),
          channels: [SessionChannel.forPid(pidById[0x0C]!), SessionChannel.forPid(pidById[0x10]!)],
          staleAfterMs: 2000,
          system: true,
        ),
      );
      w.sample(0.0, [800, 3.1]);
      w.sample(0.5, [810, null], quality: [CellQuality.fresh, CellQuality.stale]);
      w.traffic(1.0, '>', '010C');
      w.traffic(1.03, '<', '41 0C 1A F8', ms: 30);
      w.end(2.0, const QualitySummary(fresh: .75, lowSpells: 1, lowSeconds: 1.0, worst: '0x10'));
      return lines.join('\n');
    }

    test('format 2 round trip keeps quality, traffic and summary', () {
      final d = DriveSession.parse(fmt2());
      expect(d.header.format, 2);
      expect(d.quality![1][1], CellQuality.stale);
      expect(d.quality![0][1], CellQuality.fresh);
      expect(d.quality![1][0], CellQuality.fresh);
      expect(d.traffic.length, 2);
      expect(d.traffic[0].dir, '>');
      expect(d.traffic[0].text, '010C');
      expect(d.traffic[1].ms, 30);
      expect(d.qualitySummary!.lowSpells, 1);
      expect(d.qualitySummary!.worst, '0x10');
      expect(d.system, isTrue);
      expect(d.header.staleAfterMs, 2000);
    });

    test('all-fresh samples write no q key', () {
      final first = fmt2().split('\n')[1];
      expect(first, isNot(contains('"q"')));
      expect(fmt2().split('\n')[2], contains('"q":[0,1]'));
    });

    test('format 1 file still parses with no quality', () {
      final d = DriveSession.parse(_record());
      expect(d.quality, isNull);
      expect(d.traffic, isEmpty);
      expect(d.qualitySummary, isNull);
      expect(d.system, isFalse);
    });

    test('scan reads the quality summary from the end line', () {
      expect(SessionSummary.scan(fmt2()).quality!.fresh, .75);
      expect(SessionSummary.scan(_record()).quality, isNull);
      expect(SessionSummary.scan(fmt2()).system, isTrue);
      expect(SessionSummary.scan(_record()).system, isFalse);
    });

    test('cell quality codes and csv names', () {
      expect([for (final q in CellQuality.values) q.code], [0, 1, 2, 3]);
      expect([for (final q in CellQuality.values) q.csv], ['fresh', 'stale', 'timeout', 'nodata']);
      expect(CellQuality.fromCode(2), CellQuality.timeout);
    });
  });
}
