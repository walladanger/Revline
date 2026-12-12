import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../log/rev_log.dart';
import '../transport.dart';
import 'elm_response.dart';
import 'protocols.dart';

final _log = RevLog.of('elm');

class _BusSetupException implements Exception {
  const _BusSetupException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum TrafficDir { tx, rx, info, error }

class TrafficEntry {
  TrafficEntry(this.dir, this.text, {this.manual = false}) : at = DateTime.now();
  final TrafficDir dir;
  final String text;
  final DateTime at;

  /// Sent by the person at the terminal (or its reply / timeout), not by
  /// Revline itself. The console never hides these.
  final bool manual;
}

/// What we learned about the adapter + car during [ElmSession.initialize].
class AdapterInfo {
  AdapterInfo({
    required this.version,
    required this.description,
    required this.protocol,
    required this.protocolText,
    required this.voltage,
    required this.isClone,
    this.carConnected = true,
    this.terminalOnly = false,
  });

  /// Answer to ATI, e.g. "ELM327 v1.5" or "STN2120 v5.6.19".
  final String version;

  /// Answer to AT@1 (device description), empty if unsupported.
  final String description;
  final ObdProtocol protocol;

  /// Answer to ATDP, e.g. "AUTO, ISO 15765-4 (CAN 11/500)".
  final String protocolText;
  final double? voltage;

  /// Heuristic: cheap clones report v1.5/v2.1 but don't implement AT@1.
  final bool isClone;

  /// False when the adapter itself answered but the car did not (ignition
  /// off, adapter not seated, unsupported bus). The adapter stays usable and
  /// [ElmSession.probeCar] can be retried until the car wakes up.
  final bool carConnected;

  /// The selected profile uses the adapter without generic OBD-II polling.
  final bool terminalOnly;

  AdapterInfo copyWith({ObdProtocol? protocol, String? protocolText, bool? carConnected}) => AdapterInfo(
        version: version,
        description: description,
        protocol: protocol ?? this.protocol,
        protocolText: protocolText ?? this.protocolText,
        voltage: voltage,
        isClone: isClone,
        carConnected: carConnected ?? this.carConnected,
        terminalOnly: terminalOnly,
      );
}

/// Serialised command/response conversation with an ELM327-family adapter.
///
/// Exactly one command is in flight at a time. A response is everything the
/// adapter prints until its `>` prompt.
///
/// Read timeouts are *inactivity* timeouts: the clock restarts whenever a
/// byte arrives, and stretches to [searchingTimeout] once the adapter prints
/// `SEARCHING...`, so a slow protocol search or a long multi-frame answer is
/// not cut off half way. [hardTimeoutFactor] caps the total wait.
class ElmSession {
  ElmSession(
    this.transport, {
    this.defaultTimeout = const Duration(seconds: 4),
    this.searchingTimeout = const Duration(milliseconds: 7500),
    this.wakeDelay = const Duration(milliseconds: 400),
    this.retryDelay = const Duration(milliseconds: 200),
  });

  final ObdTransport transport;
  final Duration defaultTimeout;

  /// Inactivity timeout once `SEARCHING...` has been seen (protocol search).
  final Duration searchingTimeout;

  /// How long to let a woken adapter settle (and drain) before ATZ.
  final Duration wakeDelay;

  /// Pause before resending a command the adapter answered with STOPPED etc.
  final Duration retryDelay;

  /// The total wait for one answer is at most this many base timeouts
  /// (plus the searching allowance), even if bytes keep trickling in.
  static const hardTimeoutFactor = 4;

  /// AT commands an adapter answered with `?`, per adapter name, for the
  /// life of the app: the next bring-up skips them instead of re-asking.
  static final rejectedByAdapter = <String, Set<String>>{};

  final _traffic = StreamController<TrafficEntry>.broadcast();
  Stream<TrafficEntry> get traffic => _traffic.stream;

  StreamSubscription<Uint8List>? _sub;
  final _rx = StringBuffer();
  Completer<String>? _waiting;
  Completer<bool>? _promptBoundary;
  Future<void>? _recovery;
  bool _linkUnusable = false;
  bool _closedAfterLostPrompt = false;

  bool get closedAfterLostPrompt => _closedAfterLostPrompt;
  bool _initialHandshake = false;
  Future<void> _chain = Future.value();

