/// Pure-Dart models shared by the desktop Vehicle Simulator, its LAN TCP
/// endpoint and headless CI tests. Everything here is synthetic data and must
/// never be treated as hardware-verified vehicle evidence.
library;

import 'dart:convert';

import '../handshake/connection_stages.dart';

int _asInt(Object? value, String field, {int? fallback}) {
  if (value == null && fallback != null) return fallback;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) {
    final text = value.trim();
    final parsed = text.toLowerCase().startsWith('0x')
        ? int.tryParse(text.substring(2), radix: 16)
        : int.tryParse(text);
    if (parsed != null) return parsed;
  }
  throw FormatException('Expected integer for $field, got $value');
}

double _asDouble(Object? value, String field, {double? fallback}) {
  if (value == null && fallback != null) return fallback;
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed != null) return parsed;
  }
  throw FormatException('Expected number for $field, got $value');
}

Map<String, dynamic> _asMap(Object? value, String field) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return {for (final e in value.entries) '${e.key}': e.value};
  }
  throw FormatException('Expected object for $field');
}

List<dynamic> _asList(Object? value, String field) {
  if (value is List) return value;
  throw FormatException('Expected array for $field');
}

bool _asBool(Object? value, String field, {bool fallback = false}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is String) {
    if (value.toLowerCase() == 'true') return true;
    if (value.toLowerCase() == 'false') return false;
  }
  throw FormatException('Expected boolean for $field, got $value');
}

String _asString(Object? value, String field, {String fallback = ''}) {
  if (value == null) return fallback;
  if (value is String) return value;
  if (value is num || value is bool) return '$value';
  throw FormatException('Expected string for $field, got $value');
}

int _pidFromKey(Object? key) {
  final text = '$key'.trim();
  final parsed = text.toLowerCase().startsWith('0x')
      ? int.tryParse(text.substring(2), radix: 16)
      : int.tryParse(text);
  if (parsed == null || parsed < 0 || parsed > 0xFFFF) {
    throw FormatException('Invalid PID key: $key');
  }
  return parsed;
}

String normalizeDtc(String code) {
  final c = code.trim().toUpperCase();
  if (!RegExp(r'^[PCBU][0-9A-F]{4}$').hasMatch(c)) {
    throw FormatException('Invalid DTC "$code" (expected P/C/B/U plus four hex digits)');
  }
  return c;
}

List<String> normalizeDtcs(Iterable<Object?> codes) {
  final out = <String>[];
  for (final raw in codes) {
    final text = _asString(raw, 'DTC').trim();
    if (text.isEmpty) continue;
    final code = normalizeDtc(text);
    if (!out.contains(code)) out.add(code);
  }
  return out;
}

/// Scripted failure that the synthetic ELM emulator can inject.
enum SimFaultKind { timeout, malformed, noData, disconnect, unsupportedCommand, multiFrame }

extension SimFaultKindX on SimFaultKind {
  String get label => switch (this) {
        SimFaultKind.timeout => 'Timeout (no reply)',
        SimFaultKind.malformed => 'Malformed data',
        SimFaultKind.noData => 'NO DATA',
        SimFaultKind.disconnect => 'Disconnect link',
        SimFaultKind.unsupportedCommand => 'Unsupported command (?)',
        SimFaultKind.multiFrame => 'Multi-frame reply',
      };

  String get description => switch (this) {
        SimFaultKind.timeout => 'No bytes and no prompt; the client times out.',
        SimFaultKind.malformed => 'Returns invalid or incomplete data.',
        SimFaultKind.noData => 'Returns a normal ELM NO DATA reply.',
        SimFaultKind.disconnect => 'Closes the simulated link after the command.',
        SimFaultKind.unsupportedCommand => 'Returns ? for the matched command.',
        SimFaultKind.multiFrame => 'Returns an ISO-TP multi-frame payload.',
      };
}

class SimFault {
  SimFault({
    String? id,
    required this.kind,
    this.commandPattern = '*',
    this.enabled = true,
    this.remaining = 0,
    this.payload = '',
  }) : id = (id == null || id.trim().isEmpty)
            ? 'fault-${DateTime.now().microsecondsSinceEpoch}-${kind.name}'
            : id;

  String id;
  SimFaultKind kind;
  String commandPattern;
  bool enabled;

  /// 0 = unlimited; otherwise decremented after each triggered command.
  int remaining;
  String payload;

  bool matches(String command) {
    final pattern = commandPattern.trim().isEmpty ? '*' : commandPattern.trim().toUpperCase().replaceAll(' ', '');
    final cmd = command.trim().toUpperCase().replaceAll(' ', '');
    final regex = '^${pattern.split('*').map(RegExp.escape).join('.*')}\$';
    return RegExp(regex).hasMatch(cmd);
  }

