/// Service functions (maintenance reset, EPB service mode, battery registration,
/// throttle adaptation …): scripted UDS sequences that WRITE to a module.
///
/// Scope: these gates apply ONLY to processes that write to the car (service
/// functions now; coding, adaptations and ECU flashing later). Nothing that
/// reads — live data, fault codes, freeze frame, VIN, module scan — is gated.
///
/// Safety model (enforced here, not just in the UI):
/// * A procedure is data — from a data pack, or the built-in demo set. Nothing
///   is guessed. Pack procedures must be marked `verified` to run at all.
/// * Demo procedures only run against the demo car; pack procedures never do.
/// * [runServiceFunction] reads RPM, speed and battery voltage itself and
///   refuses to start unless every [ServiceRequirements] gate passes.
/// * Every step states the response it expects; anything else stops the run
///   and nothing further is sent (apart from returning to the default session).
library;

import '../elm/elm_response.dart';
import '../elm/elm_session.dart';
import '../log/rev_log.dart';
import '../transport.dart';
import 'module_scan.dart' show UdsModule;

final _log = RevLog.of('service');

class ServiceRequirements {
  const ServiceRequirements({
    this.engineOff = true,
    this.stationary = true,
    this.minVolts = 12.0,
    this.needsStn = false,
  });
  final bool engineOff;
  final bool stationary;
  final double minVolts;

  /// Long multi-frame writes that cheap ELM327 clones mangle.
  final bool needsStn;

  factory ServiceRequirements.fromJson(Map<String, dynamic>? j) => ServiceRequirements(
        engineOff: (j?['engine_off'] as bool?) ?? true,
        stationary: (j?['stationary'] as bool?) ?? true,
        minVolts: ((j?['min_volts'] as num?) ?? 12.0).toDouble(),
        needsStn: (j?['stn'] as bool?) ?? false,
      );
}

/// Live readings the gates are judged on. Null = could not be read.
class ServiceConditions {
  const ServiceConditions({this.rpm, this.kmh, this.volts, this.isStn = false, required this.at});
  final double? rpm;
  final double? kmh;
  final double? volts;
  final bool isStn;
  final DateTime at;
}

class GateCheck {
  GateCheck(this.label, this.ok, this.detail);
  final String label;

  /// null = unknown (treated as not satisfied).
  final bool? ok;
  final String detail;
}

/// Evaluate requirements against live readings. Unknown values fail safe.
List<GateCheck> checkGates(ServiceRequirements r, ServiceConditions c) => [
      GateCheck('Ignition on', c.volts == null ? null : c.volts! > 9,
          c.volts == null ? 'No voltage reading' : '${c.volts!.toStringAsFixed(1)} V at the OBD port'),
      if (r.engineOff)
        GateCheck('Engine off', c.rpm == null ? null : c.rpm! < 50, c.rpm == null ? 'RPM unknown' : '${c.rpm!.round()} rpm'),
      if (r.stationary)
        GateCheck('Car stationary', c.kmh == null ? null : c.kmh! < 0.5, c.kmh == null ? 'Speed unknown' : '${c.kmh!.round()} km/h'),
      GateCheck('Battery ≥ ${r.minVolts.toStringAsFixed(1)} V', c.volts == null ? null : c.volts! >= r.minVolts,
          c.volts == null ? 'Unknown' : (c.volts! >= r.minVolts ? 'OK' : 'Connect a battery charger first')),
      if (r.needsStn) GateCheck('STN-class adapter', c.isStn, c.isStn ? 'OK' : 'Needs an OBDLink/STN adapter'),
    ];

bool gatesPass(List<GateCheck> g) => g.every((c) => c.ok == true);

