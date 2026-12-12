import 'dart:convert';

import 'kline_port.dart';

/// One KW1281 block: `[len][counter][title][data…][03]`, len counting every
/// byte after itself.
class Kw1281Block {
  Kw1281Block(this.counter, this.title, this.data);
  final int counter;
  final int title;
  final List<int> data;

  static const ack = 0x09;
  static const nak = 0x0A;
  static const ascii = 0xF6;
  static const faultsRequest = 0x07;
  static const faultsReply = 0xFC;
  static const groupRequest = 0x29;
  static const groupReply = 0xE7;
  static const endOutput = 0x06;

  String get text => latin1.decode([for (final b in data) if (b >= 0x20 && b < 0x7F) b]);

  @override
  String toString() => 'block #$counter title ${title.toRadixString(16)} ${data.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}';
}

/// A KW1281 fault: VW five-digit code and the elaboration byte (bit 7 =
/// intermittent, the rest = fault type).
class Kw1281Fault {
  Kw1281Fault(this.code, this.elaboration);
  final int code;
  final int elaboration;
  String get codeText => code.toString().padLeft(5, '0');
  bool get intermittent => elaboration & 0x80 != 0;
  int get faultType => elaboration & 0x7F;
}

/// VW KW1281 (KWP1281) after a 5-baud wake-up with keywords 01 8A.
///
/// Every byte of a block but the closing 0x03 is answered by the other side
/// with its complement (we check the module's; the module checks ours).
/// Blocks alternate: module, tester, module … The module starts with its
/// identification (ASCII blocks) and hands over with an ACK block.
class Kw1281Session {
  Kw1281Session(this.port, {this.byteTimeout = const Duration(milliseconds: 500)});
  final KLinePort port;
  final Duration byteTimeout;
  int _counter = 0;

  /// The identification blocks the module sent when it woke.
  final ident = <Kw1281Block>[];

  Future<Kw1281Block> _recv() async {
    final len = await port.readByte(byteTimeout);
    if (len == null) throw KLineException('KW1281: no block from the module');
    await port.send([len ^ 0xFF]);
    final body = <int>[];
    for (var i = 0; i < len; i++) {
      final b = await port.readByte(byteTimeout);
      if (b == null) throw KLineException('KW1281: block stopped after ${body.length} of $len bytes');
      body.add(b);
      if (i < len - 1) await port.send([b ^ 0xFF]);
    }
    if (body.length < 3 || body.last != 0x03) throw KLineException('KW1281: block does not end with 03');
    _counter = body[0];
    return Kw1281Block(body[0], body[1], body.sublist(2, body.length - 1));
  }

  Future<void> _send(int title, [List<int> data = const []]) async {
    _counter = (_counter + 1) & 0xFF;
    final bytes = [data.length + 3, _counter, title, ...data, 0x03];
    for (var i = 0; i < bytes.length; i++) {
      await port.send([bytes[i]]);
      if (i < bytes.length - 1) {
        final c = await port.readByte(byteTimeout);
        if (c != (bytes[i] ^ 0xFF)) {
          throw KLineException('KW1281: module answered ${c == null ? 'nothing' : c.toRadixString(16)} for byte $i of our block');
        }
      }
    }
  }

  /// Reads the identification blocks; ends with the tester's turn.
  Future<List<Kw1281Block>> connect() async {
    while (true) {
      final b = await _recv();
      if (b.title == Kw1281Block.ack) return ident;
      ident.add(b);
      await _send(Kw1281Block.ack);
    }
  }

  /// Sends one command block and returns the module's answer blocks.
  Future<List<Kw1281Block>> command(int title, [List<int> data = const []]) async {
    await _send(title, data);
    final out = <Kw1281Block>[];
    while (true) {
      final b = await _recv();
      if (b.title == Kw1281Block.ack) return out;
      if (b.title == Kw1281Block.nak) throw KLineException('KW1281: module refused command ${title.toRadixString(16)}');
      out.add(b);
      await _send(Kw1281Block.ack);
    }
  }

  /// Keep-alive: an ACK block, answered by an ACK block.
  Future<void> keepAlive() async {
    await command(Kw1281Block.ack);
  }