  bool consumeIfTriggered(String command) {
    if (!enabled || !matches(command)) return false;
    if (remaining > 0) {
      remaining--;
      if (remaining == 0) enabled = false;
    }
    return true;
  }

  SimFault copyWith({String? id, SimFaultKind? kind, String? commandPattern, bool? enabled, int? remaining, String? payload}) =>
      SimFault(
        id: id ?? this.id,
        kind: kind ?? this.kind,
        commandPattern: commandPattern ?? this.commandPattern,
        enabled: enabled ?? this.enabled,
        remaining: remaining ?? this.remaining,
        payload: payload ?? this.payload,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind.name,
        'commandPattern': commandPattern,
        'enabled': enabled,
        'remaining': remaining,
        'payload': payload,
      };

  factory SimFault.fromJson(Map<String, dynamic> json) {
    final kindName = _asString(json['kind'], 'fault.kind');
    final kind = SimFaultKind.values.asNameMap()[kindName];
    if (kind == null) throw FormatException('Unknown fault kind "$kindName"');
    return SimFault(
      id: _asString(json['id'], 'fault.id'),
      kind: kind,
      commandPattern: _asString(json['commandPattern'], 'fault.commandPattern', fallback: '*'),
      enabled: _asBool(json['enabled'], 'fault.enabled', fallback: true),
      remaining: _asInt(json['remaining'], 'fault.remaining', fallback: 0),
      payload: _asString(json['payload'], 'fault.payload'),
    );
  }
}

class SimEcuModule {
  SimEcuModule({
    required this.id,
    required this.name,
    required this.requestId,
    required this.responseId,
    this.enabled = true,
    Iterable<int> supportedPids = const [],
  }) : supportedPids = ({...supportedPids}.toList()..sort());

  String id;
  String name;

  /// 11-bit CAN request/response ids, e.g. 7E0 / 7E8 (synthetic addresses).
  String requestId;
  String responseId;
  bool enabled;
  List<int> supportedPids;

  SimEcuModule copyWith({
    String? id,
    String? name,
    String? requestId,
    String? responseId,
    bool? enabled,
    Iterable<int>? supportedPids,
  }) =>
      SimEcuModule(
        id: id ?? this.id,
        name: name ?? this.name,
        requestId: requestId ?? this.requestId,
        responseId: responseId ?? this.responseId,
        enabled: enabled ?? this.enabled,
        supportedPids: supportedPids ?? this.supportedPids,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'requestId': requestId,
        'responseId': responseId,
        'enabled': enabled,
        'supportedPids': supportedPids,
      };

  factory SimEcuModule.fromJson(Map<String, dynamic> json) => SimEcuModule(
        id: _asString(json['id'], 'module.id'),
        name: _asString(json['name'], 'module.name'),
        requestId: _asString(json['requestId'], 'module.requestId', fallback: '7E0'),
        responseId: _asString(json['responseId'], 'module.responseId', fallback: '7E8'),
        enabled: _asBool(json['enabled'], 'module.enabled', fallback: true),
        supportedPids: [
          for (final p in _asList(json['supportedPids'] ?? const [], 'module.supportedPids'))
            _asInt(p, 'module.supportedPids'),
        ],
      );
}

/// One editable synthetic vehicle profile.
class SimVehicleProfile {
  SimVehicleProfile({
    required this.id,
    required this.name,
    required this.description,
    required this.vin,
    required this.calId,
    required this.ecuName,
    required this.modules,
    required Map<int, double> sensors,
    required List<String> storedDtcs,
    required List<String> pendingDtcs,
    required List<String> permanentDtcs,
    required Map<int, double> freezeFrame,
    this.synthetic = true,
    this.hardwareVerified = false,
  })  : sensors = Map<int, double>.of(sensors),
        storedDtcs = List<String>.of(storedDtcs),
        pendingDtcs = List<String>.of(pendingDtcs),
        permanentDtcs = List<String>.of(permanentDtcs),
        freezeFrame = Map<int, double>.of(freezeFrame);

  String id;
  String name;
  String description;
  String vin;
  String calId;
  String ecuName;

  /// Always true for shipped/imported simulator profiles. This workspace is
  /// never evidence of real-vehicle validation.
  bool synthetic;

  /// Always false in the simulator; kept in the model so exported scenarios
  /// state the limitation explicitly. Imports are forced to false.
  bool hardwareVerified;

  List<SimEcuModule> modules;
  Map<int, double> sensors;
  List<String> storedDtcs;
  List<String> pendingDtcs;
  List<String> permanentDtcs;
  Map<int, double> freezeFrame;