/// Read RPM (010C), speed (010D), voltage (ATRV) and the chip type (STI).
/// Call with normal OBD addressing active.
Future<ServiceConditions> readServiceConditions(ElmSession s) async {
  Future<List<int>?> pid(String req, int len) async {
    try {
      for (final m in await s.request(req, timeout: const Duration(milliseconds: 1500))) {
        if (m.data.length >= 2 + len && m.data[0] == 0x41) return m.data.sublist(2, 2 + len);
      }
    } on ElmException {
      return null;
    }
    return null;
  }

  final rpmB = await pid('010C', 2);
  final spdB = await pid('010D', 1);
  final volts = await s.readVoltage();
  var sti = '';
  try {
    sti = (await s.send('STI', checkErrors: false, timeout: const Duration(seconds: 1))).join(' ');
  } on ElmException {
    sti = '';
  }
  return ServiceConditions(
    rpm: rpmB == null ? null : ((rpmB[0] << 8) | rpmB[1]) / 4,
    kmh: spdB?.first.toDouble(),
    volts: volts,
    isStn: sti.toUpperCase().contains('STN'),
    at: DateTime.now(),
  );
}

class ServiceStep {
  const ServiceStep(this.say, this.request, this.expect, {this.show, this.timeoutMs = 4000, this.kind = ''});

  /// session, read, write or security (from a capture import); empty for hand-written steps.
  final String kind;

  /// True when the request is a pure read (by its service id, whatever [kind] says).
  bool get isRead => request.length >= 2 && readOnlyServices.contains(int.parse(request.substring(0, 2), radix: 16));

  /// Human description shown in the log.
  final String say;

  /// Hex request, e.g. "1003", "2E22030000".
  final String request;

  /// Hex prefix the positive response must start with, e.g. "5003", "6E2203".
  final String expect;

  /// Optional readback rendering: "ascii", "hex" or "u16".
  final String? show;
  final int timeoutMs;

  factory ServiceStep.fromJson(Map<String, dynamic> j) => ServiceStep(
        (j['say'] ?? '') as String,
        ((j['req'] ?? '') as String).replaceAll(' ', '').toUpperCase(),
        ((j['expect'] ?? '') as String).replaceAll(' ', '').toUpperCase(),
        show: j['show'] as String?,
        timeoutMs: ((j['timeout_ms'] as num?) ?? 4000).toInt(),
        kind: (j['kind'] ?? '') as String,
      );
}

/// Service ids that only read: 0x22 read data, 0x19 read fault memory, and the KWP2000 reads 0x1A / 0x21.
const readOnlyServices = {0x22, 0x19, 0x1A, 0x21};

/// One request and its responses exactly as recorded by another tool.
class CapturedExchange {
  const CapturedExchange(this.request, this.responses);
  final String request;
  final List<String> responses;

  /// The last response that is not "response pending".
  String? get finalResponse {
    for (final r in responses.reversed) {
      if (!(r.length >= 6 && r.startsWith('7F') && r.substring(4, 6) == '78')) return r;
    }
    return null;
  }
}

class ServiceFunction {
  const ServiceFunction({
    required this.id,
    required this.slot,
    required this.title,
    required this.module,
    required this.steps,
    this.description = '',
    this.warning = '',
    this.requires = const ServiceRequirements(),
    this.verified = false,
    this.source = '',
    this.models = const [],
    this.blocked = '',
    this.captured = const [],
  });

  final String id;

  /// Why this draft can never be verified as recorded (e.g. it needs security access).
  final String blocked;

  /// What the original tool sent and received, for [replayReads].
  final List<CapturedExchange> captured;

  bool get isDraft => !verified;

  /// Which catalogue entry this implements ([serviceSlots]).
  final String slot;
  final String title;
  final UdsModule module;
  final List<ServiceStep> steps;
  final String description;
  final String warning;
  final ServiceRequirements requires;

  /// Only verified procedures may run on a real car.
  final bool verified;

  /// Provenance, e.g. "demo", "carapp:…", "manual:<file> p.<page>".
  final String source;

  /// VIN model codes (chars 7–8) this applies to; empty = any car the pack covers.
  final List<String> models;

  bool get isDemo => source == 'demo';

  bool appliesToVin(String? vin) =>
      models.isEmpty || (vin != null && vin.length >= 8 && models.contains(vin.substring(6, 8).toUpperCase()));

