import 'package:obd_core/obd_core.dart';

/// A bare TP2.0 tester for driving [Tp20SimBus] in tests: opens a channel,
/// sends KWP requests as TP2.0 frames, ACKs and reassembles the answers.
/// Written separately from the simulator so the two don't share mistakes;
/// the byte layouts it expects come from the real traces.
class Tp20TestTester {
  Tp20TestTester(this.bus, this.logical, {this.blockSize = 0x0F});
  final Tp20SimBus bus;
  final int logical;
  final int blockSize;

  int? txId; // we send on (0x740 for the CC engine)
  int? rxId; // the module sends on (0x300)
  int _seq = 0;
  int? _expect; // next module sequence number we expect
  List<int>? setupReply;
  List<int>? paramsReply;

  /// Module first-frame header bytes of every reply, in order.
  final replyHeaders = <int>[];

  /// Frame count of every reply.
  final replyFrames = <int>[];

  bool open() {
    final r = bus.send(CanFrame(0x200, [logical, 0xC0, 0x00, 0x10, 0x00, 0x03, 0x01]));
    final ok = r.where((f) => f.id == 0x200 + logical && f.data.length == 7 && f.data[1] == 0xD0).toList();
    if (ok.isEmpty) return false;
    final d = ok.single.data;
    setupReply = d;
    rxId = d[2] | (d[3] & 0x07) << 8;
    txId = d[4] | (d[5] & 0x07) << 8;
    final p = bus.send(CanFrame(txId!, [0xA0, blockSize, 0x8A, 0xFF, 0x32, 0xFF]));
    paramsReply = p.isEmpty ? null : p.single.data;
    _seq = 0;
    _expect = null;
    return true;
  }

  /// Send [payload]; returns the module's reassembled answer (null = none).
  List<int>? request(List<int> payload, {bool wantAck = true}) {
    final frames = <List<int>>[];
    final first = [payload.length >> 8, payload.length & 0xFF, ...payload.take(5)];
    frames.add(first);
    for (var i = 5; i < payload.length; i += 7) {
      frames.add(payload.sublist(i, (i + 7).clamp(0, payload.length)));
    }
    var got = <CanFrame>[];
    for (var i = 0; i < frames.length; i++) {
      final last = i == frames.length - 1;
      final op = last ? (wantAck ? 0x1 : 0x3) : 0x2;
      got = bus.send(CanFrame(txId!, [op << 4 | _seq, ...frames[i]]));
      _seq = (_seq + 1) & 0x0F;
      if (!last && got.isNotEmpty) throw StateError('module answered mid-request: $got');
    }
    final ack = got.where((f) => f.data.length == 1 && f.data[0] >> 4 == 0xB).toList();
    if (wantAck && (ack.length != 1 || ack.single.data[0] & 0x0F != _seq)) {
      throw StateError('expected ACK B${_seq.toRadixString(16)}, got $got');
    }
    final data = got.where((f) => !(f.data.length == 1 && f.data[0] >> 4 == 0xB)).toList();
    return _collect(data);
  }

  /// Every message of the last answer (a module can send a chain).
  List<List<int>> lastMessages = const [];

  List<int>? _collect(List<CanFrame> incoming) {
    final queue = [...incoming];
    var out = <int>[];
    int? len;
    var more = false;
    final messages = <List<int>>[];
    var frames = 0;
    while (true) {
      if (queue.isEmpty) return frames == 0 ? null : throw StateError('reply cut short after $frames frames');
      final f = queue.removeAt(0);
      if (f.id != rxId) throw StateError('reply on ${f.id.toRadixString(16)}');
      final op = f.data[0] >> 4, seq = f.data[0] & 0x0F;
      if (_expect != null && seq != _expect) throw StateError('module seq $seq, expected $_expect');
      _expect = (seq + 1) & 0x0F;
      if (len == null) {
        if (messages.isEmpty) replyHeaders.add(f.data[0]);
        len = ((f.data[1] & 0x7F) << 8) | f.data[2];
        more = f.data[1] & 0x80 != 0;
        out.addAll(f.data.skip(3));
      } else {
        out.addAll(f.data.skip(1));
      }
      frames++;
      if (op == 0x0 || op == 0x1) {
        final more = bus.send(CanFrame(txId!, [0xB0 | _expect!]));
        queue.addAll(more);
      }
      if (op == 0x1 || op == 0x3) {
        messages.add(out.take(len).toList());
        if (more) {
          out = <int>[];
          len = null;
          continue;
        }
        replyFrames.add(frames);
        if (queue.isNotEmpty) throw StateError('frames after the last one: $queue');
        lastMessages = messages;
        return messages.first;
      }
    }
  }

  List<int> channelTest() => bus.send(CanFrame(txId!, const [0xA3])).single.data;

  List<int> close() => bus.send(CanFrame(txId!, const [0xA8])).single.data;
}
