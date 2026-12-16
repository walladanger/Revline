/// Deterministic vehicle simulator core shared by the desktop workspace,
/// in-process transport and LAN TCP ELM endpoint. Pure Dart and synthetic-only:
/// nothing here forwards to a physical vehicle or performs real ECU writes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../handshake/connection_stages.dart';
import '../obd_client.dart';
import '../transport.dart';
import 'simulator_models.dart';

bool isLoopbackSimBind(String host) {
  final h = host.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');
  return h == 'localhost' || h == '127.0.0.1' || h == '::1' || h.startsWith('127.');
}

bool isPrivateLanSimBind(String host) {
  final parts = host.trim().split('.');
  if (parts.length != 4) return false;
  final octets = [for (final p in parts) int.tryParse(p)];
  if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
  final a = octets[0]!, b = octets[1]!;
  return a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}

/// Null when [host] is safe for the simulator endpoint, otherwise the reason.
String? validateSimBindAddress(String host) {
  final h = host.trim();
  if (h.isEmpty) return 'Bind address is required (default 127.0.0.1).';
  if (isLoopbackSimBind(h) || isPrivateLanSimBind(h)) return null;
  return 'Only loopback (127.0.0.1) or a private LAN IPv4 address may be bound. '
      'Public/WAN or all-interface (0.0.0.0) binds are not allowed.';
}

bool simLanExposureWarning(String host) => !isLoopbackSimBind(host);

/// True when the address is a LAN bind that the UI must warn about.
bool isLoopbackSimAddress(String host) => isLoopbackSimBind(host);

