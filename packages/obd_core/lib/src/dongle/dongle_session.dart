import 'dart:async';
import 'dart:typed_data';

import '../log/rev_log.dart';
import '../transport.dart';
import 'framing.dart';

final _log = RevLog.of('ble');

/// Transport protocols the dongle understands, selected with SetProtocol
/// (`0x20`). Ids are the ASCII hex string used in the command payload.
enum DongleProtocol {
  null_('00'),
  can('01'),
  isoTp('02'),
  tp20('03'),
  tp16('04'),
  kLine('05'),
  isoTpObd2('06'),
  autoDetect('07');

  const DongleProtocol(this.id);
  final String id;
}

/// A non-zero status byte in a command response, or a link-level error.
class DongleException implements Exception {
  DongleException(this.status, [this.context = '']);

  /// The status byte returned by the dongle (byte 1 of a `0x20/0x21/0x22`
  /// response), or -1 for a timeout / closed link.
  final int status;
  final String context;

  @override
  String toString() {
    final base = 'Dongle error 0x${status.toRadixString(16).padLeft(2, '0').toUpperCase()}';
    return context.isEmpty ? base : '$base ($context)';
  }
}

class DongleTimeout extends DongleException {
  DongleTimeout([String context = '']) : super(-1, context);
  @override
  String toString() => 'Dongle timeout${context.isEmpty ? '' : ' ($context)'}';
}

/// Bytes arrived over Bluetooth, but none acknowledged the native command.
/// This is distinct from a silent radio or a vehicle that did not answer.
class DongleProtocolMismatch extends DongleTimeout {
  DongleProtocolMismatch(this.command, this.receivedFrames) : super(command);

  final String command;
  final List<String> receivedFrames;

  @override
  String toString() => 'Bluetooth connected, but the dongle did not acknowledge '
      'Revline\'s native protocol ($command). Received: ${receivedFrames.join('; ')}. '
      'Native compatibility has not been verified for this response.';
}

/// A UDS/KWP negative response (`7F <sid> <nrc>`), surfaced for the caller
/// to inspect instead of being thrown as a generic error.
class DongleNegativeResponse implements Exception {
  DongleNegativeResponse(this.sid, this.nrc);
  final int sid;
  final int nrc;

  bool get isBusy => nrc == 0x78;
  @override
  String toString() =>
      'Negative response SID 0x${sid.toRadixString(16)} NRC 0x${nrc.toRadixString(16).padLeft(2, '0')}';
}

/// Command-layer session for a binary-framed BLE dongle.
///
/// Command flow:
///   SetProtocol  -> `0x20 <id>`            -> `0x20 <status>`
///   SendRequest  -> `0x21 <len_lo> <len_hi> <data>` -> `0x21 <status> <len_lo> <len_hi> <data>`
///   IoControl    -> `0x22 <sub> <data>`    -> `0x22 <status> <data>`
///
/// The dongle handles the ISO-TP / TP2.0 / K-line transport and CAN framing;
/// this layer only speaks the framed byte protocol above the transport.
class DongleSession {
  DongleSession(this.transport, {this.defaultTimeout = const Duration(seconds: 5)});

  final ObdTransport transport;
  final Duration defaultTimeout;

  final _assembler = ObdFrameAssembler();
  StreamSubscription<Uint8List>? _sub;

  /// One exchange in flight at a time; the predicate decides which decoded
  /// payload belongs to it. Frames that arrive with no matching pending
  /// request are buffered here (e.g. a busy NRC followed by the real answer in
  /// the same BLE notification).
  Completer<List<int>>? _pending;
  bool Function(List<int>)? _pendingAccept;
  final _rxQueue = <List<int>>[];
  Future<void> _chain = Future.value();
  final _recentFrames = <String>[];
  int _receivedFrames = 0;
  bool _closed = false;

  /// Requests in a row that got no answer. Reset by any answer, so a
  /// dongle that stays connected over BLE but stops answering is noticed
  /// (the repository drops the link after 3).
  int consecutiveTimeouts = 0;

  /// Frames whose CRC did not match. They are still used, as the vendor app
  /// does; the count and the first one go to the debug log, so a real dongle
  /// shows whether the CRC can be trusted before it is ever enforced.
  int crcMismatches = 0;

  /// Attach to the transport's byte stream. Idempotent.
  void attach() {
    if (_closed) throw StateError('Dongle session closed');
    if (_sub != null) return;
    _sub = transport.incoming.listen(_onBytes, onError: (Object e) {
      final p = _pending;
      if (p != null && !p.isCompleted) p.completeError(e);
    });
    transport.done.then((_) => _failPending('link closed'));
  }

  void _failPending(String why) {
    final p = _pending;
    if (p != null && !p.isCompleted) p.completeError(DongleTimeout(why));
  }