  factory ServiceFunction.fromJson(Map<String, dynamic> j) {
    final m = (j['module'] as Map<String, dynamic>?) ?? const {};
    return ServiceFunction(
      id: (j['id'] ?? '') as String,
      slot: (j['slot'] ?? j['id'] ?? '') as String,
      title: (j['title'] ?? '') as String,
      module: UdsModule(
        (m['address'] ?? '') as String,
        (m['name'] ?? '') as String,
        int.parse((m['tx'] ?? '0') as String, radix: 16),
        int.parse((m['rx'] ?? '0') as String, radix: 16),
      ),
      steps: [for (final s in (j['steps'] as List? ?? const [])) ServiceStep.fromJson(s as Map<String, dynamic>)],
      description: (j['description'] ?? '') as String,
      warning: (j['warning'] ?? '') as String,
      requires: ServiceRequirements.fromJson(j['requires'] as Map<String, dynamic>?),
      verified: (j['verified'] as bool?) ?? false,
      source: (j['source'] ?? '') as String,
      models: [for (final x in (j['models'] as List? ?? const [])) '$x'.toUpperCase()],
      blocked: (j['blocked'] ?? '') as String,
      captured: [
        for (final c in (j['captured'] as List? ?? const []))
          if (c is Map<String, dynamic>)
            CapturedExchange(((c['req'] ?? '') as String).toUpperCase(),
                [for (final r in (c['resp'] as List? ?? const [])) '$r'.toUpperCase()])
      ],
    );
  }
}

/// Human instructions for a slot taken from workshop manuals (no bus traffic):
/// what to do before/after, cautions, and where it came from.
class ServiceGuide {
  const ServiceGuide({
    required this.slot,
    required this.title,
    this.steps = const [],
    this.cautions = const [],
    this.source = '',
    this.models = const [],
  });
  final String slot;
  final String title;
  final List<String> steps;
  final List<String> cautions;
  final String source;

  /// VIN model codes (chars 7–8) the manual was written for; empty = any car the pack covers.
  /// The CC manuals' notes carry `["AN"]`, so they never show on another model.
  final List<String> models;

  bool appliesToVin(String? vin) =>
      models.isEmpty || (vin != null && vin.length >= 8 && models.contains(vin.substring(6, 8).toUpperCase()));