  // Inactivity timer for the command in flight.
  Timer? _idleTimer;
  Duration _idle = const Duration(seconds: 4);
  bool _sawSearching = false;

  ObdProtocol protocol = ObdProtocol.auto;
  bool headers = true;

  /// True when spaces between bytes are switched off (ATS0). The parser
  /// accepts both layouts either way.
  bool spacesOff = true;
  AdapterInfo? info;

  /// Number of consecutive timeouts; the repository uses this to detect a
  /// silently dead link (common with flaky BLE clones).
  int consecutiveTimeouts = 0;

  /// Times the adapter reset itself (brown-out, clone firmware) and we put
  /// the settings back.
  int silentResets = 0;

  // ── adaptive bring-up state ──
  bool _configured = false;
  bool _resetPending = false;
  bool _echoStuck = false;
  DateTime? _lastReapply;
  ObdProtocol _selectedProtocol = ObdProtocol.auto;
  bool _conservative = false;

  /// Last value of every bus setting we sent (ATSH, ATCRA, flow control …),
  /// keyed by command family, so a silent reset can be undone.
  final _shadow = <String, String>{};
  static const _shadowed = ['ATFCSH', 'ATFCSD', 'ATFCSM', 'ATCRA', 'ATCAF', 'ATSH', 'ATST', 'ATAT'];

  Set<String> get rejectedCommands => rejectedByAdapter.putIfAbsent(transport.name, () => <String>{});

  void attach() {
    _sub ??= transport.incoming.listen(_onBytes, onError: (Object e) {
      _traffic.add(TrafficEntry(TrafficDir.error, '$e'));
      final waiting = _waiting;
      if (waiting != null && !waiting.isCompleted) waiting.completeError(e);
    });
    transport.done.then((_) {
      _finishPrompt(false);
      final w = _waiting;
      if (w != null && !w.isCompleted) {
        w.completeError(ElmException(ElmErrorKind.timeout, '', 'link closed'));
      }
    });
  }

  void _onBytes(Uint8List bytes) {
    final w = _waiting;
    for (final b in bytes) {
      if (b == 0x3E /* > */) {
        _finishPrompt(true);
        final text = _rx.toString();
        _rx.clear();
        if (w != null && !w.isCompleted) w.complete(text);
      } else if (b != 0) {
        _rx.writeCharCode(b);
      }
    }
    if (w != null && !w.isCompleted) {
      if (!_sawSearching && _rx.toString().toUpperCase().contains('SEARCHING')) {
        _sawSearching = true;
        if (searchingTimeout > _idle) _idle = searchingTimeout;
      }
      _armIdle(w);
    }
  }

  void _finishPrompt(bool arrived) {
    final boundary = _promptBoundary;
    if (boundary != null && !boundary.isCompleted) boundary.complete(arrived);
  }

  Future<void> _recoverPrompt(Completer<bool> boundary) async {
    final arrived = await boundary.future.timeout(const Duration(seconds: 1), onTimeout: () => false);
    if (identical(_promptBoundary, boundary)) _promptBoundary = null;
    _rx.clear();
    if (arrived) return;
    _linkUnusable = true;
    if (transport.isConnected) {
      _closedAfterLostPrompt = true;
      try {
        await transport.disconnect();
      } catch (error) {
        _log.warning('closing desynchronised adapter failed: $error');
      }
    }
  }

  void _armIdle(Completer<String> w) {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idle, () {
      if (!w.isCompleted) w.completeError(TimeoutException('idle', _idle));
    });
  }

  /// Send [cmd] and return the cleaned response lines.
  /// Throws [ElmException] for adapter error responses and timeouts.
  /// [manual] tags the traffic as typed by a person (see [TrafficEntry.manual]).
  Future<List<String>> send(String cmd, {Duration? timeout, bool checkErrors = true, bool manual = false}) {
    final result = Completer<List<String>>();
    _chain = _chain.then((_) async {
      try {
        if (_resetPending) await _reapply();
        final t = timeout ?? defaultTimeout;
        var raw = await _exec(cmd, t, manual: manual);
        if (_noticeReset(cmd, raw)) {
          await _reapply();
          // The answer may be laid out with the adapter's defaults (echo,
          // no headers); ask again now that the settings are back.
          if (!_selectedProtocol.terminalOnly && !cmd.toUpperCase().startsWith('AT')) {
            raw = await _exec(cmd, t, manual: manual);
          }
        }
        final lines = cleanLines(raw, echo: cmd);
        if (checkErrors) throwIfError(lines, cmd);
        _remember(cmd);
        result.complete(lines);
      } catch (e, st) {
        result.completeError(e, st);
      }
    });
    return result.future;
  }

