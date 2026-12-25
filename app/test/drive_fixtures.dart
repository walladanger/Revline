import 'dart:io';
import 'dart:math' as math;

import 'package:obd_core/obd_core.dart';

const fixtureVin = 'WVWZZZ3CZEE512345';

/// A believable commute: cold start, idle, town, a motorway stretch, a link
/// drop and reconnect, codes read half-way. Values in metric, like the app.
String syntheticDrive({
  DateTime? started,
  double minutes = 14,
  int seed = 1,
  bool withCodes = true,
  bool withDrop = true,
  bool complete = true,
  double hz = 8,
  String vin = fixtureVin,
  bool demo = false,
}) {
  final rnd = math.Random(seed);
  final lines = <String>[];
  final chans = [
    for (final id in [0x0C, 0x0D, 0x05, 0x04, 0x0B, 0x11]) SessionChannel.forPid(pidById[id]!),
    SessionChannel.voltage,
  ];
  final w = SessionWriter(
    lines.add,
    SessionHeader(
      started: started ?? DateTime(2026, 11, 27, 8, 10, 4),
      app: '0.1.9',
      source: 'android',
      demo: demo,
      car: SessionCar(vin: vin),
      adapter: const SessionAdapter(name: 'OBDLink MX+', kind: 'ble', version: 'STN2255 v5.10.3', protocol: 'ISO 15765-4 CAN (11 bit, 500 kbaud)'),
      channels: chans,
    ),
  );
  w.snapshot(0.4, SnapKind.identity, encodeIdentity(vin: vin, ecu: 'ECM-EngineControl', calId: '06J906026CQ'));
  w.snapshot(
      0.5,
      SnapKind.readiness,
      encodeReadiness(MonitorStatus(milOn: withCodes, dtcCount: withCodes ? 1 : 0, isDiesel: false, monitors: {
        'Misfire': (true, true),
        'Fuel system': (true, true),
        'Components': (true, true),
        'Catalyst': (true, seed.isEven),
        'Evaporative system': (true, false),
        'Oxygen sensor': (true, true),
        'Oxygen sensor heater': (true, true),
      })));
  final total = minutes * 60;
  final dt = 1 / hz;
  var speed = 0.0, coolant = 12.0 + seed, gear = 1;
  final dropAt = total * 0.42, dropLen = 7.5;
  var dropped = false, back = false;
  for (var s = 0.0; s < total; s += dt) {
    if (withDrop && s >= dropAt && s < dropAt + dropLen) {
      if (!dropped) {
        w.event(s, 'link lost');
        dropped = true;
      }
      continue;
    }
    if (withDrop && dropped && !back) {
      w.event(s, 'reconnected after ${dropLen.toStringAsFixed(1)} s (attempt 3)');
      back = true;
    }
    final p = s / total;
    // Target speed: idle, town stop-and-go, motorway, town, park.
    final target = p < 0.05
        ? 0.0
        : p < 0.30
            ? 35 + 18 * math.sin(s / 23 + seed) - (math.sin(s / 9) > 0.85 ? 40 : 0)
            : p < 0.72
                ? 112 + 8 * math.sin(s / 41 + seed)
                : p < 0.95
                    ? 42 + 15 * math.sin(s / 17)
                    : 0.0;
    final accel = (target.clamp(0, 140) - speed) * 0.04;
    speed = (speed + accel * dt * 8).clamp(0, 140).toDouble();
    gear = speed < 18 ? 1 : speed < 32 ? 2 : speed < 50 ? 3 : speed < 70 ? 4 : speed < 95 ? 5 : 6;
    final ratio = [0, 115, 64, 42, 31, 25, 21][gear];
    var rpm = speed < 2 ? 780.0 + 60 * math.max(0.0, 1 - s / 60) : speed * ratio + 650.0;
    rpm += rnd.nextDouble() * 30 - 15 + (accel > 0.4 ? 300 : 0);
    final load = (speed < 2 ? 21 : 18 + accel.clamp(0, 2) * 30 + speed * 0.12) + rnd.nextDouble() * 3;
    final map = 32 + load * 0.9 + rnd.nextDouble() * 2;
    final throttle = (speed < 2 ? 14.5 : 15 + accel.clamp(0, 2) * 22 + speed * 0.08) + rnd.nextDouble();
    coolant += (91 - coolant) * 0.0035 * dt * 8;
    final volt = 14.15 - (speed < 2 ? 0.25 : 0) + rnd.nextDouble() * 0.06;
    w.sample(s, [rpm, speed, coolant, load, map, throttle, volt]);
    if (withCodes && (s - total * 0.55).abs() < dt / 2) {
      w.snapshot(s, SnapKind.codes, encodeCodes(const [Dtc('P0301', DtcKind.stored, ecu: '7E8'), Dtc('P0441', DtcKind.pending, ecu: '7E8')]));
      w.snapshot(s, SnapKind.freeze,
          encodeFreeze(FreezeFrame('P0301', {pidById[0x0C]!: 2410, pidById[0x0D]!: 63, pidById[0x05]!: 88, pidById[0x04]!: 41.2})));
    }
  }
  if (complete) w.end(total);
  return lines.join('\n');
}

/// Write [text] to [dir]/[name] and return the path.
String writeFixture(Directory dir, String name, String text) {
  final f = File('${dir.path}${Platform.pathSeparator}$name')..writeAsStringSync(text);
  return f.path;
}

const oldCsv = 'time_s,RPM (rpm),Speed (km/h),Coolant temp (°C),voltage (V),event\n'
    '0.000,812.0,0.0,70.0,12.41,\n'
    '0.250,900.0,5.0,71.0,12.40,\n'
    '0.500,,,,,link lost\n'
    '4.100,950.0,6.2,72.0,12.39,\n';

/// A format-2 drive: quality marks, a summary, and System data if asked.
String qualityDrive({bool system = false, double fresh = .92, DateTime? started}) {
  final lines = <String>[];
  final w = SessionWriter(
    lines.add,
    SessionHeader(
      started: started ?? DateTime(2026, 12, 12, 9),
      channels: [SessionChannel.forPid(pidById[0x0C]!), SessionChannel.voltage],
      staleAfterMs: 2000,
      system: system,
    ),
  );
  for (var i = 0; i < 40; i++) {
    w.sample(i * 0.25, [800.0 + i, 13.9], quality: [i % 10 == 0 ? CellQuality.stale : CellQuality.fresh, CellQuality.fresh]);
    if (system) {
      w.traffic(i * 0.25, '>', '010C');
      w.traffic(i * 0.25 + 0.03, '<', '41 0C 0C 80', ms: 30);
    }
  }
  if (system) w.snapshot(5, 'link', {'hz': 4.0, 'cycles': 20, 'timeouts': 1, 'slowestMs': 300});
  w.end(10, QualitySummary(fresh: fresh, lowSpells: 1, lowSeconds: 3, worst: '0C'));
  return lines.join('\n');
}

