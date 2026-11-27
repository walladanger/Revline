import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../log/rev_log.dart';
import '../transport.dart';
import 'elm_response.dart';
import 'protocols.dart';

final _log = RevLog.of('elm');

enum TrafficDir { tx, rx, info, error }

class TrafficEntry {
  TrafficEntry(this.dir, this.text) : at = DateTime.now();
  final TrafficDir dir;
  final String text;
  final DateTime at;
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
}

/// Serialised command/response conversation with an ELM327-family adapter.
///
/// Exactly one command is in flight at a time. A response is everything the
/// adapter prints until its `>` prompt.
class ElmSession {
  ElmSession(this.transport, {this.defaultTimeout = const Duration(seconds: 4)});

  final ObdTransport transport;
  final Duration defaultTimeout;

  final _traffic = StreamController<TrafficEntry>.broadcast();
  Stream<TrafficEntry> get traffic => _traffic.stream;

  StreamSubscription<Uint8List>? _sub;
  final _rx = StringBuffer();
  Completer<String>? _waiting;
  Future<void> _chain = Future.value();

  ObdProtocol protocol = ObdProtocol.auto;
  bool headers = true;
  AdapterInfo? info;

  /// Number of consecutive timeouts; the repository uses this to detect a
  /// silently dead link (common with flaky BLE clones).
  int consecutiveTimeouts = 0;

  void attach() {
    _sub ??= transport.incoming.listen(_onBytes, onError: (Object e) {
      _traffic.add(TrafficEntry(TrafficDir.error, '$e'));
      _waiting?.completeError(e);
    });
    transport.done.then((_) {
      final w = _waiting;
      if (w != null && !w.isCompleted) {
        w.completeError(ElmException(ElmErrorKind.timeout, '', 'link closed'));
      }
    });
  }

  void _onBytes(Uint8List bytes) {
    for (final b in bytes) {
      if (b == 0x3E /* > */) {
        final text = _rx.toString();
        _rx.clear();
        final w = _waiting;
        if (w != null && !w.isCompleted) w.complete(text);
      } else if (b != 0) {
        _rx.writeCharCode(b);
      }
    }
  }

  /// Send [cmd] and return the cleaned response lines.
  /// Throws [ElmException] for adapter error responses and timeouts.
  Future<List<String>> send(String cmd, {Duration? timeout, bool checkErrors = true}) {
    final result = Completer<List<String>>();
    _chain = _chain.then((_) async {
      try {
        final raw = await _exec(cmd, timeout ?? defaultTimeout);
        final lines = cleanLines(raw, echo: cmd);
        if (checkErrors) throwIfError(lines, cmd);
        result.complete(lines);
      } catch (e, st) {
        result.completeError(e, st);
      }
    });
    return result.future;
  }

  /// Raw text for the terminal: never throws on adapter errors.
  Future<String> sendRaw(String cmd, {Duration? timeout}) async {
    try {
      final lines = await send(cmd, timeout: timeout, checkErrors: false);
      return lines.join('\n');
    } on ElmException catch (e) {
      return e.kind == ElmErrorKind.timeout ? '(timeout)' : e.raw;
    }
  }