  /// Raw text for the terminal: never throws on adapter errors. The terminal
  /// passes [manual] so its traffic can be told apart from Revline's own.
  Future<String> sendRaw(String cmd, {Duration? timeout, bool manual = false}) async {
    try {
      final lines = await send(cmd, timeout: timeout, checkErrors: false, manual: manual);
      return lines.join('\n');
    } on ElmException catch (e) {
      return e.kind == ElmErrorKind.timeout ? '(timeout)' : e.raw;
    } on _BusSetupException catch (e) {
      return e.message;
    }
  }

  Future<String> _exec(String cmd, Duration timeout, {bool manual = false}) async {
    final recovery = _recovery;
    if (recovery != null) {
      await recovery;
      _recovery = null;
    }
    if (_linkUnusable || !transport.isConnected) {
      throw ElmException(ElmErrorKind.timeout, cmd, 'not connected');
    }
    _rx.clear();
    final w = _waiting = Completer<String>();
    final boundary = _promptBoundary = Completer<bool>();
    // If the link drops later, attach() fails this waiter. Nobody may be
    // listening by then (the write failed, or we timed out), and that must
    // not surface as an unhandled error.
    w.future.ignore();
    _idle = timeout;
    _sawSearching = false;
    _traffic.add(TrafficEntry(TrafficDir.tx, cmd, manual: manual));
    final sw = Stopwatch()..start();
    _log.finest(() => 'TX $cmd');
    try {
      await transport.write(Uint8List.fromList(ascii.encode('$cmd\r')));
    } catch (e) {
      // Cable pulled / port gone: report it like a dead link so the
      // repository's reconnect logic takes over.
      if (identical(_waiting, w)) _waiting = null;
      _recovery = _recoverPrompt(boundary);
      consecutiveTimeouts++;
      _log.warning('write failed on $cmd: $e');
      _traffic.add(TrafficEntry(TrafficDir.error, 'write failed: $e', manual: manual));
      throw ElmException(ElmErrorKind.timeout, cmd, 'link closed');
    }
    if (!w.isCompleted) _armIdle(w);
    final hard = Timer(timeout * hardTimeoutFactor + searchingTimeout, () {
      if (!w.isCompleted) w.completeError(TimeoutException('total', timeout));
    });
    try {
      final text = await w.future;
      consecutiveTimeouts = 0;
      final ms = sw.elapsedMilliseconds;
      _log.finest(() {
        final body = text.trim();
        return body.isEmpty ? 'RX $cmd ($ms ms)' : 'RX $cmd ($ms ms)\n$body';
      });
      final shown = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
      if (shown.isNotEmpty) _traffic.add(TrafficEntry(TrafficDir.rx, shown, manual: manual));
      return text;
    } on TimeoutException {
      if (!_initialHandshake) _recovery = _recoverPrompt(boundary);
      consecutiveTimeouts++;
      _log.fine('timeout after ${sw.elapsedMilliseconds} ms (idle ${_idle.inMilliseconds} ms) on $cmd');
      _traffic.add(TrafficEntry(TrafficDir.error, 'timeout: $cmd', manual: manual));
      throw ElmException(ElmErrorKind.timeout, cmd);
    } finally {
      hard.cancel();
      _idleTimer?.cancel();
      _idleTimer = null;
      if (identical(_waiting, w)) _waiting = null;
      if (_recovery == null && identical(_promptBoundary, boundary)) _promptBoundary = null;
    }
  }

  /// Write a bare CR (wakes sleepy clones and ends any half-typed command),
  /// then let whatever it answers drain away.
  Future<void> _wake() async {
    if (!transport.isConnected) return;
    try {
      await transport.write(Uint8List.fromList(const [0x0D]));
    } catch (_) {
      return;
    }
    await Future<void>.delayed(wakeDelay);
    if (_waiting == null) _rx.clear();
  }