  factory ServiceGuide.fromJson(Map<String, dynamic> j) => ServiceGuide(
        slot: (j['slot'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        steps: [for (final s in (j['steps'] as List? ?? const [])) '$s'],
        cautions: [for (final s in (j['cautions'] as List? ?? const [])) '$s'],
        source: (j['source'] ?? '') as String,
        models: [for (final x in (j['models'] as List? ?? const [])) '$x'.toUpperCase()],
      );
}

class ServiceSlot {
  const ServiceSlot(this.slot, this.group, this.title, this.blurb, this.icon);
  final String slot;
  final String group;
  final String title;
  final String blurb;

  /// Hint for the UI: oil, inspection, brake_open, brake_close, battery, throttle.
  final String icon;
}

/// The service screen's fixed catalogue, in display order.
const serviceSlots = <ServiceSlot>[
  ServiceSlot('oil_reset', 'Maintenance', 'Oil service reset', 'Reset the oil-change reminder in the instrument cluster.', 'oil'),
  ServiceSlot('inspection_reset', 'Maintenance', 'Inspection reset', 'Reset the inspection-due reminder.', 'inspection'),
  ServiceSlot('epb_open', 'Electronic parking brake', 'Retract for pad change',
      'Wind the rear calliper pistons back (service mode) so the pads can be replaced.', 'brake_open'),
  ServiceSlot('epb_close', 'Electronic parking brake', 'Close — normal operation',
      'Leave service mode, re-seat the pads and restore normal parking-brake operation.', 'brake_close'),
  ServiceSlot('battery_register', 'Battery', 'Battery registration',
      'Tell the energy management a new battery was fitted (type and capacity).', 'battery'),
  ServiceSlot('throttle_adapt', 'Engine', 'Throttle body adaptation', 'Re-learn the throttle end stops after cleaning or replacement.', 'throttle'),
];

String nrcText(int nrc) => switch (nrc) {
      0x10 => 'General reject',
      0x11 => 'Service not supported',
      0x12 => 'Sub-function not supported',
      0x13 => 'Incorrect message length',
      0x14 => 'Response too long',
      0x21 => 'Busy — repeat request',
      0x22 => 'Conditions not correct (engine running, wrong state …)',
      0x24 => 'Request sequence error',
      0x31 => 'Request out of range (unsupported value or identifier)',
      0x33 => 'Security access denied',
      0x35 => 'Invalid key',
      0x36 => 'Exceeded number of attempts',
      0x37 => 'Required time delay not expired',
      0x72 => 'General programming failure',
      0x78 => 'Response pending (module still working)',
      0x7E => 'Sub-function not supported in the active session',
      0x7F => 'Service not supported in the active session',
      _ => 'Negative response 0x${nrc.toRadixString(16).padLeft(2, '0').toUpperCase()}',
    };

enum ServiceLogKind { info, step, ok, fail }

class ServiceLogLine {
  ServiceLogLine(this.kind, this.text);
  final ServiceLogKind kind;
  final String text;
}

class ServiceRun {
  ServiceRun(this.success, this.log, this.conditions, this.gates);
  final bool success;
  final List<ServiceLogLine> log;
  final ServiceConditions conditions;
  final List<GateCheck> gates;

  /// True when the gates refused the run before anything was written.
  bool get blocked => !gatesPass(gates);
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join();

/// Why [f] may not run on this session, or null if it may.
String? serviceRefusal(ElmSession s, ServiceFunction f) {
  final demoCar = s.transport.kind == TransportKind.demo;
  if (f.isDemo && !demoCar) return 'Demo procedures only run against the demo car.';
  if (!f.isDemo && demoCar) return 'Pack procedures are for real cars — the demo car only runs demo procedures.';
  if (!f.verified) return 'This procedure is not marked verified in its data pack.';
  if (f.steps.isEmpty) return 'This procedure has no steps.';
  if (s.protocol.isCan && s.protocol.is29Bit) return 'Service functions need an 11-bit CAN car.';
  if (!s.protocol.isCan) return 'Service functions need a CAN car (this one uses ${s.protocol.description}).';
  return null;
}

/// Execute [f]. Checks the gates first (fresh readings), then runs each step
/// and stops at the first unexpected answer. Always returns the module to the
/// default session and restores OBD addressing.
Future<ServiceRun> runServiceFunction(ElmSession s, ServiceFunction f,
    {void Function(ServiceLogLine line)? onLog}) async {
  final log = <ServiceLogLine>[];
  void say(ServiceLogKind k, String l) {
    final line = ServiceLogLine(k, l);
    log.add(line);
    onLog?.call(line);
  }

  final refusal = serviceRefusal(s, f);
  if (refusal != null) throw StateError(refusal);

  _log.info('run ${f.slot} on ${f.module.address} ${f.module.name}');
  final cond = await readServiceConditions(s);
  final gates = checkGates(f.requires, cond);
  for (final g in gates) {
    _log.info('gate ${g.label}: ${g.detail} ${g.ok == true ? 'ok' : 'FAIL'}');
  }
  if (gatesPass(gates)) {
    say(ServiceLogKind.info, 'Conditions OK — ${[
      if (cond.volts != null) '${cond.volts!.toStringAsFixed(1)} V',
      if (cond.rpm != null) '${cond.rpm!.round()} rpm',
      if (cond.kmh != null) '${cond.kmh!.round()} km/h',
    ].join(', ')}');
  } else {
    for (final g in gates.where((g) => g.ok != true)) {
      say(ServiceLogKind.fail, '${g.label}: ${g.detail}');
    }
    say(ServiceLogKind.fail, 'Not started — conditions not met. Nothing was sent to the car.');
    _log.info('end blocked');
    return ServiceRun(false, log, cond, gates);
  }

  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  var ok = true;
  try {
    await at('ATFCSD300000');
    await at('ATFCSM1');
    await at('ATSH${f.module.txHex}');
    await at('ATCRA${f.module.rxHex}');
    await at('ATFCSH${f.module.txHex}');
    say(ServiceLogKind.info, 'Talking to ${f.module.address} ${f.module.name} (${f.module.txHex} → ${f.module.rxHex})');
    var stepNo = 0;
    for (final step in f.steps) {
      stepNo++;
      say(ServiceLogKind.step, step.say);
      List<ObdMessage> msgs;
      try {
        msgs = await s.request(step.request, timeout: Duration(milliseconds: step.timeoutMs));
      } on ElmException catch (e) {
        say(ServiceLogKind.fail, 'No answer from the module (${e.kind.name}).');
        _log.info('step $stepNo stopped: no answer (${e.kind.name})');
        ok = false;
        break;
      }
      final hexes = [for (final m in msgs) _hex(m.data)];
      final hit = hexes.indexWhere((h) => h.startsWith(step.expect));
      _log.fine('step $stepNo request ${step.request} expected ${step.expect} got ${hexes.join('|')}');
      if (hit >= 0) {
        final data = msgs[hit].data;
        final skip = step.expect.length ~/ 2;
        final body = data.length > skip ? data.sublist(skip) : <int>[];
        final shown = switch (step.show) {
          'ascii' => String.fromCharCodes(body.where((b) => b >= 0x20 && b < 0x7F)).trim(),
          'u16' => body.length >= 2 ? '${(body[0] << 8) | body[1]}' : _hex(body),
          'hex' => _hex(body),
          _ => '',
        };
        say(ServiceLogKind.ok, shown.isEmpty ? 'OK' : 'OK — $shown');
        _log.info('step $stepNo ok');
        continue;
      }
      final negs = [for (final m in msgs) if (m.data.length >= 3 && m.data[0] == 0x7F) m.data[2]];
      final hard = negs.where((n) => n != 0x78).toList();
      if (hard.isNotEmpty) {
        say(ServiceLogKind.fail, 'Refused: ${nrcText(hard.first)}');
        _log.info('step $stepNo stopped: refused ${nrcText(hard.first)}');
      } else if (negs.isNotEmpty) {
        say(ServiceLogKind.fail, 'Module still busy and no final answer arrived. Check the result before trying again.');
        _log.info('step $stepNo stopped: module busy, no final answer');
      } else {
        say(ServiceLogKind.fail, 'Unexpected answer: ${hexes.join(' | ')}');
        _log.info('step $stepNo stopped: unexpected answer');
      }
      ok = false;
      break;
    }
  } finally {
    try {
      await s.request('1001', timeout: const Duration(seconds: 2));
    } catch (_) {}
    await at('ATSH7DF');
    await at('ATCRA');
    await at('ATFCSM0');
    await at('ATAR');
  }
  say(ok ? ServiceLogKind.ok : ServiceLogKind.fail,
      ok ? 'Finished successfully.' : 'Stopped. Nothing further was sent.');
  _log.info('end ${ok ? 'ok' : 'stopped'}');
  return ServiceRun(ok, log, cond, gates);
}

enum ReplayVerdict { same, differs, refused, noAnswer, notCaptured }

class ReplayResult {
  ReplayResult(this.step, this.verdict, {this.captured, this.live});
  final ServiceStep step;
  final ReplayVerdict verdict;
  final String? captured;
  final String? live;
}

/// Send ONLY the read steps of [f] (0x22 / 0x19 / 0x1A / 0x21, checked by service id) and compare each
/// answer with what the original tool received. Changes nothing on the car, so no gates apply; the
/// diagnostic session is not changed either, so a read that needs the extended session shows as refused.
Future<List<ReplayResult>> replayReads(ElmSession s, ServiceFunction f, {void Function(ReplayResult r)? onResult}) async {
  final out = <ReplayResult>[];
  final reads = [for (final st in f.steps) if (st.isRead) st];
  if (reads.isEmpty) return out;
  Future<void> at(String c) => s.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  try {
    await at('ATFCSD300000');
    await at('ATFCSM1');
    await at('ATSH${f.module.txHex}');
    await at('ATCRA${f.module.rxHex}');
    await at('ATFCSH${f.module.txHex}');
    for (final st in reads) {
      final cap = f.captured.where((c) => c.request == st.request).map((c) => c.finalResponse).firstOrNull;
      String? live;
      ReplayVerdict v;
      try {
        final msgs = await s.request(st.request, timeout: Duration(milliseconds: st.timeoutMs));
        final hexes = [for (final m in msgs) _hex(m.data)];
        live = hexes.where((h) => !(h.startsWith('7F') && h.length >= 6 && h.substring(4, 6) == '78')).lastOrNull;
        if (live == null) {
          v = ReplayVerdict.noAnswer;
        } else if (live.startsWith('7F')) {
          v = ReplayVerdict.refused;
        } else if (cap == null) {
          v = ReplayVerdict.notCaptured;
        } else {
          v = live == cap ? ReplayVerdict.same : ReplayVerdict.differs;
        }
      } on ElmException {
        v = ReplayVerdict.noAnswer;
      }
      final r = ReplayResult(st, v, captured: cap, live: live);
      out.add(r);
      onResult?.call(r);
    }
  } finally {
    await at('ATSH7DF');
    await at('ATCRA');
    await at('ATFCSM0');
    await at('ATAR');
  }
  return out;
}

/// Procedures that only work against Revline's demo car (its simulated
/// modules), so the screen and the safety flow can be tried without a car.
/// The identifiers are the demo emulator's own — not real VW values.
final demoServiceFunctions = <ServiceFunction>[
  for (final j in const <Map<String, dynamic>>[
    {
      'id': 'demo_oil', 'slot': 'oil_reset', 'title': 'Oil service reset',
      'module': {'address': '17', 'name': 'Instrument cluster', 'tx': '714', 'rx': '77E'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Reset oil service reminder', 'req': '2E22030000', 'expect': '6E2203'},
        {'say': 'Read back distance to next oil service (km)', 'req': '222203', 'expect': '622203', 'show': 'u16'},
      ],
    },
    {
      'id': 'demo_insp', 'slot': 'inspection_reset', 'title': 'Inspection reset',
      'module': {'address': '17', 'name': 'Instrument cluster', 'tx': '714', 'rx': '77E'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Reset inspection reminder', 'req': '2E22040000', 'expect': '6E2204'},
        {'say': 'Read back distance to next inspection (km)', 'req': '222204', 'expect': '622204', 'show': 'u16'},
      ],
    },
    {
      'id': 'demo_epb_open', 'slot': 'epb_open', 'title': 'Retract for pad change',
      'warning': 'Chock the wheels — the parking brake will be released. Keep hands clear of the callipers while the motors run.',
      'module': {'address': '53', 'name': 'Parking brake', 'tx': '752', 'rx': '7BC'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Start "open for pad change" routine', 'req': '31010320', 'expect': '71010320', 'timeout_ms': 9000},
        {'say': 'Read routine result', 'req': '31030320', 'expect': '71030320', 'show': 'hex'},
      ],
    },
    {
      'id': 'demo_epb_close', 'slot': 'epb_close', 'title': 'Close — normal operation',
      'warning': 'Only run with the pads fitted and both callipers fully assembled.',
      'module': {'address': '53', 'name': 'Parking brake', 'tx': '752', 'rx': '7BC'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Start "close after pad change" routine', 'req': '31010321', 'expect': '71010321', 'timeout_ms': 9000},
        {'say': 'Read routine result', 'req': '31030321', 'expect': '71030321', 'show': 'hex'},
      ],
    },
    {
      'id': 'demo_battery', 'slot': 'battery_register', 'title': 'Battery registration',
      'module': {'address': '19', 'name': 'Diagnostic gateway', 'tx': '710', 'rx': '77A'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Register new battery: AGM, 70 Ah', 'req': '2E04F2014600', 'expect': '6E04F2'},
        {'say': 'Read back battery data', 'req': '2204F2', 'expect': '6204F2', 'show': 'hex'},
      ],
    },
    {
      'id': 'demo_throttle', 'slot': 'throttle_adapt', 'title': 'Throttle body adaptation',
      'module': {'address': '01', 'name': 'Engine electronics', 'tx': '7E0', 'rx': '7E8'},
      'steps': [
        {'say': 'Open extended diagnostic session', 'req': '1003', 'expect': '5003'},
        {'say': 'Start throttle adaptation', 'req': '31010060', 'expect': '71010060', 'timeout_ms': 9000},
        {'say': 'Read adaptation result', 'req': '31030060', 'expect': '71030060', 'show': 'hex'},
      ],
    },
  ])
    ServiceFunction.fromJson({
      ...j,
      'source': 'demo',
      'verified': true,
      'requires': {'engine_off': true, 'stationary': true, 'min_volts': 12.0},
    }),
];