/// Tiny deterministic helper for a profile's enabled ECU list.
String _hex2(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();

String _hex3(int v) => v.toRadixString(16).padLeft(3, '0').toUpperCase();

List<int> _hexBytes(String input) {
  final clean = input.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
  if (clean.length.isOdd) throw FormatException('Hex payload must have an even number of digits: $input');
  return [for (var i = 0; i < clean.length; i += 2) int.parse(clean.substring(i, i + 2), radix: 16)];
}

class _SimElmConfig {
  bool echo = true;
  bool linefeeds = false;
  bool spaces = true;
  bool headers = false;
  bool autoFormat = true;
  bool responses = true;
  bool variableDlc = false;
  bool flowControl = true;
  String txHeader = '7DF';
  int? filterId;
  int filterMask = 0x7FF;
  int protocol = 0;

  void reset() {
    echo = true;
    linefeeds = false;
    spaces = true;
    headers = false;
    autoFormat = true;
    responses = true;
    variableDlc = false;
    flowControl = true;
    txHeader = '7DF';
    filterId = null;
    filterMask = 0x7FF;
    protocol = 0;
  }
}

/// Runs one scenario, returning deterministic results with real elapsed times.
class VehicleSimulator {
  VehicleSimulator({SimVehicleProfile? profile, int seed = 42})
      : profiles = [profile?.deepCopy() ?? SimVehicleProfile.syntheticVwCc()],
        faults = [],
        traffic = [],
        stageLog = [],
        history = [],
        _seed = seed {
    profiles.first.hardwareVerified = false;
    profiles.first.synthetic = true;
    _rng = math.Random(seed);
    if (!profiles.first.sensors.containsKey(0x42)) profiles.first.sensors[0x42] = 13.9;
  }

  final List<SimVehicleProfile> profiles;
  final List<SimFault> faults;
  final List<SimTraceEntry> traffic;
  final List<SimStageLogEntry> stageLog;
  final List<SimSessionHistoryEntry> history;

  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;

  int selectedProfileIndex = 0;
  int _seed;
  int get seed => _seed;
  bool ignitionOn = true;
  double batteryVoltage = 13.9;
  late math.Random _rng;
  int commandCount = 0;
  int _traceSeq = 0;

  bool sessionActive = false;
  DateTime? sessionStartedAt;
  int _sessionStartCommands = 0;

  bool connectionRunning = false;
  int _connectionGeneration = 0;
  int _attemptSeq = 0;
  int? _currentTraceAttemptId;
  DateTime? _connectionStartedAt;
  int _connectionStartCommands = 0;
  ObdClient? _activeClient;
  HandshakeAttemptTracker? _handshakeTracker;
  HandshakeAttemptSnapshot? _lastConnectionSnapshot;
  SimScenarioRun? _lastScenarioRun;

  SimVehicleProfile get profile => profiles[selectedProfileIndex];
  List<SimVehicleProfile> get profileList => List.unmodifiable(profiles);
  Set<int> get supportedPids => profile.supportedPids;
  HandshakeAttemptSnapshot? get lastConnectionSnapshot => _handshakeTracker?.snapshot ?? _lastConnectionSnapshot;
  SimScenarioRun? get lastScenarioRun => _lastScenarioRun;

  _SimElmConfig _elm = _SimElmConfig();

  Map<String, String> get adapterState => {
        'Firmware': 'ELM327 v2.2 SIMULATOR',
        'Description': 'Revline Vehicle Simulator (synthetic)',
        'Protocol': 'ISO 15765-4 (CAN 11/500) · ATSP${_elm.protocol}',
        'Echo': _elm.echo ? 'ON' : 'OFF',
        'Headers': _elm.headers ? 'ON' : 'OFF',
        'Spaces': _elm.spaces ? 'ON' : 'OFF',
        'Linefeeds': _elm.linefeeds ? 'ON' : 'OFF',
        'TX header': _elm.txHeader,
        'CAN auto-format': _elm.autoFormat ? 'ON' : 'OFF',
        'One-client TCP default': 'yes',
      };

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    await _changes.close();
  }

  void reseed(int value) {
    _seed = value;
    _rng = math.Random(value);
    _notify();
  }

  void setProfile(int index) {
    if (index < 0 || index >= profiles.length) return;
    selectedProfileIndex = index;
    _notify();
  }

  void addSyntheticProfile(String name) {
    final p = SimVehicleProfile.syntheticVwCc()
      ..id = 'synthetic-${DateTime.now().microsecondsSinceEpoch}'
      ..name = name.trim().isEmpty ? 'Synthetic profile ${profiles.length + 1}' : name.trim();
    profiles.add(p);
    selectedProfileIndex = profiles.length - 1;
    _notify();
  }

  void removeSelectedProfile() {
    if (profiles.length <= 1) return;
    profiles.removeAt(selectedProfileIndex);
    selectedProfileIndex = selectedProfileIndex.clamp(0, profiles.length - 1);
    _notify();
  }

  void updateProfile({
    String? name,
    String? description,
    String? vin,
    String? calId,
    String? ecuName,
  }) {
    final p = profile;
    if (name != null) p.name = name.trim().isEmpty ? 'Synthetic vehicle' : name.trim();
    if (description != null) p.description = description.trim().isEmpty ? 'Synthetic profile — not hardware-verified.' : description.trim();
    if (vin != null) p.vin = vin.trim();
    if (calId != null) p.calId = calId.trim();
    if (ecuName != null) p.ecuName = ecuName.trim().isEmpty ? 'ECM - Engine Control (SIMULATED)' : ecuName.trim();
    p.synthetic = true;
    p.hardwareVerified = false;
    _notify();
  }

  void setIgnition(bool on) {
    ignitionOn = on;
    _notify();
  }

  void setBatteryVoltage(double volts) {
    batteryVoltage = volts.clamp(0, 30).toDouble();
    profile.sensors[0x42] = batteryVoltage;
    _notify();
  }

  void setSensor(int pid, double value) {
    if (pid < 0 || pid > 0xFFFF) return;
    profile.sensors[pid] = value;
    if (pid == 0x42) batteryVoltage = value.clamp(0, 30).toDouble();
    _notify();
  }

  void removeSensor(int pid) {
    profile.sensors.remove(pid);
    _notify();
  }

  void setModuleEnabled(String id, bool enabled) {
    for (final m in profile.modules) {
      if (m.id == id) m.enabled = enabled;
    }
    _notify();
  }

  void updateModule(
    String id, {
    String? name,
    String? requestId,
    String? responseId,
    Iterable<int>? supportedPids,
  }) {
    for (final m in profile.modules) {
      if (m.id != id) continue;
      if (name != null) m.name = name.trim().isEmpty ? m.name : name.trim();
      if (requestId != null) m.requestId = _normalizeCanId(requestId, m.requestId);
      if (responseId != null) m.responseId = _normalizeCanId(responseId, m.responseId);
      if (supportedPids != null) m.supportedPids = ({...supportedPids}.toList()..sort());
    }
    _notify();
  }

  static String _normalizeCanId(String raw, String fallback) {
    final clean = raw.trim().toUpperCase().replaceAll('0X', '').replaceAll(RegExp(r'[^0-9A-F]'), '');
    if (clean.isEmpty || clean.length > 3) return fallback;
    final v = int.tryParse(clean, radix: 16);
    return v == null ? fallback : _hex3(v);
  }

  void addModule({String? id, String name = 'New synthetic module', String requestId = '7E2', String responseId = '7EA'}) {
    final baseId = (id == null || id.trim().isEmpty) ? 'module-${DateTime.now().microsecondsSinceEpoch}' : id.trim();
    profile.modules.add(SimEcuModule(
      id: baseId,
      name: name,
      requestId: _normalizeCanId(requestId, '7E2'),
      responseId: _normalizeCanId(responseId, '7EA'),
      enabled: true,
      supportedPids: const [0x0C, 0x0D],
    ));
    _notify();
  }

  void removeModule(String id) {
    profile.modules.removeWhere((m) => m.id == id);
    _notify();
  }

  void setDtcs({Iterable<String>? stored, Iterable<String>? pending, Iterable<String>? permanent}) {
    if (stored != null) profile.storedDtcs = normalizeDtcs(stored);
    if (pending != null) profile.pendingDtcs = normalizeDtcs(pending);
    if (permanent != null) profile.permanentDtcs = normalizeDtcs(permanent);
    _notify();
  }

  void setFreezeFrameValue(int pid, double value) {
    profile.freezeFrame[pid] = value;
    _notify();
  }

  void removeFreezeFrameValue(int pid) {
    profile.freezeFrame.remove(pid);
    _notify();
  }

  void addFault(SimFault fault) {
    faults.add(fault);
    _notify();
  }

  void updateFault(SimFault fault) {
    final i = faults.indexWhere((f) => f.id == fault.id);
    if (i >= 0) faults[i] = fault;
    _notify();
  }

  void removeFault(String id) {
    faults.removeWhere((f) => f.id == id);
    _notify();
  }

  void clearFaults() {
    faults.clear();
    _notify();
  }

  void startSession() {
    if (sessionActive) return;
    sessionActive = true;
    sessionStartedAt = DateTime.now();
    _sessionStartCommands = commandCount;
    _notify();
  }

  Future<void> stopSession({String summary = 'Session stopped by operator'}) async {
    await cancelConnectionTest();
    if (sessionActive) {
      _addHistory(
        kind: 'session',
        summary: summary,
        startedAt: sessionStartedAt ?? DateTime.now(),
        endedAt: DateTime.now(),
        commands: commandCount - _sessionStartCommands,
      );
    }
    sessionActive = false;
    sessionStartedAt = null;
    _resetElmDefaults();
    _notify();
  }

  Future<void> emergencyStop() => stopSession(summary: 'Emergency stop — simulator halted');

  void clearTrace() {
    traffic.clear();
    _notify();
  }

  void clearHistory() {
    history.clear();
    _notify();
  }

  void resetSimulator() {
    _connectionGeneration++;
    _activeClient = null;
    connectionRunning = false;
    sessionActive = false;
    sessionStartedAt = null;
    profiles
      ..clear()
      ..add(SimVehicleProfile.syntheticVwCc());
    selectedProfileIndex = 0;
    _seed = 42;
    _rng = math.Random(_seed);
    ignitionOn = true;
    batteryVoltage = 13.9;
    faults.clear();
    traffic.clear();
    stageLog.clear();
    history.clear();
    commandCount = 0;
    _traceSeq = 0;
    _lastConnectionSnapshot = null;
    _lastScenarioRun = null;
    _handshakeTracker = null;
    _currentTraceAttemptId = null;
    _resetElmDefaults();
    _notify();
  }

  void _addHistory({
    required String kind,
    required String summary,
    required DateTime startedAt,
    DateTime? endedAt,
    int commands = 0,
    int? attemptId,
    bool? passed,
  }) {
    history.add(SimSessionHistoryEntry(
      id: 'hist-${history.length + 1}-${DateTime.now().microsecondsSinceEpoch}',
      kind: kind,
      summary: summary,
      startedAt: startedAt,
      endedAt: endedAt ?? DateTime.now(),
      seed: _seed,
      commands: commands,
      attemptId: attemptId,
      passed: passed,
    ));
    if (history.length > 100) history.removeRange(0, history.length - 100);
  }

  void _resetElmDefaults() => _elm.reset();

  void _trace(String direction, String text, String source) {
    traffic.add(SimTraceEntry(
      seq: ++_traceSeq,
      at: DateTime.now(),
      direction: direction,
      text: text,
      source: source,
      attemptId: _currentTraceAttemptId,
    ));
    if (traffic.length > 500) traffic.removeRange(0, traffic.length - 500);
  }

  SimFault? _takeFault(String command) {
    for (final f in faults) {
      if (f.consumeIfTriggered(command)) return f;
    }
    return null;
  }

  /// Feed one line to the synthetic ELM327. Null reply means a scripted timeout.
  SimCommandResult handleCommand(String rawCommand, {String source = 'console'}) {
    final raw = rawCommand.trim();
    if (raw.isEmpty) return SimCommandResult('');
    commandCount++;
    _trace('TX', raw, source);
    final normalized = raw.toUpperCase().replaceAll(RegExp(r'\s+'), '');
    final fault = _takeFault(normalized);
    if (fault != null && fault.kind != SimFaultKind.disconnect && fault.kind != SimFaultKind.timeout) {
      final result = _replyForFault(fault, raw, normalized);
      _trace('RX', result.reply ?? '<timeout>', source);
      _notify();
      return result;
    }
    if (fault != null) {
      final result = SimCommandResult(null, disconnect: fault.kind == SimFaultKind.disconnect);
      _trace('RX', result.disconnect ? '<disconnect>' : '<timeout>', source);
      _notify();
      return result;
    }
    final eol = _elm.linefeeds ? '\r\n' : '\r';
    final echoed = _elm.echo ? '$raw$eol' : '';
    String reply;
    if (normalized.startsWith('AT')) {
      reply = '$echoed${_handleAt(normalized.substring(2))}$eol';
    } else if (!RegExp(r'^[0-9A-F]+$').hasMatch(normalized) || normalized.length < 2 || normalized.length.isOdd) {
      reply = '$echoed?$eol';
    } else if (!ignitionOn) {
      reply = '${echoed}SEARCHING...${eol}UNABLE TO CONNECT$eol';
    } else {
      final lines = _obd(normalized);
      reply = lines.isEmpty ? '${echoed}NO DATA$eol' : '$echoed${lines.join(eol)}$eol';
    }
    _trace('RX', reply.replaceAll(RegExp(r'[\r\n]+'), ' | ').trim(), source);
    _notify();
    return SimCommandResult(reply);
  }

  SimCommandResult _replyForFault(SimFault fault, String raw, String normalized) {
    final eol = _elm.linefeeds ? '\r\n' : '\r';
    final echoed = _elm.echo ? '$raw$eol' : '';
    switch (fault.kind) {
      case SimFaultKind.unsupportedCommand:
        return SimCommandResult('${echoed}?$eol');
      case SimFaultKind.noData:
        return SimCommandResult('${echoed}NO DATA$eol');
      case SimFaultKind.malformed:
        final autoBad = '41 00 ${_hex2(_rng.nextInt(0x100))}';
        final bad = fault.payload.trim().isEmpty ? autoBad : fault.payload.trim();
        return SimCommandResult('$echoed$bad$eol');
      case SimFaultKind.multiFrame:
        final payload = fault.payload.trim().isEmpty
            ? [0x49, 0x02, 0x01, ...ascii.encode(profile.vin)]
            : _hexBytes(fault.payload);
        final lines = _isoTp('7E8', payload);
        return SimCommandResult('$echoed${lines.join(eol)}$eol');
      case SimFaultKind.timeout:
      case SimFaultKind.disconnect:
        return SimCommandResult(null, disconnect: fault.kind == SimFaultKind.disconnect);
    }
  }

  String _handleAt(String c) {
    if (c.startsWith('SH')) {
      final v = c.substring(2);
      _elm.txHeader = v.isEmpty ? '7DF' : v;
      return 'OK';
    }
    if (c.startsWith('CRA')) {
      final v = c.substring(3);
      if (v.isEmpty) {
        _elm.filterId = null;
      } else if (v.contains('X')) {
        _elm.filterId = int.tryParse(v.replaceAll('X', '0'), radix: 16);
        _elm.filterMask = int.tryParse([for (final ch in v.split('')) ch == 'X' ? '0' : 'F'].join(), radix: 16) ?? 0x7FF;
      } else {
        _elm.filterId = int.tryParse(v, radix: 16);
        _elm.filterMask = 0x7FF;
      }
      return 'OK';
    }
    if (c.startsWith('CF') && c.length > 2 && !c.startsWith('CFC')) {
      _elm.filterId = int.tryParse(c.substring(2), radix: 16);
      return 'OK';
    }
    if (c.startsWith('CM') && c.length > 2) {
      _elm.filterMask = (int.tryParse(c.substring(2), radix: 16) ?? 0x7FF) & 0x7FF;
      return 'OK';
    }
    if (c.startsWith('SP')) {
      _elm.protocol = int.tryParse(c.substring(2), radix: 16) ?? 0;
      return 'OK';
    }
    if (RegExp(r'^ST[0-9A-F]+$').hasMatch(c)) return 'OK';
    switch (c) {
      case 'CAF0':
        _elm.autoFormat = false;
        return 'OK';
      case 'CAF1':
        _elm.autoFormat = true;
        return 'OK';
      case 'V0':
        _elm.variableDlc = false;
        return 'OK';
      case 'V1':
        _elm.variableDlc = true;
        return 'OK';
      case 'CFC0':
        _elm.flowControl = false;
        return 'OK';
      case 'CFC1':
        _elm.flowControl = true;
        return 'OK';
      case 'R0':
        _elm.responses = false;
        return 'OK';
      case 'R1':
        _elm.responses = true;
        return 'OK';
      case 'AR':
        _elm.filterId = null;
        _elm.filterMask = 0x7FF;
        return 'OK';
      case 'Z':
        _resetElmDefaults();
        return '\rELM327 v2.2 SIMULATOR';
      case 'WS':
        _resetElmDefaults();
        return 'ELM327 v2.2 SIMULATOR';
      case 'D':
        _resetElmDefaults();
        return 'OK';
      case 'I':
        return 'ELM327 v2.2 SIMULATOR';
      case '@1':
        return 'Revline Vehicle Simulator (synthetic)';
      case 'IGN':
        return ignitionOn ? 'ON' : 'OFF';
      case 'RV':
        return '${batteryVoltage.toStringAsFixed(1)}V';
      case 'DP':
        return 'AUTO, ISO 15765-4 (CAN 11/500)';
      case 'DPN':
        return 'A6';
      case 'E0':
        _elm.echo = false;
        return 'OK';
      case 'E1':
        _elm.echo = true;
        return 'OK';
      case 'L0':
        _elm.linefeeds = false;
        return 'OK';
      case 'L1':
        _elm.linefeeds = true;
        return 'OK';
      case 'S0':
        _elm.spaces = false;
        return 'OK';
      case 'S1':
        _elm.spaces = true;
        return 'OK';
      case 'H0':
        _elm.headers = false;
        return 'OK';
      case 'H1':
        _elm.headers = true;
        return 'OK';
      case 'AL':
      case 'M0':
      case 'AT0':
      case 'AT1':
        return 'OK';
      default:
        return '?';
    }
  }

  List<String> _obd(String cmd) {
    final mode = cmd.substring(0, 2);
    final rest = cmd.substring(2);
    return switch (mode) {
      '01' => _mode01(rest),
      '02' => _mode02(rest),
      '03' => _dtcReply(0x43, profile.storedDtcs),
      '04' => _clearReply(),
      '07' => _dtcReply(0x47, profile.pendingDtcs),
      '0A' => _dtcReply(0x4A, profile.permanentDtcs),
      '09' => _mode09(rest),
      _ => const [],
    };
  }

  bool _isSupportBase(int pid) =>
      pid == 0x00 || pid == 0x20 || pid == 0x40 || pid == 0x60 || pid == 0x80 || pid == 0xA0 || pid == 0xC0;

  List<int> _supportMask(SimEcuModule module, int base) {
    final out = [0, 0, 0, 0];
    final supported = module.supportedPids;
    for (var i = 1; i <= 32; i++) {
      final pid = base + i;
      final marker = pid == base + 0x20 && supported.any((x) => x > base + 0x20);
      if (supported.contains(pid) || marker) {
        out[(i - 1) ~/ 8] |= 0x80 >> ((i - 1) % 8);
      }
    }
    return out;
  }

  List<String> _mode01(String rest) {
    if (rest.isEmpty || rest.length.isOdd) return const [];
    final requested = <int>[];
    for (var i = 0; i < rest.length; i += 2) {
      final pid = int.tryParse(rest.substring(i, i + 2), radix: 16);
      if (pid != null) requested.add(pid);
    }
    if (requested.isEmpty || requested.length > 6) return const [];
    final out = <String>[];
    for (final module in profile.enabledModules) {
      final payload = <int>[0x41];
      for (final pid in requested) {
        if (_isSupportBase(pid)) {
          final mask = _supportMask(module, pid);
          if (mask.any((b) => b != 0)) payload..add(pid)..addAll(mask);
        } else if (module.supportedPids.contains(pid)) {
          payload..add(pid)..addAll(_encodePid(pid));
        }
      }
      if (payload.length > 1) out.addAll(_isoTp(module.responseId, payload));
    }
    return out;
  }

  List<String> _mode02(String rest) {
    if (rest.length < 4 || rest.length.isOdd) return const [];
    final pid = int.tryParse(rest.substring(0, 2), radix: 16);
    if (pid == null) return const [];
    final module = profile.enabledModules.isEmpty ? null : profile.enabledModules.first;
    if (module == null) return const [];
    if (pid == 0x02) {
      final trigger = _dtcPair(profile.storedDtcs.isEmpty ? 'P0000' : profile.storedDtcs.first);
      return _isoTp(module.responseId, [0x42, 0x02, 0x00, ...trigger]);
    }
    if (!profile.freezeFrame.containsKey(pid)) return const [];
    final data = _encodePid(pid, profile.freezeFrame[pid]!);
    return _isoTp(module.responseId, [0x42, pid, 0x00, ...data]);
  }

  List<String> _dtcReply(int sid, List<String> codes) {
    final module = profile.enabledModules.isEmpty ? null : profile.enabledModules.first;
    if (module == null) return const [];
    final payload = <int>[sid, codes.length];
    for (final code in codes) {
      payload.addAll(_dtcPair(code));
    }
    return _isoTp(module.responseId, payload);
  }

  List<String> _clearReply() {
    final module = profile.enabledModules.isEmpty ? null : profile.enabledModules.first;
    if (module == null) return const [];
    profile.storedDtcs.clear();
    profile.pendingDtcs.clear();
    return _isoTp(module.responseId, const [0x44]);
  }

  List<int> _dtcPair(String code) {
    final c = code.toUpperCase();
    final letter = 'PCBU'.indexOf(c[0]);
    final d1 = int.parse(c[1]);
    final d2 = int.parse(c[2], radix: 16);
    final rest = int.parse(c.substring(3), radix: 16);
    return [((letter.clamp(0, 3)) << 6) | (d1 << 4) | d2, rest];
  }

  List<String> _mode09(String rest) {
    final module = profile.enabledModules.isEmpty ? null : profile.enabledModules.first;
    if (module == null) return const [];
    if (rest == '00') return _isoTp(module.responseId, const [0x49, 0x00, 0x55, 0x40, 0x00, 0x00]);
    if (rest == '02') {
      return _isoTp(module.responseId, [0x49, 0x02, 0x01, ...ascii.encode(profile.vin)]);
    }
    if (rest == '04') {
      return _isoTp(module.responseId, [0x49, 0x04, 0x01, ...ascii.encode(profile.calId)]);
    }
    if (rest == '0A') {
      return _isoTp(module.responseId, [0x49, 0x0A, 0x01, ...ascii.encode(profile.ecuName)]);
    }
    return const [];
  }

  /// Encodes a profile sensor value into raw PID bytes matching pid_table.dart.
  List<int> _encodePid(int pid, [double? valueOverride]) {
    final value = valueOverride ?? profile.sensors[pid] ?? 0;
    int u8(double v) => v.round().clamp(0, 255);
    List<int> u16(double v) {
      final x = v.round().clamp(0, 65535);
      return [(x >> 8) & 0xFF, x & 0xFF];
    }

    return switch (pid) {
      0x01 => [
          (profile.storedDtcs.isNotEmpty ? 0x80 : 0) | (profile.storedDtcs.length.clamp(0, 127)),
          0x07,
          0xE5,
          0x00,
        ],
      0x03 => [0x02, 0x01],
      0x04 => [u8(value * 255 / 100)],
      0x05 => [u8(value + 40)],
      0x06 || 0x07 => [u8(value * 128 / 100 + 128)],
      0x0B || 0x0D || 0x33 => [u8(value)],
      0x0C => u16(value * 4),
      0x0E => [u8(value * 2 + 128)],
      0x0F || 0x46 || 0x5C => [u8(value + 40)],
      0x10 => u16(value * 100),
      0x11 || 0x2F => [u8(value * 255 / 100)],
      0x13 => [value.round().clamp(0, 255)],
      0x14 || 0x15 => [u8(value * 200), 0x80],
      0x1C => [u8(value)],
      0x1F => u16(value),
      0x3C => u16((value + 40) * 10),
      0x42 => u16((value == 0 ? batteryVoltage : value) * 1000),
      0x51 => [u8(value)],
      0x62 => [u8(value + 125)],
      0xA6 => () {
          final x = (value * 10).round().clamp(0, 0xFFFFFFFF);
          return [(x >> 24) & 0xFF, (x >> 16) & 0xFF, (x >> 8) & 0xFF, x & 0xFF];
        }(),
      _ => List<int>.filled(1, u8(value)),
    };
  }

  String _hexBytesText(List<int> bytes) =>
      bytes.map(_hex2).join(_elm.spaces ? ' ' : '');

  String _frame(String id, List<int> payload) {
    if (!_elm.headers) return _hexBytesText(payload);
    final data = [payload.length, ...payload];
    while (data.length < 8) {
      data.add(0xAA);
    }
    return _elm.spaces ? '$id ${_hexBytesText(data)}' : '$id${_hexBytesText(data)}';
  }

  List<String> _isoTp(String id, List<int> payload) {
    if (payload.length <= 7) return [_frame(id, payload)];
    final lines = <String>[];
    if (!_elm.headers) {
      lines.add(payload.length.toRadixString(16).padLeft(3, '0').toUpperCase());
      lines.add('0: ${_hexBytesText(payload.sublist(0, 6))}');
      var seq = 1;
      for (var i = 6; i < payload.length; i += 7) {
        final end = math.min(i + 7, payload.length);
        lines.add('${(seq % 16).toRadixString(16).toUpperCase()}: ${_hexBytesText(payload.sublist(i, end))}');
        seq++;
      }
      return lines;
    }
    String row(List<int> d) {
      final data = [...d];
      while (data.length < 8) {
        data.add(0xAA);
      }
      return _elm.spaces ? '$id ${_hexBytesText(data)}' : '$id${_hexBytesText(data)}';
    }

    lines.add(row([0x10 | (payload.length >> 8), payload.length & 0xFF, ...payload.sublist(0, 6)]));
    var seq = 1;
    for (var i = 6; i < payload.length; i += 7) {
      final end = math.min(i + 7, payload.length);
      lines.add(row([0x20 | (seq & 0x0F), ...payload.sublist(i, end)]));
      seq++;
    }
    return lines;
  }

  /// Send a command from the desktop Command Console and return its raw reply.
  String sendConsole(String command) {
    final result = handleCommand(command, source: 'console');
    if (result.reply != null) return result.reply!.trim();
    return result.disconnect ? '<disconnect>' : '<timeout>';
  }

  SimScenario exportScenario() => SimScenario(
        name: '${profile.name} synthetic scenario',
        description: 'Synthetic simulator scenario — not hardware-verified.',
        seed: _seed,
        profile: profile.deepCopy(),
        ignitionOn: ignitionOn,
        batteryVoltage: batteryVoltage,
        faults: [for (final f in faults) f.copyWith()],
        steps: defaultScenarioSteps(),
      );

  static List<SimScenarioStep> defaultScenarioSteps() => [
        SimScenarioStep(name: 'Adapter reset', command: 'ATZ', expectContains: 'ELM327'),
        SimScenarioStep(name: 'Adapter identity', command: 'ATI', expectContains: 'SIMULATOR'),
        SimScenarioStep(name: 'Battery voltage', command: 'ATRV', expectContains: 'V'),
        SimScenarioStep(name: 'Supported PIDs', command: '0100', expectContains: '4100'),
        SimScenarioStep(name: 'Engine RPM', command: '010C', expectContains: '410C'),
        SimScenarioStep(name: 'Multi-frame VIN', command: '0902', expectContains: '4902'),
      ];

  void loadScenario(SimScenario scenario) {
    final copy = scenario.profile.deepCopy()
      ..hardwareVerified = false
      ..synthetic = true;
    profiles
      ..clear()
      ..add(copy);
    selectedProfileIndex = 0;
    _seed = scenario.seed;
    _rng = math.Random(_seed);
    ignitionOn = scenario.ignitionOn;
    batteryVoltage = scenario.batteryVoltage.clamp(0, 30).toDouble();
    copy.sensors[0x42] = batteryVoltage;
    faults
      ..clear()
      ..addAll([for (final f in scenario.faults) f.copyWith()]);
    commandCount = 0;
    _resetElmDefaults();
    _notify();
  }

  SimScenario importScenarioJson(String json) {
    final scenario = SimScenario.fromJsonString(json);
    loadScenario(scenario);
    return scenario;
  }

  SimScenarioRun runScenario([SimScenario? scenario]) {
    final s = scenario ?? exportScenario();
    loadScenario(s);
    final started = DateTime.now();
    final results = <SimTestResult>[];
    for (final step in s.steps) {
      final sw = Stopwatch()..start();
      final result = handleCommand(step.command, source: 'scenario');
      sw.stop();
      final reply = result.reply;
      final normalizedReply = (reply ?? '').toUpperCase().replaceAll(RegExp(r'[\s:>]+'), '');
      final normalizedExpect = step.expectContains.toUpperCase().replaceAll(RegExp(r'[\s:>]+'), '');
      bool passed;
      if (step.expectNoResponse) {
        passed = reply == null || reply.trim().isEmpty || result.disconnect;
      } else {
        passed = reply != null && !result.disconnect && (normalizedExpect.isEmpty || normalizedReply.contains(normalizedExpect));
      }
      results.add(SimTestResult(
        name: step.name,
        command: step.command,
        passed: passed,
        detail: reply == null
            ? (result.disconnect ? 'link disconnected' : 'no reply (timeout)')
            : reply.replaceAll(RegExp(r'[\r\n]+'), ' | ').trim(),
        elapsedMs: sw.elapsedMilliseconds,
      ));
    }
    final run = SimScenarioRun(
      scenarioName: s.name,
      seed: s.seed,
      profileName: s.profile.name,
      startedAt: started,
      results: results,
    );
    _lastScenarioRun = run;
    _addHistory(
      kind: 'scenario',
      summary: '${s.name}: ${run.passedCount}/${results.length} checks passed',
      startedAt: started,
      commands: results.length,
      passed: run.passed,
    );
    _notify();
    return run;
  }

  void _stageEvent(HandshakeAttemptTracker tracker, HandshakeStageEvent event) {
    if (event.attemptId != tracker.attemptId) return;
    if (!tracker.apply(event)) return;
    final stage = tracker.snapshot.stage(event.stage);
    stageLog.add(SimStageLogEntry(
      at: DateTime.now(),
      attemptId: event.attemptId,
      stageId: event.stage,
      status: stage.status,
      summary: event.summary ?? stage.summary,
      error: event.error ?? stage.error,
      recovery: event.recovery ?? stage.recovery,
      evidence: event.evidenceLines,
    ));
    if (stageLog.length > 300) stageLog.removeRange(0, stageLog.length - 300);
    _lastConnectionSnapshot = tracker.snapshot;
    _notify();
  }

  /// Runs the real ELM/ObdClient handshake against the in-process synthetic
  /// transport and applies the #30 eight-stage contract, emitting timestamped
  /// stage events. Returns the latest snapshot.
  Future<HandshakeAttemptSnapshot?> runConnectionTest({
    bool reconnect = false,
    Duration latency = const Duration(milliseconds: 2),
  }) async {
    if (connectionRunning) return _lastConnectionSnapshot;
    connectionRunning = true;
    final myGen = ++_connectionGeneration;
    final attemptId = ++_attemptSeq;
    final started = DateTime.now();
    _connectionStartedAt = started;
    _connectionStartCommands = commandCount;
    _currentTraceAttemptId = attemptId;
    final tracker = HandshakeAttemptTracker(
      attemptId: attemptId,
      isSimulated: true,
      isReconnect: reconnect,
    );
    _handshakeTracker = tracker;
    _lastConnectionSnapshot = tracker.snapshot;
    _stageEvent(
      tracker,
      HandshakeStageEvent(
        attemptId: attemptId,
        stage: HandshakeStageId.discoverAdapter,
        status: HandshakeStageStatus.passed,
        summary: 'Selected synthetic Vehicle Simulator (${profile.name}) — SIMULATED / NOT REAL HARDWARE',
        evidence: HandshakeEvidenceLine(
          HandshakeEvidenceDirection.info,
          'In-process synthetic ELM327 v2.2 SIMULATOR · profile ${profile.name} · not hardware-verified',
        ),
      ),
    );
    _notify();
    final transport = InProcessSimulatorTransport(this, latency: latency);
    final client = ObdClient(transport);
    _activeClient = client;
    try {
      await client.connect(
        attemptId: attemptId,
        onStage: (event) {
          if (myGen != _connectionGeneration) return;
          _stageEvent(tracker, event);
        },
      );
      if (myGen != _connectionGeneration) return _lastConnectionSnapshot;
      final readyForIdentity = tracker.snapshot.stage(HandshakeStageId.validateEcuResponse).status == HandshakeStageStatus.passed &&
          tracker.snapshot.stage(HandshakeStageId.identifyVehicleCapabilities).status == HandshakeStageStatus.passed;
      if (!readyForIdentity) return _lastConnectionSnapshot;
      try {
        final vin = await client.readVin();
        final cal = await client.readCalibrationId();
        final ecu = await client.readEcuName();
        final monitors = await client.readMonitorStatus();
        if (myGen != _connectionGeneration) return _lastConnectionSnapshot;
        if (tracker.snapshot.stage(HandshakeStageId.identifyVehicleCapabilities).status == HandshakeStageStatus.passed) {
          final missing = <String>[
            if (vin == null || vin.trim().isEmpty) 'VIN (optional)',
            if (cal == null || cal.trim().isEmpty) 'calibration ID (optional)',
            if (ecu == null || ecu.trim().isEmpty) 'ECU name (optional)',
            if (monitors == null) 'monitor status (optional)',
          ];
          _stageEvent(
            tracker,
            HandshakeStageEvent(
              attemptId: attemptId,
              stage: HandshakeStageId.identifyVehicleCapabilities,
              status: HandshakeStageStatus.passed,
              summary: 'Read-only identity probes finished${missing.isEmpty ? '' : '; optional unavailable: ${missing.join(', ')}'}.',
              evidence: HandshakeEvidenceLine(
                HandshakeEvidenceDirection.info,
                '0902 VIN <redacted> · 090A ECU name · 0904 calibration ID · 0101 monitor status',
              ),
              unsupportedOptional: missing,
            ),
          );
        }
      } catch (_) {
        // Identity is optional; the handshake stages above remain authoritative.
      }
    } catch (error) {
      if (myGen == _connectionGeneration) {
        final snap = tracker.snapshot;
        if (snap.failedCount == 0) {
          _stageEvent(
            tracker,
            HandshakeStageEvent(
              attemptId: attemptId,
              stage: HandshakeStageId.establishTransport,
              status: HandshakeStageStatus.failed,
              summary: 'Simulated connection failed before the handshake completed.',
              error: '$error',
              recovery: 'Clear scripted faults or check ignition/voltage, then retry.',
            ),
          );
        }
      }
    } finally {
      try {
        await client.disconnect();
      } catch (_) {}
      if (myGen == _connectionGeneration) {
        _activeClient = null;
        connectionRunning = false;
        _currentTraceAttemptId = null;
        _lastConnectionSnapshot = tracker.snapshot;
        final snap = _lastConnectionSnapshot!;
        _addHistory(
          kind: 'connection',
          summary: 'Connection attempt $attemptId: ${snap.failedCount > 0 ? 'failed' : 'complete'} · '
              '${snap.passedCount}/${snap.stages.length} stages passed'
              '${snap.isReconnect ? ' · reconnect' : ''}',
          startedAt: started,
          endedAt: DateTime.now(),
          commands: commandCount - _connectionStartCommands,
          attemptId: attemptId,
          passed: snap.isComplete && snap.failedCount == 0,
        );
        _notify();
      }
    }
    return _lastConnectionSnapshot;
  }

  /// Cancels the active simulated handshake and fences late stage/trace events.
  Future<void> cancelConnectionTest() async {
    if (!connectionRunning && _activeClient == null) return;
    final tracker = _handshakeTracker;
    final client = _activeClient;
    _activeClient = null;
    connectionRunning = false;
    _connectionGeneration++;
    _currentTraceAttemptId = null;
    if (client != null) {
      try {
        await client.disconnect();
      } catch (_) {}
    }
    if (tracker != null) {
      final snap = tracker.snapshot;
      HandshakeStageSnapshot? active;
      for (final s in snap.stages) {
        if (s.isActive) {
          active = s;
          break;
        }
      }
      if (active != null) {
        _stageEvent(
          tracker,
          HandshakeStageEvent(
            attemptId: tracker.attemptId,
            stage: active.id,
            status: HandshakeStageStatus.failed,
            summary: 'Simulated connection test cancelled.',
            error: 'Cancelled by operator.',
            recovery: 'Start a new connection test or reconnect when ready.',
          ),
        );
      } else if (!snap.isComplete) {
        _stageEvent(
          tracker,
          HandshakeStageEvent(
            attemptId: tracker.attemptId,
            stage: HandshakeStageId.establishTransport,
            status: HandshakeStageStatus.failed,
            summary: 'Simulated connection test cancelled.',
            error: 'Cancelled by operator.',
            recovery: 'Start a new connection test or reconnect when ready.',
          ),
        );
      }
      _lastConnectionSnapshot = tracker.snapshot;
      _addHistory(
        kind: 'connection',
        summary: 'Connection attempt ${tracker.attemptId} cancelled by operator',
        startedAt: _connectionStartedAt ?? DateTime.now(),
        endedAt: DateTime.now(),
        commands: commandCount - _connectionStartCommands,
        attemptId: tracker.attemptId,
        passed: false,
      );
    }
    _notify();
  }
}