  Future<String> _exec(String cmd, Duration timeout) async {
    if (!transport.isConnected) {
      throw ElmException(ElmErrorKind.timeout, cmd, 'not connected');
    }
    _rx.clear();
    final w = _waiting = Completer<String>();
    // If the link drops later, attach() fails this waiter. Nobody may be
    // listening by then (the write failed, or we timed out), and that must
    // not surface as an unhandled error.
    w.future.ignore();
    _traffic.add(TrafficEntry(TrafficDir.tx, cmd));
    final sw = Stopwatch()..start();
    _log.finest(() => 'TX $cmd');
    try {
      await transport.write(Uint8List.fromList(ascii.encode('$cmd\r')));
    } catch (e) {
      // Cable pulled / port gone: report it like a dead link so the
      // repository's reconnect logic takes over.
      if (identical(_waiting, w)) _waiting = null;
      consecutiveTimeouts++;
      _log.warning('write failed on $cmd: $e');
      _traffic.add(TrafficEntry(TrafficDir.error, 'write failed: $e'));
      throw ElmException(ElmErrorKind.timeout, cmd, 'link closed');
    }
    try {
      final text = await w.future.timeout(timeout);
      consecutiveTimeouts = 0;
      final ms = sw.elapsedMilliseconds;
      _log.finest(() {
        final body = text.trim();
        return body.isEmpty ? 'RX $cmd ($ms ms)' : 'RX $cmd ($ms ms)\n$body';
      });
      final shown = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
      if (shown.isNotEmpty) _traffic.add(TrafficEntry(TrafficDir.rx, shown));
      return text;
    } on TimeoutException {
      consecutiveTimeouts++;
      _log.fine('timeout after ${timeout.inMilliseconds} ms on $cmd');
      _traffic.add(TrafficEntry(TrafficDir.error, 'timeout: $cmd'));
      throw ElmException(ElmErrorKind.timeout, cmd);
    } finally {
      if (identical(_waiting, w)) _waiting = null;
    }
  }

  /// Standard bring-up. Leaves the adapter in: echo off, linefeeds off,
  /// spaces on, headers on, adaptive timing, automatic protocol.
  Future<AdapterInfo> initialize({ObdProtocol? forceProtocol}) async {
    attach();
    _traffic.add(TrafficEntry(TrafficDir.info, 'Initialising adapter…'));
    // ATZ resets; some clones need a moment and print garbage first.
    // Same as [send], plus one FINE line per bring-up step.
    Future<List<String>> step(String cmd, {Duration? timeout, bool checkErrors = true}) async {
      try {
        final lines = await send(cmd, timeout: timeout, checkErrors: checkErrors);
        _log.fine('$cmd → ${lines.isEmpty ? '' : lines.first}');
        return lines;
      } on ElmException catch (e) {
        _log.fine('$cmd → ${e.kind.name}');
        rethrow;
      }
    }

    final z = await step('ATZ', timeout: const Duration(seconds: 5), checkErrors: false);
    await step('ATE0', checkErrors: false);
    await step('ATL0', checkErrors: false);
    await step('ATS1', checkErrors: false);
    await step('ATH1', checkErrors: false);
    headers = true;
    await step('ATAT1', checkErrors: false);
    await step('ATSP${(forceProtocol ?? ObdProtocol.auto).code}', checkErrors: false);

    final version = (await step('ATI', checkErrors: false)).join(' ').trim();
    var description = '';
    try {
      description = (await step('AT@1', timeout: const Duration(seconds: 2))).join(' ').trim();
    } on ElmException {
      description = '';
    }
    double? voltage;
    try {
      voltage = parseVoltage((await step('ATRV')).join(' '));
    } on ElmException {
      voltage = null;
    }

    // Trigger the protocol search with a request every car must answer.
    await step('0100', timeout: const Duration(seconds: 12));
    final dpn = (await step('ATDPN', checkErrors: false)).join();
    protocol = ObdProtocol.fromDpn(dpn);
    final dp = (await step('ATDP', checkErrors: false)).join(' ').trim();

    final clone = (version.contains('v1.5') || version.contains('v2.1')) && description.isEmpty;
    _log.fine('adapter $version, ${description.isEmpty ? 'no @1' : description}, '
        '${voltage ?? '?'} V, protocol $dpn/$dp, clone: $clone');
    return info = AdapterInfo(
      version: version.isEmpty ? z.join(' ') : version,
      description: description,
      protocol: protocol,
      protocolText: dp,
      voltage: voltage,
      isClone: clone,
    );
  }

  /// Send an OBD request (hex string such as "010C" or "0902") and return
  /// the reassembled messages from every responding ECU.
  Future<List<ObdMessage>> request(String hex, {Duration? timeout}) async {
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
    await _sub?.cancel();
    _sub = null;
    await _traffic.close();
  }
}

double? parseVoltage(String s) {
  final m = RegExp(r'(\d+(?:\.\d+)?)\s*V?', caseSensitive: false).firstMatch(s);
  return m == null ? null : double.tryParse(m.group(1)!);
}
