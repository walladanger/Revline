import 'dart:async';

import '../demo/tp20_sim.dart';
import '../log/rev_log.dart';
import 'can_port.dart';

final _log = RevLog.of('modules');

enum Tp20Error {
  /// The module refused the channel (`D6`–`D8` on 0x2xx).
  setupRefused,

  /// The module opened the channel but never answered the parameters.
  noParameters,

  /// No answer (or no complete answer) to a request.
  timeout,

  /// A frame arrived out of sequence.
  sequence,

  /// The module closed the channel (`A8`) or stopped answering the channel test.
  closed,

  /// The adapter can't do what TP2.0 needs (raw CAN, receive filters).
  adapter,
}

class Tp20Exception implements Exception {
  Tp20Exception(this.kind, this.message);
  final Tp20Error kind;
  final String message;
  @override
  String toString() => 'TP2.0 ${kind.name}: $message';
}

/// The tester side of one VW TP2.0 channel (KWP2000 on 11-bit CAN).
///
/// The rules, as the iCarsoft VCI and the owner's CC engine did them in the
/// traces (`docs/research/icarsoft-vci-traces.md`):
/// * Setup: `<logical> C0 00 10 00 03 01` on 0x200; the module answers on
///   0x200 + logical with `00 D0 <rx lo> <rx hi> <tx lo> <tx hi> 01`:
///   we listen on rx (0x300) and send on tx (0x740 for the CC engine).
/// * Parameters: `A0 0F 8A FF 32 FF` → `A1 …`. Channel test `A3` → `A1 …`.
///   `A8` disconnects.
/// * Data frames: first frame `<op|seq> <len hi> <len lo>` + 5 bytes, then 7
///   bytes per frame. op 2 = more follow, 0 = more follow and ACK please
///   (block end), 1 = last and ACK please, 3 = last. ACK = `B<next seq>`.
///
/// Built so a slow link (an ELM327 over BLE answers in ~150 ms) still works:
/// a frame the module sent twice (it repeats when our ACK is late) is
/// skipped and ACKed again, and an answer that stops short is fetched with a
/// channel test (`A3`), which the module answers along with whatever it still
/// had to send. `7F <sid> 78` (response pending) waits for the real answer.
class Tp20Channel {
  Tp20Channel(
    this.port,
    this.logical, {
    this.testerRx = 0x300,
    this.parameters = const [0xA0, 0x0F, 0x8A, 0xFF, 0x32, 0xFF],
    this.pendingTimeout = const Duration(seconds: 6),
    this.maxPolls = 6,
    this.keepAliveAfter = const Duration(milliseconds: 600),
    this.onFrame,
  });

  final CanPort port;

  /// Destination byte in the setup frame (e.g. 0x01 engine, 0x19 CC parking brake).
  final int logical;

  /// The id we ask the module to send on.
  final int testerRx;

  /// Our `A0` parameters: block size 15, T1 100 ms, T3 5 ms (as the VCI sent).
  final List<int> parameters;

  /// How long `7F xx 78` (response pending) may keep us waiting.
  final Duration pendingTimeout;

  /// Channel tests sent in a row while waiting for frames that don't come.
  final int maxPolls;

  /// A request after this much quiet sends a channel test first (the VCI
  /// sends one every 300 ms; modules drop an idle channel after about 1 s).
  final Duration keepAliveAfter;

  /// Every frame sent (true) and received (false), for the debug log / tests.
  final void Function(bool fromTester, CanFrame frame)? onFrame;

  int? txId; // we send on
  int? rxId; // we listen on
  List<int>? setupReply;
  List<int>? parametersReply;
  int _seq = 0;
  int? _moduleNext;
  final _idle = Stopwatch();

  bool get isOpen => txId != null;

  /// Block size the module accepts from us (byte 1 of its `A1`).
  int get _blockSize => (parametersReply != null && parametersReply!.length > 1 && parametersReply![1] > 0)
      ? parametersReply![1]
      : 15;

