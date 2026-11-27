import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Runs init, discovery and one poll on the demo car at [level].
Future<(List<LogRecord>, Map<int, double>)> _run(DebugLevel level) async {
  final got = <LogRecord>[];
  final sub = Logger.root.onRecord.listen(got.add);
  RevLog.setLevel(level);
  try {
    final c = ObdClient(DemoTransport(latency: Duration.zero));
    await c.transport.connect();
    await c.session.initialize();
    c.supportedPids = await c.discoverSupportedPids();
    final r = await c.readPids(pidTable.where((p) => p.pid == 0x0C).toList());
    await c.disconnect();
    return (got, {for (final e in r.entries) e.key: e.value.value});
  } finally {
    await sub.cancel();
  }
}

void main() {
  tearDown(() => Logger.root.level = Level.INFO);

  test('demo session logs init, discovery and traffic at ALL', () async {
    final (got, _) = await _run(DebugLevel.verbose);
    final elm = got.where((r) => r.loggerName == 'revline.elm').map((r) => r.message).toList();
    expect(elm, contains('TX ATZ'));
    expect(elm.any((m) => m.startsWith('RX 010C (') && m.split('\n').first.endsWith(' ms)')), isTrue);
    expect(elm.any((m) => m.startsWith('adapter ')), isTrue);
    expect(elm.any((m) => m.startsWith('ECU ') && m.contains(' PIDs ')), isTrue);
    expect(elm.any((m) => m.startsWith('supported PIDs: ')), isTrue);
    // The first RX line carries no payload (the redactor keeps it verbatim).
    final rx = elm.firstWhere((m) => m.startsWith('RX 010C ('));
    expect(RegExp(r'^RX 010C \(\d+ ms\)\n').hasMatch(rx), isTrue);
  });

  test('INFO emits nothing from elm and builds no traffic strings', () async {
    final (got, _) = await _run(DebugLevel.basic);
    expect(got.where((r) => r.loggerName == 'revline.elm'), isEmpty);
    // Detailed shows the init summary but still no per-command traffic.
    final (det, _) = await _run(DebugLevel.detailed);
    final elm = det.where((r) => r.loggerName == 'revline.elm').map((r) => r.message).toList();
    expect(elm.any((m) => m.startsWith('adapter ')), isTrue);
    expect(elm.any((m) => m.startsWith('TX ') || m.startsWith('RX ')), isFalse);
  });

  test('results are identical at Basic and Verbose', () async {
    final (_, basic) = await _run(DebugLevel.basic);
    final (_, verbose) = await _run(DebugLevel.verbose);
    expect(basic, isNotEmpty);
    expect(verbose.keys, basic.keys);
    // The demo engine drifts with the clock, so compare with a tolerance.
    for (final k in basic.keys) {
      expect(verbose[k], closeTo(basic[k]!, 50));
    }
  });

  test('service run logs run, gates, steps and end at INFO', () async {
    final got = <LogRecord>[];
    final sub = Logger.root.onRecord.listen(got.add);
    try {
      final elm = DemoElm327()..engineRunning = false;
      final c = ObdClient(DemoTransport(elm: elm, latency: Duration.zero));
      await c.connect();
      final f = demoServiceFunctions.firstWhere((f) => f.slot == 'oil_reset');
      final run = await runServiceFunction(c.session, f);
      expect(run.success, isTrue);
      await c.disconnect();
    } finally {
      await sub.cancel();
    }
    final svc = got.where((r) => r.loggerName == 'revline.service').map((r) => r.message).toList();
    expect(svc.first, startsWith('run oil_reset on '));
    expect(svc.any((m) => m.startsWith('gate ') && m.endsWith(' ok')), isTrue);
    expect(svc.any((m) => RegExp(r'^step 1 ok$').hasMatch(m)), isTrue);
    expect(svc.last, 'end ok');
  });
}