  Future<List<Kw1281Fault>> readFaults() async {
    final blocks = await command(Kw1281Block.faultsRequest);
    final out = <Kw1281Fault>[];
    for (final b in blocks.where((b) => b.title == Kw1281Block.faultsReply)) {
      for (var i = 0; i + 2 < b.data.length; i += 3) {
        final code = b.data[i] << 8 | b.data[i + 1];
        if (code == 0xFFFF) continue; // "no faults"
        out.add(Kw1281Fault(code, b.data[i + 2]));
      }
    }
    return out;
  }

  /// Measuring block: (formula, a, b) triples as the module sent them.
  Future<List<(int, int, int)>> readGroup(int group) async {
    final blocks = await command(Kw1281Block.groupRequest, [group]);
    final out = <(int, int, int)>[];
    for (final b in blocks.where((b) => b.title == Kw1281Block.groupReply)) {
      if (b.data.length % 3 != 0) throw KLineException('KW1281: incomplete measuring value');
      for (var i = 0; i + 2 < b.data.length; i += 3) {
        out.add((b.data[i], b.data[i + 1], b.data[i + 2]));
      }
    }
    return out;
  }

  /// "End output": the module goes back to sleep. No answer comes.
  Future<void> end() => _send(Kw1281Block.endOutput);

  /// Part number and component text from the ident blocks.
  ({String? part, String? component}) get partAndComponent {
    final text = ident.where((b) => b.title == Kw1281Block.ascii).map((b) => b.text).join();
    if (text.trim().isEmpty) return (part: null, component: null);
    final part = text.length >= 12 ? text.substring(0, 12).trim() : text.trim();
    final rest = text.length > 12 ? text.substring(12).replaceAll(RegExp(r'\s+'), ' ').trim() : '';
    return (part: part.isEmpty ? null : part, component: rest.isEmpty ? null : rest);
  }
}

/// KWP2000 on K-line (ISO 14230-2) after a wake-up with keywords xx 8F.
class KwpKLineSession {
  KwpKLineSession(
    this.port,
    this.address, {
    this.interByte = const Duration(milliseconds: 5),
    this.responseTimeout = const Duration(milliseconds: 150),
    this.pendingTimeout = const Duration(seconds: 5),
  });
  final KLinePort port;
  final int address;

  /// P4: gap between our bytes.
  final Duration interByte;

  /// P2 max with some room for USB latency.
  final Duration responseTimeout;
  final Duration pendingTimeout;
  Duration? _lastEnd;

  /// Whether the module answers frames with target / source addresses in
  /// the header; null until it has answered. Tools differ on the target
  /// (iCarsoft put SAE-style 0x10 / 0x1A / 0x28 there on the CC; Revline
  /// puts the 5-baud address), so a module that stays silent to the
  /// addressed form gets the address-less header its keywords (EF 8F: both
  /// header forms) allow, once, and the form that worked is kept.
  bool? addressedHeader;

  /// One request, one answer (negative answers included, `7F xx 78` waited out).
  Future<List<int>> request(List<int> payload) async {
    final form = addressedHeader;
    if (form != null) return _request(payload, form);
    try {
      final r = await _request(payload, true);
      addressedHeader = true;
      return r;
    } on KLineException catch (e) {
      if (e.message != 'no answer') rethrow;
      final r = await _request(payload, false);
      addressedHeader = false;
      return r;
    }
  }

  Future<List<int>> _request(List<int> payload, bool addressed) async {
    // P3: at least 55 ms between the end of an answer and the next request
    final last = _lastEnd;
    if (last != null) {
      final gap = port.clock.now - last;
      if (gap < const Duration(milliseconds: 55)) await port.clock.sleep(const Duration(milliseconds: 55) - gap);
    }
    await port.send(kwpKLineFrame(address, payload, addressed: addressed), gap: interByte);
    final started = port.clock.now;
    while (true) {
      final m = await readKwpKLineFrame(port, timeout: responseTimeout);
      _lastEnd = port.clock.now;
      if (m.target != 0xF1 && m.target != 0) continue; // not for us
      if (m.data.length == 3 && m.data[0] == 0x7F && m.data[2] == 0x78) {
        if (port.clock.now - started > pendingTimeout) throw KLineException('module kept answering "response pending"');
        continue;
      }
      return m.data;
    }
  }

  /// StopCommunication.
  Future<void> stop() async {
    try {
      await request(const [0x82]);
    } on KLineException {
      // the module drops the session after P3 max anyway
    }
  }
}
