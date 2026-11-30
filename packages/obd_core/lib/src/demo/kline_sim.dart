import 'dart:async';
import 'dart:typed_data';

import '../kline/kline_port.dart';
import '../serial/serial_link.dart';

/// A simulated K-line bus behind a KKL cable, for tests and the demo:
/// every byte sent comes back as echo, a 5-baud address is decoded from
/// the break timing on a [VirtualKLineClock], and the module with that
/// address wakes up (KW1281 or KWP2000). A wrong line speed garbles the
/// module's bytes the way a real UART would.
class KLineSimLink implements SerialLink {
  KLineSimLink(this.clock, this.modules);
  final VirtualKLineClock clock;
  final List<KLineSimModule> modules;

  final _in = StreamController<Uint8List>.broadcast(sync: true);
  final _edges = <(Duration, bool)>[]; // (time, line low)
  Duration? _lowSince;
  bool _fastWake = false;
  bool _open = false;
  int baud = 0;
  KLineSimModule? _active;
  final _done = Completer<void>();

  /// Every break edge seen (tests).
  final breakLog = <(Duration, bool)>[];

  @override
  String get id => 'sim-kline';
  @override
  bool get isOpen => _open;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  Future<void> get closed => _done.future;

  @override
  Future<void> open(int baud) async {
    _open = true;
    this.baud = baud;
  }

  @override
  Future<void> setBaud(int baud) async => this.baud = baud;

  @override
  Future<void> close() async {
    _open = false;
    if (!_done.isCompleted) _done.complete();
  }

  void _emit(List<int> bytes, {int? atBaud}) {
    if (bytes.isEmpty) return;
    // a module talking at another speed arrives as noise
    final out = (atBaud == null || atBaud == baud) ? bytes : [for (final _ in bytes) 0xFE];
    _in.add(Uint8List.fromList(out));
  }

  @override
  Future<void> setBreak(bool on) async {
    // a new pattern after the line was idle: forget older edges (a fast init …)
    if (on && _edges.isNotEmpty && clock.now - _edges.last.$1 >= const Duration(milliseconds: 250)) _edges.clear();
    _edges.add((clock.now, on));
    breakLog.add((clock.now, on));
    if (on) {
      _lowSince = clock.now;
      _active = null; // a wake-up pattern resets every module
    } else if (_lowSince != null) {
      final low = clock.now - _lowSince!;
      if (low >= const Duration(milliseconds: 20) && low <= const Duration(milliseconds: 30)) _fastWake = true;
      _lowSince = null;
    }
  }

  @override
  Future<void> flushInput() async {
    final addr = _decodeFiveBaud();
    if (addr == null) return;
    for (final m in modules) {
      if (m.address == addr) {
        _active = m;
        // a real module answers 60–300 ms (W1) after the address: after the flush
        Timer.run(() => m.wake(this));
        return;
      }
    }
  }

  /// The address in the last 5-baud pattern (start bit at the first falling
  /// edge, bits sampled mid-way, 200 ms each), or null.
  int? _decodeFiveBaud() {
    if (_edges.isEmpty) return null;
    final start = _edges.firstWhere((e) => e.$2, orElse: () => (Duration.zero, false));
    if (!start.$2 || clock.now - start.$1 < const Duration(milliseconds: 1900)) return null;
    bool lowAt(Duration t) {
      var low = false;
      for (final e in _edges) {
        if (e.$1 <= t) low = e.$2;
      }
      return low;
    }

    final bits = [for (var i = 0; i < 10; i++) !lowAt(start.$1 + Duration(milliseconds: 200 * i + 100))];
    _edges.clear();
    if (bits[0] || !bits[9]) return null; // start bit must be low, stop bit high
    var v = 0;
    for (var i = 0; i < 7; i++) {
      if (bits[1 + i]) v |= 1 << i;
    }
    final ones = bits.sublist(1, 9).where((b) => b).length;
    if (ones.isEven) return null; // odd parity
    return v;
  }

  @override
  Future<void> write(Uint8List data) async {
    _emit(data); // the cable echoes everything
    for (final b in data) {
      if (_fastWake) {
        _fastWake = false;
        _fastBuf.clear();
      }
      if (_active != null) {
        _active!.onByte(this, b);
      } else {
        _fastBuf.add(b);
        _tryFastInit();
      }
    }
  }

  final _fastBuf = <int>[];

  void _tryFastInit() {
    // StartCommunication after a fast init: 81 <addr> F1 81 <cs>
    if (_fastBuf.length < 5) return;
    final f = _fastBuf.sublist(_fastBuf.length - 5);
    if (f[0] == 0x81 && f[2] == 0xF1 && f[3] == 0x81) {
      for (final m in modules.whereType<KwpKLineSimModule>()) {
        if (m.address == f[1]) {
          _active = m;
          m.startedByFastInit(this);
          _fastBuf.clear();
          return;
        }
      }
    }
  }

  void send(List<int> bytes, KLineSimModule from) => _emit(bytes, atBaud: from.baud);
}

abstract class KLineSimModule {
  KLineSimModule(this.address, {this.baud = 10400});
  final int address;
  final int baud;
  void wake(KLineSimLink bus);
  void onByte(KLineSimLink bus, int b);
}

/// A KW1281 module: identification blocks at wake-up, fault list (07),
/// measuring blocks (29), end (06). Every byte handshake checked.
class Kw1281SimModule extends KLineSimModule {
  Kw1281SimModule(super.address, {super.baud, required this.identText, this.faults = const [], this.groups = const {}});