  /// ATZ with wake and retry: up to three tries with growing timeouts. Any
  /// prompt counts as alive; the banner text is not required.
  Future<List<String>> _handshake() async {
    await _wake();
    ElmException? last;
    for (var i = 0; i < 3; i++) {
      try {
        final lines = await send('ATZ', timeout: Duration(seconds: 5 + i), checkErrors: false);
        _log.fine('ATZ → ${lines.isEmpty ? '' : lines.join(' ')} (try ${i + 1})');
        return lines;
      } on ElmException catch (e) {
        if (e.kind != ElmErrorKind.timeout || !transport.isConnected) rethrow;
        last = e;
        _log.fine('ATZ → timeout (try ${i + 1})');
        if (i < 2) {
          _traffic.add(TrafficEntry(TrafficDir.info, 'No answer to ATZ, trying again (${i + 2}/3)…'));
          await _wake();
        }
      }
    }
    throw last ?? ElmException(ElmErrorKind.timeout, 'ATZ');
  }

  static const _retryKinds = {
    ElmErrorKind.stopped,
    ElmErrorKind.busBusy,
    ElmErrorKind.bufferFull,
    ElmErrorKind.lowVoltageReset,
    ElmErrorKind.unknownCommand,
    ElmErrorKind.timeout,
  };