  Future<List<CanFrame>> _x(CanFrame f, {int? listen, bool any2xx = false}) async {
    onFrame?.call(true, f);
    final got = await port.exchange(f, listenId: listen ?? rxId!, listenAny2xx: any2xx);
    for (final g in got) {
      onFrame?.call(false, g);
    }
    _idle
      ..reset()
      ..start();
    return got;
  }

  /// Opens the channel. False when nothing answers (module not fitted).
  Future<bool> open() async {
    final reply = 0x200 + logical;
    final got = await _x(
      CanFrame(0x200, [logical, 0xC0, 0x00, 0x10, testerRx & 0xFF, testerRx >> 8, 0x01]),
      listen: reply,
      any2xx: true,
    );
    final mine = got.where((f) => f.id == reply && f.data.length == 7).toList();
    if (mine.isEmpty) {
      _log.fine('TP2.0 0x${_h(logical)}: no answer to channel setup');
      return false;
    }
    final d = mine.first.data;
    if (d[1] != 0xD0) {
      throw Tp20Exception(Tp20Error.setupRefused, 'module 0x${_h(logical)} answered ${tp20Hex(d)}');
    }
    setupReply = d;
    rxId = d[2] | (d[3] & 0x07) << 8;
    txId = d[4] | (d[5] & 0x07) << 8;
    _seq = 0;
    _moduleNext = null;
    _leftover.clear();
    final p = await _x(CanFrame(txId!, parameters));
    final a1 = p.where((f) => f.data.isNotEmpty && f.data[0] == 0xA1).toList();
    if (a1.isEmpty) {
      txId = null;
      throw Tp20Exception(Tp20Error.noParameters, 'module 0x${_h(logical)} opened a channel but sent no parameters');
    }
    parametersReply = a1.first.data;
    _log.fine('TP2.0 0x${_h(logical)}: channel open, tester ${_h3(txId!)} → module, module ${_h3(rxId!)} → tester, '
        'parameters ${tp20Hex(parametersReply!)}');
    return true;
  }

  /// Channel test (`A3`); throws [Tp20Error.closed] if the module is gone.
  Future<void> keepAlive() async {
    _requireOpen();
    final got = await _x(CanFrame(txId!, const [0xA3]));
    if (got.any((f) => f.data.length == 1 && f.data[0] == 0xA8) || !got.any((f) => f.data.isNotEmpty && f.data[0] == 0xA1)) {
      txId = null;
      throw Tp20Exception(Tp20Error.closed, 'module 0x${_h(logical)} did not answer the channel test');
    }
  }

  /// Every message of the last answer: more than one when the module sent a
  /// chain (length bit 7 = another message follows), e.g. the CC comfort
  /// module's `1A 9B` with its sub-modules' identifications after its own.
  List<List<int>> lastReplies = const [];

  /// Sends one KWP2000 (or UDS-on-TP2.0) request and returns the answer
  /// (its first message, see [lastReplies]), negative answers (`7F …`)
  /// included, `7F xx 78` excepted.
  Future<List<int>> request(List<int> payload) async {
    _requireOpen();
    if (payload.isEmpty) throw ArgumentError('empty request');
    if (_idle.isRunning && _idle.elapsed > keepAliveAfter) await keepAlive();
    final chunks = <List<int>>[
      [payload.length >> 8 & 0x7F, payload.length & 0xFF, ...payload.take(5)],
    ];
    for (var i = 5; i < payload.length; i += 7) {
      chunks.add(payload.sublist(i, i + 7 > payload.length ? payload.length : i + 7));
    }
    // frames left over from the last answer (a repeat that came after it was complete)
    var incoming = <CanFrame>[..._leftover];
    _leftover.clear();
    for (var i = 0; i < chunks.length; i++) {
      final last = i == chunks.length - 1;
      final blockEnd = !last && (i + 1) % _blockSize == 0;
      final op = last ? 0x1 : (blockEnd ? 0x0 : 0x2);
      final got = await _x(CanFrame(txId!, [op << 4 | _seq, ...chunks[i]]));
      _seq = (_seq + 1) & 0x0F;
      if (blockEnd && !got.any((f) => _isAck(f))) {
        throw Tp20Exception(Tp20Error.timeout, 'no ACK after block of ${i + 1} frames');
      }
      incoming = [...incoming, ...got];
    }
    return _readReply(incoming);
  }