  /// ASCII identification, sent in blocks of up to 12 characters.
  final String identText;

  /// (code, elaboration).
  final List<(int, int)> faults;
  final Map<int, List<int>> groups;

  int _counter = 0;
  List<int>? _sending; // block being sent
  int _sendPos = 0;
  final _outbox = <List<int>>[];
  final _rx = <int>[];
  int? _rxLen;
  bool _awaitKb2 = false;
  bool ended = false;

  /// Blocks received from the tester, title first.
  final received = <List<int>>[];

  @override
  void wake(KLineSimLink bus) {
    _counter = 0;
    _sending = null;
    _outbox.clear();
    _rx.clear();
    _rxLen = null;
    ended = false;
    _awaitKb2 = true;
    bus.send(const [0x55, 0x01, 0x8A], this);
  }

  List<int> _block(int title, [List<int> data = const []]) {
    _counter = (_counter + 1) & 0xFF;
    return [data.length + 3, _counter, title, ...data, 0x03];
  }

  void _startSend(KLineSimLink bus, List<int> block) {
    _sending = block;
    _sendPos = 0;
    bus.send([block[0]], this);
  }

  @override
  void onByte(KLineSimLink bus, int b) {
    if (ended) return;
    if (_awaitKb2) {
      if (b == (0x8A ^ 0xFF)) {
        _awaitKb2 = false;
        for (var i = 0; i < identText.length; i += 12) {
          _outbox.add(_block(0xF6, identText.substring(i, i + 12 > identText.length ? identText.length : i + 12).codeUnits));
        }
        if (_outbox.isEmpty) _outbox.add(_block(0x09));
        _startSend(bus, _outbox.removeAt(0));
      }
      return;
    }
    final s = _sending;
    if (s != null) {
      // the tester's complement for the byte we just sent
      if (b != (s[_sendPos] ^ 0xFF)) return; // a real module would retry; the test sees silence
      _sendPos++;
      bus.send([s[_sendPos]], this);
      if (_sendPos == s.length - 1) _sending = null; // 0x03 sent, no complement comes
      return;
    }
    // receiving the tester's block
    if (_rxLen == null) {
      _rxLen = b;
      _rx.clear();
      bus.send([b ^ 0xFF], this);
      return;
    }
    _rx.add(b);
    if (_rx.length < _rxLen!) {
      bus.send([b ^ 0xFF], this);
      return;
    }
    _rxLen = null;
    if (_rx.last != 0x03) return;
    _counter = _rx[0];
    final title = _rx[1];
    final data = _rx.sublist(2, _rx.length - 1);
    received.add([title, ...data]);
    switch (title) {
      case 0x09:
        _startSend(bus, _outbox.isNotEmpty ? _outbox.removeAt(0) : _block(0x09));
      case 0x07:
        final d = <int>[for (final f in faults) ...[f.$1 >> 8, f.$1 & 0xFF, f.$2]];
        _startSend(bus, _block(0xFC, d.isEmpty ? const [0xFF, 0xFF, 0x88] : d));
      case 0x29:
        final g = data.isEmpty ? null : groups[data[0]];
        _startSend(bus, g == null ? _block(0x0A) : _block(0xE7, g));
      case 0x06:
        ended = true;
      default:
        _startSend(bus, _block(0x0A));
    }
  }
}

/// A KWP2000-on-K-line module: keywords EF 8F, ISO 14230 frames, [handler]
/// answers each request (null = 7F <sid> 11).
class KwpKLineSimModule extends KLineSimModule {
  KwpKLineSimModule(super.address, {super.baud, required this.handler, this.headerTarget});
  final List<int>? Function(List<int> request) handler;

  /// Target this module answers to in an addressed header (default: its
  /// 5-baud address). Address-less headers are always answered.
  final int? headerTarget;

  bool _awaitKb2 = false;
  final _rx = <int>[];
  final requests = <List<int>>[];
  bool fastInitUsed = false;

  @override
  void wake(KLineSimLink bus) {
    _awaitKb2 = true;
    _rx.clear();
    bus.send(const [0x55, 0xEF, 0x8F], this);
  }

  void startedByFastInit(KLineSimLink bus) {
    fastInitUsed = true;
    _rx.clear();
    bus.send(kwpKLineFrame(0xF1, const [0xC1, 0xEF, 0x8F], source: address), this);
  }

  @override
  void onByte(KLineSimLink bus, int b) {
    if (_awaitKb2) {
      if (b == (0x8F ^ 0xFF)) {
        _awaitKb2 = false;
        bus.send([address ^ 0xFF], this);
      }
      return;
    }
    _rx.add(b);
    final fmt = _rx[0];
    final addressed = fmt & 0xC0 != 0;
    final lenAt = addressed ? 3 : 1;
    var len = fmt & 0x3F;
    var head = lenAt;
    if (len == 0) {
      if (_rx.length < lenAt + 1) return;
      len = _rx[lenAt];
      head = lenAt + 1;
    }
    if (_rx.length < head + len + 1) return;
    final frame = List<int>.of(_rx);
    _rx.clear();
    final sum = frame.sublist(0, frame.length - 1).fold<int>(0, (a, x) => a + x) & 0xFF;
    if (sum != frame.last || (addressed && frame[1] != (headerTarget ?? address))) return;
    final req = frame.sublist(head, head + len);
    requests.add(req);
    final reply = handler(req) ?? [0x7F, req.isEmpty ? 0 : req[0], 0x11];
    bus.send(kwpKLineFrame(0xF1, reply, source: address), this);
  }
}
