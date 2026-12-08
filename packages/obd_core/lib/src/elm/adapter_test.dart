/// Adapter self-test: tells genuine/STN adapters from clones and measures how
/// fast and capable the link actually is.
library;

import 'elm_response.dart';
import 'elm_session.dart';

enum CheckResult { pass, warn, fail, info }

class AdapterCheck {
  AdapterCheck(this.name, this.result, this.detail);
  final String name;
  final CheckResult result;
  final String detail;
}

class AdapterReport {
  AdapterReport(this.checks, this.grade, this.summary, {this.latencyMs, this.chip});
  final List<AdapterCheck> checks;

  /// A (excellent) … D (unreliable).
  final String grade;
  final String summary;
  final double? latencyMs;

  /// "STN (OBDLink-class)", "ELM327 (genuine-like)" or "ELM327 clone".
  final String? chip;
}

/// Runs the self-test over an initialised [session]. [supported] = supported
/// Mode 01 PIDs, used to pick safe requests.
Future<AdapterReport> runAdapterSelfTest(ElmSession session, {required Set<int> supported, int samples = 10}) async {
  final checks = <AdapterCheck>[];
  Future<String> raw(String c) => session.sendRaw(c, timeout: const Duration(seconds: 3));

  // 1. Identity.
  final ati = (await raw('ATI')).trim();
  final desc = (await raw('AT@1')).trim();
  final sti = (await raw('STI')).trim();
  final isStn = sti.isNotEmpty && sti != '?' && !sti.contains('timeout') && sti.toUpperCase().contains('STN');
  final cloneVersion = RegExp(r'v(1\.5|2\.1)\b').hasMatch(ati);
  final noDesc = desc.isEmpty || desc == '?' || desc.contains('timeout');
  final String chip;
  if (isStn) {
    chip = 'STN (OBDLink-class)';
    checks.add(AdapterCheck('Chip', CheckResult.pass, '$sti — professional STN chip'));
  } else if (ati.toUpperCase().contains('ELM329')) {
    chip = 'ELM329';
    checks.add(AdapterCheck('Chip', CheckResult.pass, ati));
  } else if (cloneVersion && noDesc) {
    chip = 'ELM327 clone';
    checks.add(AdapterCheck('Chip', CheckResult.warn,
        '$ati with no device description. The missing device description suggests clone firmware.'));
  } else {
    chip = 'ELM327 (genuine-like)';
    checks.add(AdapterCheck('Chip', CheckResult.pass, '${ati.isEmpty ? 'Unknown' : ati}${noDesc ? '' : ' — $desc'}'));
  }

  // 2. A command clones commonly lack (ignition sense, v1.4+).
  final ign = (await raw('ATIGN')).trim().toUpperCase();
  checks.add(ign == 'ON' || ign == 'OFF'
      ? AdapterCheck('Ignition sense (ATIGN)', CheckResult.pass, 'Reports $ign')
      : AdapterCheck('Ignition sense (ATIGN)', CheckResult.info, 'Not supported — typical of clones'));

  // 3. Voltage sanity.
  final volt = parseVoltage(await raw('ATRV'));
  if (volt == null) {
    checks.add(AdapterCheck('Battery voltage', CheckResult.warn, 'Adapter did not report voltage'));
  } else {
    final ok = volt > 9 && volt < 16;
    checks.add(AdapterCheck('Battery voltage', ok ? CheckResult.pass : CheckResult.warn, '${volt.toStringAsFixed(1)} V'));
  }

  // 4. Round-trip latency on a PID every car answers quickly.
  final probe = supported.contains(0x0C) ? '010C' : '0100';
  final times = <int>[];
  var timeouts = 0;
  for (var i = 0; i < samples; i++) {
    final sw = Stopwatch()..start();
    try {
      await session.send(probe, timeout: const Duration(seconds: 2));
      times.add(sw.elapsedMilliseconds);
    } on ElmException catch (e) {
      if (e.kind == ElmErrorKind.timeout) timeouts++;
    }
  }
  double? latency;
  if (times.isNotEmpty) {
    times.sort();
    latency = times[times.length ~/ 2].toDouble(); // median
    final r = latency < 60
        ? CheckResult.pass
        : latency < 150
            ? CheckResult.pass
            : latency < 300
                ? CheckResult.warn
                : CheckResult.fail;
    final hz = 1000 / latency;
    checks.add(AdapterCheck('Response time', r,
        '${latency.round()} ms median over ${times.length} requests (≈${hz.toStringAsFixed(1)} single-PID reads/s)${timeouts > 0 ? ', $timeouts timeouts' : ''}'));
  } else {
    checks.add(AdapterCheck('Response time', CheckResult.fail, 'No answers to $probe'));
  }

  // 5. Multi-PID requests (several PIDs in one request: big speed-up on CAN).
  var multi = false;
  if (session.protocol.isCan && supported.contains(0x0C) && supported.contains(0x0D)) {
    try {
      final msgs = await session.request('010C0D');
      final got = msgs.expand((m) => m.data).toList();
      multi = got.length >= 6 && got.contains(0x0D);
    } on ElmException {
      multi = false;
    }
    checks.add(AdapterCheck('Multi-PID requests', multi ? CheckResult.pass : CheckResult.warn,
        multi ? 'Supported — gauges refresh faster' : 'Not supported — one PID per request'));
  } else {
    checks.add(AdapterCheck('Multi-PID requests', CheckResult.info, 'Only tested on CAN cars'));
  }

  // 6. Multi-frame (ISO-TP) — needed for VIN and most module data.
  var vinOk = false;
  try {
    final msgs = await session.request('0902', timeout: const Duration(seconds: 4));
    vinOk = msgs.any((m) => m.data.length >= 17);
  } on ElmException {
    vinOk = false;
  }
  checks.add(AdapterCheck('Multi-frame messages (VIN)', vinOk ? CheckResult.pass : CheckResult.warn,
      vinOk ? 'Long messages reassemble correctly' : 'VIN request failed — car may not support it, or the adapter drops frames'));

  // Grade.
  final fails = checks.where((c) => c.result == CheckResult.fail).length;
  final warns = checks.where((c) => c.result == CheckResult.warn).length;
  final fast = latency != null && latency < 150;
  final String grade;
  if (fails > 0 || timeouts > samples ~/ 3) {
    grade = 'D';
  } else if ((isStn || chip.startsWith('ELM327 (genuine')) && fast && warns == 0) {
    grade = 'A';
  } else if (fast && warns <= 1) {
    grade = 'B';
  } else {
    grade = 'C';
  }
  final summary = switch (grade) {
    'A' => 'Excellent adapter. Everything Revline does will work well.',
    'B' => 'Good adapter. Fine for live data and codes; occasional quirks possible.',
    'C' => 'Usable but limited. Expect slower gauges; keep it close to the car.',
    _ => 'Unreliable link. Expect drops — try another adapter or a wired connection.',
  };
  return AdapterReport(checks, grade, summary, latencyMs: latency, chip: chip);
}