  void _onBytes(Uint8List bytes) {
    for (final raw in _assembler.feed(bytes)) {
      _receivedFrames++;
      _recentFrames.add(raw.take(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' '));
      if (_recentFrames.length > 4) _recentFrames.removeAt(0);
      final decoded = obdDecodeFrame(raw, verifyCrc: true);
      if (decoded == null) continue;
      if (!decoded.crcOk) {
        crcMismatches++;
        if (crcMismatches == 1 || crcMismatches % 100 == 0) {
          _log.warning('dongle frame CRC mismatch #$crcMismatches (used anyway): '
              '${raw.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
        }
      }
      final payload = decoded.payload.toList();
      final p = _pending;
      if (p != null && !p.isCompleted && (_pendingAccept?.call(payload) ?? true)) {
        p.complete(payload);
      } else {
        // Unsolicited or incompatible traffic must not grow without bound.
        if (_rxQueue.length >= 32) _rxQueue.removeAt(0);
        _rxQueue.add(payload);
      }
    }
  }

  /// Serialise a command so only one is ever in flight.
  Future<T> _locked<T>(Future<T> Function() body) {
    final result = _chain.then((_) => body());
    _chain = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<List<int>> _wait(bool Function(List<int>) accept, Duration timeout) async {
    if (_closed || !transport.isConnected) throw DongleTimeout('link closed');
    // Serve a buffered matching payload first (e.g. a response that arrived
    // together with the busy NRC we just consumed).
    final idx = _rxQueue.indexWhere(accept);
    if (idx >= 0) {
      consecutiveTimeouts = 0;
      return _rxQueue.removeAt(idx);
    }

    final c = Completer<List<int>>();
    _pending = c;
    _pendingAccept = accept;
    try {
      final answer = await c.future.timeout(timeout);
      consecutiveTimeouts = 0;
      return answer;
    } on TimeoutException {
      consecutiveTimeouts++;
      throw DongleTimeout();
    } finally {
      if (identical(_pending, c)) {
        _pending = null;
        _pendingAccept = null;
      }
    }
  }

  Future<void> _write(List<int> command) {
    if (_closed || !transport.isConnected) {
      throw DongleTimeout('not connected');
    }
    return transport.write(obdFrame(command));
  }

  /// Select the transport protocol. Completes when the dongle acknowledges
  /// with `[0x20][0x00]`.
  Future<void> setProtocol(DongleProtocol protocol, {Duration? timeout}) {
    return _locked(() async {
      final before = _receivedFrames;
      await _write([0x20, int.parse(protocol.id, radix: 16)]);
      late final List<int> resp;
      try {
        resp = await _wait((p) => p.length >= 2 && p[0] == 0x20, timeout ?? defaultTimeout);
      } on DongleTimeout {
        if (!_closed && transport.isConnected && _receivedFrames > before) {
          final replies = List<String>.unmodifiable(_recentFrames.skip(
              _recentFrames.length > _receivedFrames - before ? _recentFrames.length - (_receivedFrames - before) : 0));
          _log.warning('native SetProtocol received an unrecognized reply: ${replies.join('; ')}');
          throw DongleProtocolMismatch('SetProtocol', replies);
        }
        rethrow;
      }
      final status = resp.length >= 2 ? resp[1] : -1;
      if (status != 0) throw DongleException(status, 'SetProtocol');
    });
  }

  /// Send an IoControl command. Returns the response data after the
  /// `[0x22][status]` header (empty on a bare acknowledgement).
  Future<List<int>> ioControl(int sub, List<int> data, {Duration? timeout}) {
    return _locked(() async {
      await _write([0x22, sub, ...data]);
      final resp = await _wait((p) => p.length >= 2 && p[0] == 0x22, timeout ?? defaultTimeout);
      final status = resp[1];
      if (status != 0) throw DongleException(status, 'IoControl 0x$sub');
      return resp.length > 2 ? resp.sublist(2) : const [];
    });
  }

  /// Send a diagnostic request ([request] is the raw UDS/KWP service bytes,
  /// e.g. `[0x22, 0x06, 0x00]`). Returns the response data (the bytes after
  /// the `[0x21][status][len_lo][len_hi]` header).
  ///
  /// A busy negative response (`7F <sid> 78`) is swallowed and the wait is
  /// extended to 30 s before the request is declared timed out.
  Future<List<int>> sendRequest(List<int> request, {Duration? timeout}) {
    return _locked(() async {
      final cmd = [0x21, request.length & 0xFF, (request.length >> 8) & 0xFF, ...request];
      await _write(cmd);

      var deadline = DateTime.now().add(timeout ?? defaultTimeout);
      while (DateTime.now().isBefore(deadline)) {
        final resp = await _wait((p) => p.length >= 1 && p[0] == 0x21,
            deadline.difference(DateTime.now()));
        final status = resp.length >= 2 ? resp[1] : -1;
        if (status != 0) throw DongleException(status, 'SendRequest');
        final data = resp.length > 4 ? resp.sublist(4) : const <int>[];
        if (data.length >= 3 && data[0] == 0x7F && data[2] == 0x78) {
          deadline = DateTime.now().add(const Duration(seconds: 30));
          continue;
        }
        return data;
      }
      throw DongleTimeout('SendRequest');
    });
  }

  /// Stop listening. A request still waiting fails at once instead of
  /// running into its timeout.
  Future<void> dispose() async {
    _closed = true;
    _failPending('session closed');
    await _sub?.cancel();
    _sub = null;
    _assembler.reset();
    _rxQueue.clear();
    _recentFrames.clear();
  }
}