  factory SimVehicleProfile.syntheticVwCc() => SimVehicleProfile(
        id: 'vw-cc-2014-synthetic',
        name: '2014 VW CC 2.0T',
        description: 'Synthetic demo profile — not hardware-verified. Safe for simulator/CI use only.',
        vin: 'WVWZZZ1KZEW000001',
        calId: '06J906027DN 8270',
        ecuName: 'ECM - Engine Control (SIMULATED)',
        modules: [
          SimEcuModule(
            id: 'ecm',
            name: 'Engine control (ECM)',
            requestId: '7E0',
            responseId: '7E8',
            enabled: true,
            supportedPids: const [
              0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E,
              0x0F, 0x10, 0x11, 0x13, 0x1C, 0x1F, 0x2F, 0x33, 0x3C, 0x42,
              0x46, 0x51, 0x5C, 0x60, 0x62, 0xA6,
            ],
          ),
          SimEcuModule(
            id: 'tcm',
            name: 'Transmission (TCM)',
            requestId: '7E1',
            responseId: '7E9',
            enabled: true,
            supportedPids: const [0x05, 0x0C, 0x0D, 0x11],
          ),
          SimEcuModule(
            id: 'abs',
            name: 'ABS / ESP (available, disabled by default)',
            requestId: '713',
            responseId: '77D',
            enabled: false,
            supportedPids: const [0x0C, 0x0D, 0x11],
          ),
          SimEcuModule(
            id: 'bcm',
            name: 'Body control (available, disabled by default)',
            requestId: '714',
            responseId: '77E',
            enabled: false,
            supportedPids: const [0x0C, 0x0D, 0x46],
          ),
        ],
        sensors: const {
          0x04: 24,
          0x05: 88,
          0x06: 0,
          0x07: 2.3,
          0x0B: 35,
          0x0C: 820,
          0x0D: 0,
          0x0E: 8,
          0x0F: 24,
          0x10: 4.2,
          0x11: 14,
          0x13: 3,
          0x1C: 7,
          0x1F: 120,
          0x2F: 62,
          0x33: 101,
          0x3C: 390,
          0x42: 13.9,
          0x46: 22,
          0x51: 1,
          0x5C: 90,
          0x60: 20,
          0x62: 10,
          0xA6: 192015,
        },
        storedDtcs: const ['P0171', 'P0420'],
        pendingDtcs: const ['P0301'],
        permanentDtcs: const [],
        freezeFrame: const {0x0C: 780, 0x0D: 0, 0x05: 86, 0x04: 22, 0x0F: 23, 0x11: 13},
      );

  Iterable<SimEcuModule> get enabledModules => modules.where((m) => m.enabled);

  /// Union of supported PIDs across enabled ECU modules.
  Set<int> get supportedPids => {
        for (final m in enabledModules) ...m.supportedPids,
      };

  SimVehicleProfile copyWith({
    String? id,
    String? name,
    String? description,
    String? vin,
    String? calId,
    String? ecuName,
    bool? synthetic,
    bool? hardwareVerified,
    List<SimEcuModule>? modules,
    Map<int, double>? sensors,
    List<String>? storedDtcs,
    List<String>? pendingDtcs,
    List<String>? permanentDtcs,
    Map<int, double>? freezeFrame,
  }) =>
      SimVehicleProfile(
        id: id ?? this.id,
        name: name ?? this.name,
        description: description ?? this.description,
        vin: vin ?? this.vin,
        calId: calId ?? this.calId,
        ecuName: ecuName ?? this.ecuName,
        modules: modules ?? this.modules,
        sensors: sensors ?? this.sensors,
        storedDtcs: storedDtcs ?? this.storedDtcs,
        pendingDtcs: pendingDtcs ?? this.pendingDtcs,
        permanentDtcs: permanentDtcs ?? this.permanentDtcs,
        freezeFrame: freezeFrame ?? this.freezeFrame,
        synthetic: synthetic ?? this.synthetic,
        hardwareVerified: false,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'vin': vin,
        'calId': calId,
        'ecuName': ecuName,
        'synthetic': synthetic,
        'hardwareVerified': false,
        'modules': [for (final m in modules) m.toJson()],
        'sensors': {for (final e in sensors.entries) '${e.key}': e.value},
        'storedDtcs': storedDtcs,
        'pendingDtcs': pendingDtcs,
        'permanentDtcs': permanentDtcs,
        'freezeFrame': {for (final e in freezeFrame.entries) '${e.key}': e.value},
      };

