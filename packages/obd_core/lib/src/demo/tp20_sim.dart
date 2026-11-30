/// A software VW TP2.0 control module (KWP2000 on 11-bit CAN, 500 kbit/s),
/// frame for frame, for tests and the demo car.
///
/// Built from iCarsoft VCI traces of the owner's 2014 VW CC engine
/// (06J906027GP, logical 0x01) and the TP2.0 modules of his 2014 Audi A5,
/// see `test/fixtures/vag_tp20_*.json*`. What the traces fix:
///
/// * Channel setup: tester → 0x200 `<logical> C0 00 10 00 03 01` (ECU picks
///   its receive id, sends on 0x300); module → 0x200+logical
///   `00 D0 00 03 <rxLo> <rxHi> 01`, e.g. `00 D0 00 03 40 07 01` = tester
///   sends on 0x740, listens on 0x300. A module that isn't fitted is silent.
/// * Parameters: tester `A0 0F 8A FF 32 FF` → module `A1 0F 8A FF 4A FF`
///   (block size 15, T1 100 ms, T3 the module's own). `A3` (channel test,
///   every 300 ms from the VCI) gets the same `A1` answer; `A8` closes.
/// * Data: first frame `<op|seq> <lenHi> <lenLo>` + 5 bytes, then 7 bytes per
///   frame. op 0x2 = more follow, 0x0 = more follow + ACK wanted (end of a
///   block), 0x1 = last + ACK wanted, 0x3 = last, no ACK. ACK = `B<next seq>`.
///   The engine's sequence number advanced by exactly that frame count across
///   3,962 consecutive replies in the trace.
library;

/// One classic CAN frame.
class CanFrame {
  CanFrame(this.id, List<int> data) : data = List.unmodifiable(data);
  final int id;
  final List<int> data;

  @override
  bool operator ==(Object other) => other is CanFrame && other.id == id && _sameBytes(other.data, data);

  @override
  int get hashCode => Object.hash(id, Object.hashAll(data));