  /// One bring-up setting. Resends once after STOPPED / BUS BUSY / LV RESET /
  /// `?` / a timeout, remembers commands the adapter rejects (and skips them
  /// next time), and only gives up on the link if it times out twice.
  Future<bool> _setting(String cmd, {Duration? timeout}) async {
    if (rejectedCommands.contains(cmd)) {
      _log.fine('$cmd → skipped (rejected before)');
      return false;
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final lines = await send(cmd, timeout: timeout);
        _log.fine('$cmd → ${lines.isEmpty ? '' : lines.first}');
        return true;
      } on ElmException catch (e) {
        _log.fine('$cmd → ${e.kind.name}${attempt == 0 ? '' : ' (again)'}');
        if (attempt == 0 && _retryKinds.contains(e.kind)) {
          await Future<void>.delayed(retryDelay);
          continue;
        }
        if (e.kind == ElmErrorKind.timeout) rethrow;
        if (e.kind == ElmErrorKind.unknownCommand) rejectedCommands.add(cmd);
        return false;
      }
    }
    return false;
  }

  /// The settings, in the order a well-behaved init applies them. ATD puts
  /// the chip back to defaults (which turns echo on again), so ATE0 follows.
  List<String> _settings({required bool conservative}) => [
        'ATE0',
        'ATE0', // twice: the first one is often eaten right after a reset
        'ATD',
        'ATE0',
        'ATL0',
        conservative ? 'ATS1' : 'ATS0',
        'ATH1',
        'ATM0',
        'ATAL',
        conservative ? 'ATAT0' : 'ATAT1',
        conservative ? 'ATST96' : 'ATST64',
      ];

  /// Standard bring-up: ATZ (with wake and retry), then echo off, defaults,
  /// linefeeds off, spaces off, headers on, memory off, long messages,
  /// adaptive timing, response timeout, protocol. [conservative] keeps
  /// spaces on with fixed, longer timing for adapters that misbehave.
  ///
  /// A car that does not answer is not an error: the result then has
  /// `carConnected == false` and [probeCar] can be called again later.
  Future<AdapterInfo> initialize({ObdProtocol? forceProtocol, bool conservative = false}) async {
    attach();
    _configured = false;
    _resetPending = false;
    _conservative = conservative;
    _shadow.clear();
    info = null;
    _traffic.add(TrafficEntry(TrafficDir.info, 'Initialising adapter…'));

    _initialHandshake = true;
    final List<String> z;
    try {
      z = await _handshake();
    } finally {
      _initialHandshake = false;
    }
    for (final c in _settings(conservative: conservative)) {
      await _setting(c);
    }
    headers = true;
    spacesOff = !conservative && !rejectedCommands.contains('ATS0');
    _selectedProtocol = forceProtocol ?? ObdProtocol.auto;
    protocol = _selectedProtocol;
    if (_selectedProtocol.terminalOnly) {
      for (final command in _selectedProtocol.busSetup) {
        await _requireBusSetting(command, (cmd) => send(cmd));
      }
    } else {
      final command = 'ATSP${_selectedProtocol.code}';
      if (!await _setting(command) && _selectedProtocol != ObdProtocol.auto) {
        throw _BusSetupException('Adapter rejected ${_selectedProtocol.description} ($command).');
      }
    }
    _configured = true;

    final version = (await send('ATI', checkErrors: false)).join(' ').trim();
    _log.fine('ATI → $version');
    var description = '';
    if (!rejectedCommands.contains('AT@1')) {
      try {
        description = (await send('AT@1', timeout: const Duration(seconds: 2))).join(' ').trim();
      } on ElmException catch (e) {
        if (e.kind == ElmErrorKind.unknownCommand) rejectedCommands.add('AT@1');
        description = '';
      }
    }
    double? voltage;
    try {
      voltage = parseVoltage((await send('ATRV')).join(' '));
    } on ElmException {
      voltage = null;
    }

    final clone = version.toUpperCase().contains('ELM327') &&
        (version.contains('v1.5') || version.contains('v2.1')) && description.isEmpty;
    info = AdapterInfo(
      version: version.isEmpty ? z.join(' ') : version,
      description: description,
      protocol: protocol,
      protocolText: protocol.terminalOnly ? protocol.description : '',
      voltage: voltage,
      isClone: clone,
      carConnected: false,
      terminalOnly: _selectedProtocol.terminalOnly,
    );

    // Standard OBD-II sessions use Mode 01 to check for a responding ECU.
    final car = await probeCar();
    _log.fine('adapter $version, ${description.isEmpty ? 'no @1' : description}, '
        '${voltage ?? '?'} V, protocol ${info!.protocol.code}/${info!.protocolText}, clone: $clone, '
        'car: ${car ? 'answering' : 'silent'}');
    return info!;
  }

  Future<void> _requireBusSetting(
    String command,
    Future<List<String>> Function(String) run,
  ) async {
    try {
      if ((await run(command)).any((line) => line.toUpperCase() == 'OK')) return;
    } on ElmException catch (error) {
      if (error.kind == ElmErrorKind.timeout) rethrow;
    }
    throw _BusSetupException('Adapter rejected ${_selectedProtocol.description} ($command).');
  }

  static const _carSilentKinds = {
    ElmErrorKind.unableToConnect,
    ElmErrorKind.noData,
    ElmErrorKind.busInit,
    ElmErrorKind.canError,
    ElmErrorKind.busError,
    ElmErrorKind.dataError,
    ElmErrorKind.feedbackError,
    ElmErrorKind.rxError,
    ElmErrorKind.stopped,
    ElmErrorKind.busBusy,
    ElmErrorKind.unknownCommand,
  };

  /// Ask the car for Mode 01 PID 00. True (and [protocol] set) when it
  /// answers; false when the adapter is fine but the car is silent (ignition
  /// off). Secondary buses skip the generic OBD-II request.
  Future<bool> probeCar({Duration timeout = const Duration(seconds: 12)}) async {
    if (_selectedProtocol.terminalOnly) return false;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await send('0100', timeout: timeout);
        final dpn = (await send('ATDPN', checkErrors: false)).join();
        final detected = ObdProtocol.fromDpn(dpn);
        final candidate = detected == ObdProtocol.auto ? protocol : detected;
        final messages = parseMessages(response, protocol: candidate, headers: headers);
        if (!messages.any((m) => m.data.length >= 6 && m.data[0] == 0x41 && m.data[1] == 0x00)) {
          info = info?.copyWith(carConnected: false);
          return false;
        }
        protocol = candidate;
        final dp = (await send('ATDP', checkErrors: false)).join(' ').trim();
        info = info?.copyWith(protocol: protocol, protocolText: dp, carConnected: true);
        return true;
      } on ElmException catch (e) {
        if (attempt == 0 && (e.kind == ElmErrorKind.stopped || e.kind == ElmErrorKind.busBusy)) {
          await Future<void>.delayed(retryDelay);
          continue;
        }
        if (e.kind == ElmErrorKind.timeout) {
          // Silent car or silent adapter? A quick AT command tells them apart.
          if (!transport.isConnected) rethrow;
          await send('ATRV', timeout: const Duration(seconds: 2), checkErrors: false);
          info = info?.copyWith(carConnected: false);
          return false;
        }
        if (_carSilentKinds.contains(e.kind)) {
          info = info?.copyWith(carConnected: false);
          return false;
        }
        rethrow;
      }
    }
    info = info?.copyWith(carConnected: false);
    return false;
  }

  /// Signs that the adapter reset behind our back: the ELM banner or
  /// "LV RESET" in an answer, the echo coming back after ATE0, or the user
  /// typing a reset in the terminal.
  bool _noticeReset(String cmd, String raw) {
    if (!_configured) return false;
    final c = cmd.toUpperCase().replaceAll(' ', '');
    if (c == 'ATZ' || c == 'ATD' || c == 'ATWS' || c == 'ATE1') {
      _resetPending = true; // takes effect before the next command
      return false;
    }
    final up = raw.toUpperCase();
    var reset = up.contains('LV RESET') ||
        (!c.startsWith('AT') && (up.contains('ELM327') || up.contains('ELM329')));
    if (!reset && !_echoStuck) {
      final first = raw.split(RegExp(r'[\r\n]+')).map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (first.toUpperCase().replaceAll(' ', '') == c) {
        final last = _lastReapply;
        if (last != null && DateTime.now().difference(last) < const Duration(seconds: 3)) {
          // Echo came straight back after restoring: this clone ignores ATE0.
          _echoStuck = true;
          _log.info('adapter keeps echoing despite ATE0; echo-based reset detection off');
        } else {
          reset = true;
        }
      }
    }
    if (reset) {
      silentResets++;
      _log.warning('adapter reset itself during $cmd; restoring settings');
      _traffic.add(TrafficEntry(TrafficDir.info, 'Adapter reset itself, restoring settings…'));
    }
    return reset;
  }

  /// Put the bring-up settings and the last bus settings back after a reset.
  Future<void> _reapply() async {
    _resetPending = false;
    _lastReapply = DateTime.now();
    final sp = protocol == ObdProtocol.auto ? _selectedProtocol.code : protocol.code;
    final cmds = [
      'ATE0',
      'ATL0',
      _conservative || !spacesOff ? 'ATS1' : 'ATS0',
      'ATH1',
      'ATAL',
      if (_selectedProtocol.terminalOnly) ...['ATM0', ..._selectedProtocol.busSetup] else 'ATSP$sp',
      for (final k in _shadowed)
        if (_shadow[k] != null) _shadow[k]!,
    ];
    for (final c in cmds) {
      if (_selectedProtocol.busSetup.contains(c)) {
        _resetPending = true;
        await _requireBusSetting(c, (cmd) async {
          final raw = await _exec(cmd, defaultTimeout);
          return cleanLines(raw, echo: cmd);
        });
        _resetPending = false;
        continue;
      }
      if (rejectedCommands.contains(c)) continue;
      try {
        await _exec(c, defaultTimeout);
      } on ElmException {
        // Best effort; the next real command shows whether the link is alive.
      }
    }
    _lastReapply = DateTime.now();
  }

  void _remember(String cmd) {
    final c = cmd.toUpperCase().replaceAll(' ', '');
    if (!c.startsWith('AT')) return;
    for (final k in _shadowed) {
      if (c.startsWith(k)) {
        _shadow[k] = c;
        return;
      }
    }
  }

  /// Send an OBD request (hex string such as "010C" or "0902") and return
  /// the reassembled messages from every responding ECU.
  Future<List<ObdMessage>> request(String hex, {Duration? timeout}) async {
    if (_selectedProtocol.terminalOnly) return const [];
    final lines = await send(hex, timeout: timeout);
    return parseMessages(lines, protocol: protocol, headers: headers);
  }

  Future<double?> readVoltage() async {
    try {
      return parseVoltage((await send('ATRV')).join(' '));
    } on ElmException {
      return null;
    }
  }

  Future<void> dispose() async {
    _linkUnusable = true;
    _finishPrompt(false);
    await _sub?.cancel();
    _sub = null;
    _idleTimer?.cancel();
    await _traffic.close();
  }
}

double? parseVoltage(String s) {
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*V?', caseSensitive: false).firstMatch(s);
  return m == null ? null : double.tryParse(m.group(1)!);
}