  factory SimVehicleProfile.fromJson(Map<String, dynamic> json) {
    final sensors = <int, double>{};
    final rawSensors = json['sensors'] == null ? <String, dynamic>{} : _asMap(json['sensors'], 'profile.sensors');
    for (final e in rawSensors.entries) {
      sensors[_pidFromKey(e.key)] = _asDouble(e.value, 'profile.sensors[${e.key}]');
    }
    final freeze = <int, double>{};
    final rawFreeze = json['freezeFrame'] == null ? <String, dynamic>{} : _asMap(json['freezeFrame'], 'profile.freezeFrame');
    for (final e in rawFreeze.entries) {
      freeze[_pidFromKey(e.key)] = _asDouble(e.value, 'profile.freezeFrame[${e.key}]');
    }
    return SimVehicleProfile(
      id: _asString(json['id'], 'profile.id', fallback: 'synthetic-profile'),
      name: _asString(json['name'], 'profile.name', fallback: 'Synthetic vehicle'),
      description: _asString(json['description'], 'profile.description',
          fallback: 'Synthetic profile — not hardware-verified.'),
      vin: _asString(json['vin'], 'profile.vin', fallback: 'WVWZZZ1KZEW000001'),
      calId: _asString(json['calId'], 'profile.calId', fallback: 'SIM-CAL-0001'),
      ecuName: _asString(json['ecuName'], 'profile.ecuName', fallback: 'ECM - Engine Control (SIMULATED)'),
      modules: [
        for (final raw in _asList(json['modules'] ?? const [], 'profile.modules'))
          SimEcuModule.fromJson(_asMap(raw, 'profile.modules[]')),
      ],
      sensors: sensors,
      storedDtcs: normalizeDtcs(_asList(json['storedDtcs'] ?? const [], 'profile.storedDtcs')),
      pendingDtcs: normalizeDtcs(_asList(json['pendingDtcs'] ?? const [], 'profile.pendingDtcs')),
      permanentDtcs: normalizeDtcs(_asList(json['permanentDtcs'] ?? const [], 'profile.permanentDtcs')),
      freezeFrame: freeze,
      synthetic: _asBool(json['synthetic'], 'profile.synthetic', fallback: true),
      hardwareVerified: false,
    );
  }

  SimVehicleProfile deepCopy() => SimVehicleProfile.fromJson(
        jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>,
      );
}

class SimScenarioStep {
  SimScenarioStep({
    required this.name,
    required this.command,
    this.expectContains = '',
    this.expectNoResponse = false,
  });

  String name;
  String command;
  String expectContains;
  bool expectNoResponse;

  Map<String, Object?> toJson() => {
        'name': name,
        'command': command,
        'expectContains': expectContains,
        'expectNoResponse': expectNoResponse,
      };

  factory SimScenarioStep.fromJson(Map<String, dynamic> json) => SimScenarioStep(
        name: _asString(json['name'], 'step.name'),
        command: _asString(json['command'], 'step.command'),
        expectContains: _asString(json['expectContains'], 'step.expectContains'),
        expectNoResponse: _asBool(json['expectNoResponse'], 'step.expectNoResponse'),
      );
}

/// Portable scenario document for import/export and deterministic CI runs.
class SimScenario {
  SimScenario({
    required this.name,
    this.description = 'Synthetic simulator scenario — not hardware-verified.',
    required this.seed,
    required this.profile,
    required this.ignitionOn,
    required this.batteryVoltage,
    required List<SimFault> faults,
    required List<SimScenarioStep> steps,
  })  : faults = List<SimFault>.of(faults),
        steps = List<SimScenarioStep>.of(steps);

  String name;
  String description;
  int seed;
  SimVehicleProfile profile;
  bool ignitionOn;
  double batteryVoltage;
  List<SimFault> faults;
  List<SimScenarioStep> steps;