/// In-process transport backed by the deterministic simulator. It keeps the
/// exact ELM text protocol and the same parser/session code as a physical link.
class InProcessSimulatorTransport implements ObdTransport {
  InProcessSimulatorTransport(
    this.simulator, {
    this.latency = const Duration(milliseconds: 2),
    this.source = 'in-process',
  });

  final VehicleSimulator simulator;
  final Duration latency;
  final String source;

  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  final _line = StringBuffer();
  bool _connected = false;

  @override
  TransportKind get kind => TransportKind.demo;

  @override
  String get name => 'Vehicle Simulator (in-process synthetic)';

  @override
  Stream<Uint8List> get incoming => _in.stream;

  @override
  bool get isConnected => _connected;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    _connected = true;
  }

  Future<void> _drop() async {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> write(Uint8List data) async {
    if (!_connected) throw StateError('Simulator transport is not connected');
    for (final b in data) {
      if (b == 0x0D) {
        final cmd = _line.toString();
        _line.clear();
        if (cmd.trim().isEmpty) {
          if (latency > Duration.zero) await Future<void>.delayed(latency);
          if (_connected) _in.add(Uint8List.fromList(ascii.encode('\r>')));
          continue;
        }
        final result = simulator.handleCommand(cmd, source: source);
        if (latency > Duration.zero) await Future<void>.delayed(latency);
        if (!_connected) return;
        if (result.disconnect) {
          await _drop();
          return;
        }
        if (result.reply != null) {
          _in.add(Uint8List.fromList(ascii.encode('${result.reply}\r>')));
        }
      } else if (b != 0x0A) {
        _line.writeCharCode(b);
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
    if (!_in.isClosed) unawaited(_in.close());
  }
}