  bool _isAck(CanFrame f) => f.data.length == 1 && f.data[0] >> 4 == 0xB;

  Future<List<int>> _readReply(List<CanFrame> first) async {
    final queue = [...first];
    final deadline = Stopwatch()..start();
    var polls = 0;
    var pending = false; // the module said 7F xx 78: keep asking until pendingTimeout
    var msg = <int>[];
    int? len;
    var more = false; // length bit 7: another message follows this one
    final chain = <List<int>>[];
    while (true) {
      if (queue.isEmpty) {
        if (polls >= maxPolls && !(pending && deadline.elapsed < pendingTimeout)) {
          throw Tp20Exception(Tp20Error.timeout,
              len == null ? 'no answer from 0x${_h(logical)}' : 'answer from 0x${_h(logical)} stopped after ${msg.length} of $len bytes');
        }
        polls++;
        queue.addAll(await _x(CanFrame(txId!, const [0xA3])));
        continue;
      }
      final f = queue.removeAt(0);
      if (f.id != rxId || f.data.isEmpty) continue;
      final b0 = f.data[0];
      if (b0 == 0xA8) {
        txId = null;
        throw Tp20Exception(Tp20Error.closed, 'module 0x${_h(logical)} closed the channel');
      }
      final op = b0 >> 4;
      if (op > 0x3) continue; // ACK (Bx), A1 parameters, A3 …
      final seq = b0 & 0x0F;
      if (_moduleNext != null && seq != _moduleNext) {
        if (seq == ((_moduleNext! - 1) & 0x0F)) {
          // a repeat: our ACK was late. Skip it, ACK again if it asked.
          if (op == 0x0 || op == 0x1) queue.addAll(await _x(CanFrame(txId!, [0xB0 | _moduleNext!])));
          continue;
        }
        throw Tp20Exception(Tp20Error.sequence, 'frame ${_h(b0)} from 0x${_h(logical)}, expected sequence $_moduleNext');
      }
      _moduleNext = (seq + 1) & 0x0F;
      polls = 0;
      if (len == null) {
        if (f.data.length < 3) throw Tp20Exception(Tp20Error.sequence, 'short first frame ${tp20Hex(f.data)}');
        len = ((f.data[1] & 0x7F) << 8) | f.data[2];
        more = f.data[1] & 0x80 != 0;
        msg = [...f.data.skip(3)];
      } else {
        msg.addAll(f.data.skip(1));
      }
      if (op == 0x0 || op == 0x1) {
        queue.addAll(await _x(CanFrame(txId!, [0xB0 | _moduleNext!])));
      }
      if (op == 0x1 || op == 0x3) {
        final reply = msg.take(len).toList();
        if (reply.length == 3 && reply[0] == 0x7F && reply[2] == 0x78) {
          pending = true;
          polls = 0;
          len = null;
          msg = [];
          if (deadline.elapsed > pendingTimeout) {
            throw Tp20Exception(Tp20Error.timeout, 'module 0x${_h(logical)} kept answering "response pending"');
          }
          continue;
        }
        chain.add(reply);
        if (more) {
          len = null;
          msg = [];
          continue;
        }
        _leftover.addAll(queue);
        lastReplies = List.unmodifiable(chain);
        return chain.first;
      }
    }
  }

  final _leftover = <CanFrame>[];

  /// KWP2000 StopCommunication (`82`, optional) and disconnect (`A8`).
  Future<void> close({bool stopCommunication = true}) async {
    if (!isOpen) return;
    try {
      if (stopCommunication) await request(const [0x82]);
    } on Tp20Exception {
      // the disconnect below still goes out
    }
    if (isOpen) await _x(CanFrame(txId!, const [0xA8]));
    txId = null;
  }

  void _requireOpen() {
    if (!isOpen) throw StateError('TP2.0 channel to 0x${_h(logical)} is not open');
  }
}

String _h(int b) => b.toRadixString(16).toUpperCase().padLeft(2, '0');
String _h3(int b) => b.toRadixString(16).toUpperCase().padLeft(3, '0');