  static const schemaVersion = 1;

  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'synthetic': true,
        'hardwareVerified': false,
        'name': name,
        'description': description,
        'seed': seed,
        'ignitionOn': ignitionOn,
        'batteryVoltage': batteryVoltage,
        'profile': profile.toJson(),
        'faults': [for (final f in faults) f.toJson()],
        'steps': [for (final s in steps) s.toJson()],
      };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory SimScenario.fromJson(Map<String, dynamic> json) {
    final version = _asInt(json['schemaVersion'], 'schemaVersion', fallback: schemaVersion);
    if (version != schemaVersion) {
      throw FormatException('Unsupported simulator scenario schemaVersion $version');
    }
    final stepsRaw = _asList(json['steps'] ?? const [], 'steps');
    return SimScenario(
      name: _asString(json['name'], 'name', fallback: 'Imported synthetic scenario'),
      description: _asString(json['description'], 'description',
          fallback: 'Synthetic simulator scenario — not hardware-verified.'),
      seed: _asInt(json['seed'], 'seed', fallback: 42),
      profile: SimVehicleProfile.fromJson(_asMap(json['profile'], 'profile')),
      ignitionOn: _asBool(json['ignitionOn'], 'ignitionOn', fallback: true),
      batteryVoltage: _asDouble(json['batteryVoltage'], 'batteryVoltage', fallback: 13.9),
      faults: [
        for (final raw in _asList(json['faults'] ?? const [], 'faults'))
          SimFault.fromJson(_asMap(raw, 'faults[]')),
      ],
      steps: [for (final raw in stepsRaw) SimScenarioStep.fromJson(_asMap(raw, 'steps[]'))],
    );
  }

  factory SimScenario.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    return SimScenario.fromJson(_asMap(decoded, 'scenario'));
  }
}

class SimTraceEntry {
  SimTraceEntry({
    required this.seq,
    required this.at,
    required this.direction,
    required this.text,
    required this.source,
    this.attemptId,
  });

  final int seq;
  final DateTime at;
  final String direction;
  final String text;
  final String source;
  final int? attemptId;

  Map<String, Object?> toJson() => {
        'seq': seq,
        'at': at.toUtc().toIso8601String(),
        'direction': direction,
        'text': text,
        'source': source,
        if (attemptId != null) 'attemptId': attemptId,
      };
}

class SimStageLogEntry {
  SimStageLogEntry({
    required this.at,
    required this.attemptId,
    required this.stageId,
    required this.status,
    required this.summary,
    this.error,
    this.recovery,
    this.evidence = const [],
  });

  final DateTime at;
  final int attemptId;
  final HandshakeStageId stageId;
  final HandshakeStageStatus status;
  final String summary;
  final String? error;
  final String? recovery;
  final List<HandshakeEvidenceLine> evidence;

  Map<String, Object?> toJson() => {
        'at': at.toUtc().toIso8601String(),
        'attemptId': attemptId,
        'stage': stageId.name,
        'status': status.name,
        'summary': summary,
        if (error != null) 'error': error,
        if (recovery != null) 'recovery': recovery,
        if (evidence.isNotEmpty) 'evidence': [for (final e in evidence) e.toString()],
      };
}

class SimTestResult {
  SimTestResult({
    required this.name,
    required this.command,
    required this.passed,
    required this.detail,
    required this.elapsedMs,
  });

  final String name;
  final String command;
  final bool passed;
  final String detail;
  final int elapsedMs;

  Map<String, Object?> toJson() => {
        'name': name,
        'command': command,
        'passed': passed,
        'detail': detail,
        'elapsedMs': elapsedMs,
      };
}

class SimScenarioRun {
  SimScenarioRun({
    required this.scenarioName,
    required this.seed,
    required this.profileName,
    required this.startedAt,
    required this.results,
  }) : passed = results.every((r) => r.passed);

  final String scenarioName;
  final int seed;
  final String profileName;
  final DateTime startedAt;
  final List<SimTestResult> results;
  final bool passed;

  int get passedCount => results.where((r) => r.passed).length;
  int get failedCount => results.length - passedCount;

  String get summary => '$passedCount/${results.length} checks passed · seed $seed';

  Map<String, Object?> toJson() => {
        'synthetic': true,
        'hardwareVerified': false,
        'scenario': scenarioName,
        'profile': profileName,
        'seed': seed,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'passed': passed,
        'passedCount': passedCount,
        'failedCount': failedCount,
        'results': [for (final r in results) r.toJson()],
      };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

class SimSessionHistoryEntry {
  SimSessionHistoryEntry({
    required this.id,
    required this.kind,
    required this.summary,
    required this.startedAt,
    required this.endedAt,
    required this.seed,
    required this.commands,
    this.attemptId,
    this.passed,
  });

  final String id;
  final String kind;
  final String summary;
  final DateTime startedAt;
  final DateTime endedAt;
  final int seed;
  final int commands;
  final int? attemptId;
  final bool? passed;

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'summary': summary,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'endedAt': endedAt.toUtc().toIso8601String(),
        'seed': seed,
        'commands': commands,
        if (attemptId != null) 'attemptId': attemptId,
        if (passed != null) 'passed': passed,
      };
}

/// Result of feeding one command to the synthetic ELM emulator.
class SimCommandResult {
  SimCommandResult(this.reply, {this.disconnect = false});

  /// Full text before the ELM `>` prompt, or null for a scripted timeout.
  final String? reply;
  final bool disconnect;
}