  @override
  String toString() => '${id.toRadixString(16).toUpperCase().padLeft(3, '0')} ${tp20Hex(data)}';
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// "1A 9B" style hex, upper case, one space between bytes.
String tp20Hex(List<int> b) => b.map((x) => x.toRadixString(16).toUpperCase().padLeft(2, '0')).join(' ');

/// Parse "1A 9B" / "1a9b" into bytes.
List<int> tp20Bytes(String hex) {
  final s = hex.replaceAll(' ', '');
  return [for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
}

/// Answer to one KWP2000 (or UDS-on-TP2.0) request; null = the module
/// doesn't know it (the simulator answers `7F <sid> 11`).
typedef Tp20Handler = List<int>? Function(List<int> request);

/// Plays back recorded replies: each request gets its recorded answers in
/// order, the last one repeating (so live data moves like in the recording).
/// A recorded answer can be a chain of messages ("msg | msg"), which a module
/// sends when it answers for its sub-modules too (the CC comfort module's
/// `1A 9B`); [all] gives the whole chain, [call] its first message.
class Tp20Replay {
  Tp20Replay(Map<String, List<List<int>>> replies)
      : _chains = {for (final e in replies.entries) _key(e.key): [for (final r in e.value) [r]]};

  Tp20Replay._(this._chains);

  /// From `[request, reply]` hex pairs in recording order.
  factory Tp20Replay.fromPairs(Iterable<List<String>> pairs) {
    final m = <String, List<List<List<int>>>>{};
    for (final p in pairs) {
      m.putIfAbsent(_key(p[0]), () => []).add([for (final part in p[1].split('|')) tp20Bytes(part)]);
    }
    return Tp20Replay._(m);
  }

  final Map<String, List<List<List<int>>>> _chains;
  final _next = <String, int>{};

  static String _key(String hex) => tp20Hex(tp20Bytes(hex));

  /// The next recorded answer to [request], every message of it.
  List<List<int>>? all(List<int> request) {
    final k = tp20Hex(request);
    final list = _chains[k];
    if (list == null || list.isEmpty) return null;
    final i = _next[k] ?? 0;
    _next[k] = i + 1 < list.length ? i + 1 : i;
    return list[i];
  }

  /// The first message of the next recorded answer.
  List<int>? call(List<int> request) => all(request)?.first;
}

/// The parameter answer the traced modules gave (all but the A5 gearbox,
/// which answered `A1 0F CA FF 54 FF`).
const tp20DefaultParams = [0xA1, 0x0F, 0x8A, 0xFF, 0x4A, 0xFF];

/// One TP2.0 module on the simulated bus.
class Tp20SimEcu {
  Tp20SimEcu({
    required this.logical,
    required this.rxId,
    this.handler,
    this.chainHandler,
    List<int> paramsReply = tp20DefaultParams,
    this.firstSeq = 0,
    this.pendingReplies = 0,
    this.strictLengths = true,
  }) : paramsReply = List.unmodifiable(paramsReply);

  /// Ignore control frames whose length isn't TP2.0's (parameters 6 bytes,
  /// channel test / break / disconnect / ACK 1 byte), as a module may; the
  /// setup frame must always be 7. Catches a tester (or adapter) that pads
  /// frames to 8 bytes.
  final bool strictLengths;

  /// Destination byte in the 0x200 setup frame.
  final int logical;

  /// CAN id this module listens on once the channel is open (the tester's
  /// transmit id, 0x740 for the CC engine).
  final int rxId;

  /// One answer per request …
  final Tp20Handler? handler;

  /// … or a chain of messages (all but the last sent with length bit 7 set:
  /// "another message follows"). Takes precedence over [handler].
  final List<List<int>>? Function(List<int> request)? chainHandler;
  final List<int> paramsReply;

  /// Sequence number of the module's first data frame on a new channel
  /// (the CC engine started at 1 on one channel of the trace, 0 on the others).
  final int firstSeq;

  /// Busy module: answer every request this many times with `7F <sid> 78`
  /// (response pending) first; each channel test (`A3`) then releases the
  /// next one, the last releasing the real answer.
  final int pendingReplies;
  List<List<int>>? _delayed;
  int _pendingLeft = 0;
  int _delayedSid = 0;

  int? _txId; // id the module sends on (the tester's receive id)
  int _txSeq = 0;
  int _rxSeq = 0;
  int _blockSize = 15;
  final _rx = <int>[];
  int? _rxLen;
  final _held = <CanFrame>[]; // reply frames waiting for the tester's ACK

  bool get channelOpen => _txId != null;

  /// Requests seen, oldest first (for tests).
  final requests = <List<int>>[];

  /// Frames this module sends in answer to [f] (often none).
  List<CanFrame> receive(CanFrame f) {
    final d = f.data;
    if (f.id == 0x200) {
      if (d.length == 7 && d[0] == logical && d[1] == 0xC0) return _setup(d);
      return const [];
    }
    if (_txId == null || f.id != rxId || d.isEmpty) return const [];
    final tx = _txId!;
    final op = d[0] >> 4;
    if (strictLengths && (d[0] == 0xA0 ? d.length != 6 : (d[0] >= 0xA1 || op == 0x9) && d.length != 1)) {
      return const [];
    }
    switch (d[0]) {
      case 0xA0:
        if (d.length >= 2 && d[1] > 0) _blockSize = d[1];
        return [CanFrame(tx, paramsReply)];
      case 0xA3:
        if (_delayed != null && _held.isEmpty) {
          final out = [CanFrame(tx, paramsReply)];
          if (_pendingLeft > 0) {
            _pendingLeft--;
            out.addAll(_segment([
              [0x7F, _delayedSid, 0x78],
            ], tx));
          } else {
            out.addAll(_segment(_delayed!, tx));
            _delayed = null;
          }
          return out;
        }
        return [CanFrame(tx, paramsReply)];
      case 0xA4: // break: drop a half-received message
        _rx.clear();
        _rxLen = null;
        return const [];
      case 0xA8:
        _close();
        return [CanFrame(tx, const [0xA8])];
    }
    if (op == 0xB || op == 0x9) {
      // ACK (0x9 = receiver not ready): send the next block of a held reply
      if (op == 0xB && _held.isNotEmpty) return _release();
      return const [];
    }
    if (op > 0x3) return const [];
    final seq = d[0] & 0x0F;
    if (seq != _rxSeq) return const []; // out of order: dropped, no ACK
    _rxSeq = (seq + 1) & 0x0F;
    if (_rxLen == null) {
      if (d.length < 3) return const [];
      _rxLen = ((d[1] & 0x7F) << 8) | d[2];
      _rx.addAll(d.skip(3));
    } else {
      _rx.addAll(d.skip(1));
    }
    final out = <CanFrame>[];
    if (op == 0x0 || op == 0x1) out.add(CanFrame(tx, [0xB0 | _rxSeq]));
    if (op == 0x1 || op == 0x3) {
      final req = _rx.take(_rxLen!).toList();
      _rx.clear();
      _rxLen = null;
      requests.add(req);
      List<List<int>>? chain;
      if (req.isNotEmpty) {
        chain = chainHandler?.call(req);
        if (chain == null) {
          final one = handler?.call(req);
          if (one != null) chain = [one];
        }
      }
      final answer = (chain == null || chain.isEmpty)
          ? [
              [0x7F, req.isEmpty ? 0 : req[0], 0x11],
            ]
          : chain;
      if (pendingReplies > 0 && req.isNotEmpty) {
        _delayed = answer;
        _delayedSid = req[0];
        _pendingLeft = pendingReplies - 1;
        out.addAll(_segment([
          [0x7F, req[0], 0x78],
        ], tx));
      } else {
        out.addAll(_segment(answer, tx));
      }
    }
    return out;
  }

  List<CanFrame> _setup(List<int> d) {
    // [dest][C0][rx lo][rx hi | 0x10 invalid][tx lo][tx hi | 0x10 invalid][app type]
    final txValid = d[5] & 0x10 == 0;
    _txId = txValid ? d[4] | (d[5] & 0x07) << 8 : 0x300;
    _txSeq = firstSeq & 0x0F;
    _rxSeq = 0;
    _rx.clear();
    _rxLen = null;
    _held.clear();
    _blockSize = 15;
    return [
      CanFrame(0x200 + logical, [0x00, 0xD0, _txId! & 0xFF, _txId! >> 8, rxId & 0xFF, rxId >> 8, d[6]]),
    ];
  }

  void _close() {
    _txId = null;
    _rx.clear();
    _rxLen = null;
    _held.clear();
  }

  /// Frames for one reply (one or more messages); frames after a block
  /// boundary are held for the ACK.
  List<CanFrame> _segment(List<List<int>> messages, int tx) {
    final frames = <CanFrame>[];
    for (var m = 0; m < messages.length; m++) {
      final payload = messages[m];
      final more = m < messages.length - 1 ? 0x80 : 0x00;
      final chunks = <List<int>>[
        [(payload.length >> 8 & 0x7F) | more, payload.length & 0xFF, ...payload.take(5)],
      ];
      for (var i = 5; i < payload.length; i += 7) {
        chunks.add(payload.sublist(i, i + 7 > payload.length ? payload.length : i + 7));
      }
      for (var i = 0; i < chunks.length; i++) {
        final last = i == chunks.length - 1;
        final blockEnd = !last && (i + 1) % _blockSize == 0;
        final op = last ? 0x1 : (blockEnd ? 0x0 : 0x2);
        frames.add(CanFrame(tx, [op << 4 | _txSeq, ...chunks[i]]));
        _txSeq = (_txSeq + 1) & 0x0F;
      }
    }
    _held.addAll(frames);
    return _release();
  }

  /// Up to and including the next frame that waits for an ACK.
  List<CanFrame> _release() {
    final out = <CanFrame>[];
    while (_held.isNotEmpty) {
      final f = _held.removeAt(0);
      out.add(f);
      if (f.data[0] >> 4 == 0x0) break;
    }
    return out;
  }
}

/// Several TP2.0 modules on one bus: every frame goes to every module.
class Tp20SimBus {
  Tp20SimBus(this.modules);
  final List<Tp20SimEcu> modules;

  /// Every frame the tester sent, and every frame the modules answered with.
  final log = <(bool fromTester, CanFrame frame)>[];

  List<CanFrame> send(CanFrame f) {
    log.add((true, f));
    final out = <CanFrame>[for (final m in modules) ...m.receive(f)];
    for (final o in out) {
      log.add((false, o));
    }
    return out;
  }
}

List<int> _ident(String part, String sw, String component) => [
      0x5A, 0x9B,
      ...part.padRight(12).codeUnits.take(12),
      ...sw.padRight(4).codeUnits.take(4),
      ...List.filled(10, 0x00),
      ...component.padRight(20).codeUnits.take(20),
    ];

/// The demo car's TP2.0 modules (a PQ46-era VW, demo identifiers): power
/// steering 44, comfort module 46 with one stored fault, battery regulation 61.
List<Tp20SimEcu> demoTp20Modules() {
  List<int>? kwp(List<int> r, {required List<int> ident, List<int>? partDid, List<int> faults = const [0x58, 0x00]}) {
    if (r.length == 2 && r[0] == 0x1A && r[1] == 0x9B) return partDid == null ? ident : [0x7F, 0x1A, 0x11];
    if (r.length == 3 && r[0] == 0x22 && r[1] == 0xF1 && r[2] == 0x87 && partDid != null) return [0x62, 0xF1, 0x87, ...partDid];
    if (r.isNotEmpty && r[0] == 0x18) return faults;
    if (r.length == 2 && r[0] == 0x10) return [0x50, r[1]];
    if (r.length == 1 && r[0] == 0x82) return [0xC2];
    if (r.length == 2 && r[0] == 0x21) return [0x61, r[1], 0x25, 0x00, 0x00, 0x25, 0x00, 0x00, 0x25, 0x00, 0x00, 0x25, 0x00, 0x00];
    return null;
  }

  final steering = _ident('1K0909144M', '3501', 'J500  APA-BS KL.070');
  final comfort = _ident('3C0959433AH', '0250', 'J393  KSG PQ46 HLO');
  return [
    Tp20SimEcu(logical: 0x09, rxId: 0x7A8, handler: (r) => kwp(r, ident: steering)),
    Tp20SimEcu(
      logical: 0x21,
      rxId: 0x329,
      handler: (r) => kwp(r, ident: comfort, faults: const [0x58, 0x01, 0x05, 0xE0, 0x23]),
    ),
    Tp20SimEcu(logical: 0x33, rxId: 0x32D, handler: (r) => kwp(r, ident: const [], partDid: '7N0907534  '.codeUnits)),
  ];
}
