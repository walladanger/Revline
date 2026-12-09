import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../log/rev_log.dart';
import '../serial/serial_link.dart';

final _log = RevLog.of('serial');

/// Time for the K-line code: real on a car, virtual in tests (so a 2-second
/// 5-baud wake-up costs nothing and timeouts are exact).
abstract class KLineClock {
  Duration get now;
  Future<void> sleep(Duration d);

  /// Wait until [ready] is true or [timeout] passes; [arrival] completes
  /// when new bytes come in. True when [ready].
  Future<bool> waitFor(bool Function() ready, Duration timeout, Future<void> Function() arrival);
}

class RealKLineClock implements KLineClock {
  final _sw = Stopwatch()..start();
  @override
  Duration get now => _sw.elapsed;
  @override
  Future<void> sleep(Duration d) => Future<void>.delayed(d);
  @override
  Future<bool> waitFor(bool Function() ready, Duration timeout, Future<void> Function() arrival) async {
    final end = now + timeout;
    while (!ready()) {
      final left = end - now;
      if (left <= Duration.zero) return ready();
      try {
        await arrival().timeout(left);
      } on TimeoutException {
        return ready();
      }
    }
    return true;
  }
}

/// Test clock: sleeping moves time on at once; a wait that nothing answers
/// moves it by the whole timeout.
class VirtualKLineClock implements KLineClock {
  @override
  Duration now = Duration.zero;
  @override
  Future<void> sleep(Duration d) async {
    now += d;
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<bool> waitFor(bool Function() ready, Duration timeout, Future<void> Function() arrival) async {
    for (var i = 0; i < 8; i++) {
      if (ready()) return true;
      await Future<void>.delayed(Duration.zero);
    }
    if (ready()) return true;
    now += timeout;
    return false;
  }
}

class KLineException implements Exception {
  KLineException(this.message);
  final String message;
  @override
  String toString() => 'K-line: $message';
}

/// What the 5-baud wake-up found.
class KLineInit {
  KLineInit(this.address, this.baud, this.kb1, this.kb2);
  final int address;
  final int baud;
  final int kb1, kb2;

  /// VW's own block protocol (keywords 01 8A).
  bool get isKw1281 => (kb2 & 0x7F) == 0x0A;

  /// KWP2000 on K-line, ISO 14230 (keywords EF 8F, 6B 8F …).
  bool get isKwp2000 => (kb2 & 0x7F) == 0x0F;
}

/// A K-line (KKL 409.1 style) cable on a [SerialLink]: one wire, so every
/// byte we send comes straight back (the echo is checked and dropped), and
/// waking a module needs the TX line held low by hand ([SerialLink.setBreak]).
class KLinePort {
  KLinePort(this.link, {KLineClock? clock, this.echoTimeout = const Duration(milliseconds: 100)})
      : clock = clock ?? RealKLineClock();

  final SerialLink link;
  final KLineClock clock;

  /// How long our own byte may take to come back (USB latency included).
  final Duration echoTimeout;

  final _buf = ListQueue<int>();
  StreamSubscription<Uint8List>? _sub;
  Completer<void>? _wake;
  int baud = 10400;

  /// Every byte sent (true) and received (false), for logs and tests.
  void Function(bool fromTester, int byte)? onByte;

  Future<void> open({int baud = 10400}) async {
    if (!link.isOpen) await link.open(baud);
    this.baud = baud;
    _sub ??= link.incoming.listen((d) {
      _buf.addAll(d);
      final w = _wake;
      _wake = null;
      if (w != null && !w.isCompleted) w.complete();
    });
  }

  Future<void> setBaud(int b) async {
    if (b == baud) return;
    await link.setBaud(b);
    baud = b;
  }

  Future<void> flush() async {
    _buf.clear();
    await link.flushInput();
    _buf.clear();
  }

  Future<void> close() async {
    await _sub?.cancel();
    _sub = null;
    await link.close();
  }

  Future<int?> readByte(Duration timeout) async {
    if (_buf.isEmpty) {
      final ok = await clock.waitFor(() => _buf.isNotEmpty, timeout, () => (_wake ??= Completer<void>()).future);
      if (!ok) return null;
    }
    final b = _buf.removeFirst();
    onByte?.call(false, b);
    return b;
  }

  /// [n] bytes or a [KLineException] naming what was missing.
  Future<List<int>> read(int n, Duration timeout, {String what = 'answer'}) async {
    final out = <int>[];
    while (out.length < n) {
      final b = await readByte(timeout);
      if (b == null) throw KLineException('$what stopped after ${out.length} of $n bytes');
      out.add(b);
    }
    return out;
  }

  /// Sends [bytes] one by one, checking each echo; [gap] between bytes.
  Future<void> send(List<int> bytes, {Duration gap = Duration.zero}) async {
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i] & 0xFF;
      onByte?.call(true, b);
      await link.write(Uint8List.fromList([b]));
      final e = await readByte(echoTimeout);
      if (e == null) throw KLineException('no echo of our own byte: is this a K-line (KKL) cable, and is the ignition on?');
      if (e != b) throw KLineException('echo ${_h(e)} for ${_h(b)}: line noise or a second tester');
      if (gap > Duration.zero && i < bytes.length - 1) await clock.sleep(gap);
    }
  }

  /// Address [address] at 5 baud: start bit, 7 data bits LSB first, odd
  /// parity, stop bit, 200 ms each, by holding the TX line low (break).
  Future<void> fiveBaud(int address) async {
    final data = address & 0x7F;
    var ones = 0;
    for (var i = 0; i < 7; i++) {
      if ((data >> i) & 1 == 1) ones++;
    }
    final bits = <bool>[false, for (var i = 0; i < 7; i++) (data >> i) & 1 == 1, ones.isEven, true];
    for (final one in bits) {
      await link.setBreak(!one);
      await clock.sleep(const Duration(milliseconds: 200));
    }
  }

  /// The VW / ISO 9141 slow init: idle (W5), [address] at 5 baud, then sync
  /// 0x55 and the two keywords at the module's speed; the inverted second
  /// keyword back; for KWP2000 the module answers with the inverted address.
  /// Null when nothing answers. Tries each of [bauds] while the module
  /// answers with something that isn't 0x55 (wrong speed).
  Future<KLineInit?> wake(int address, {List<int> bauds = const [10400, 9600, 4800]}) async {
    for (final b in bauds) {
      await setBaud(b);
      await clock.sleep(const Duration(milliseconds: 300)); // W5: bus idle
      await fiveBaud(address);
      await flush(); // the break shows up as garbage on RX
      final sync = await readByte(const Duration(milliseconds: 400)); // W1 ≤ 300 ms
      if (sync == null) {
        _log.fine('K-line 0x${_h(address)}: no answer to the 5-baud address at $b baud');
        return null;
      }
      if (sync != 0x55) {
        _log.fine('K-line 0x${_h(address)}: ${_h(sync)} instead of sync 0x55 at $b baud, trying the next speed');
        await clock.sleep(const Duration(milliseconds: 2500)); // let the module give up
        continue;
      }
      final kb1 = await readByte(const Duration(milliseconds: 100));
      final kb2 = await readByte(const Duration(milliseconds: 100));
      if (kb1 == null || kb2 == null) throw KLineException('module 0x${_h(address)} sent sync but no keywords');
      await clock.sleep(const Duration(milliseconds: 30)); // W4
      await send([kb2 ^ 0xFF]);
      final init = KLineInit(address, b, kb1, kb2);
      if (init.isKwp2000) {
        final inv = await readByte(const Duration(milliseconds: 100));
        if (inv != (address ^ 0xFF)) {
          throw KLineException('module 0x${_h(address)}: expected ${_h(address ^ 0xFF)} after the keywords, got ${inv == null ? 'nothing' : _h(inv)}');
        }
      }
      _log.fine('K-line 0x${_h(address)}: awake at $b baud, keywords ${_h(kb1)} ${_h(kb2)}');
      return init;
    }
    return null;
  }

  /// ISO 14230-2 fast init (also used by ISO 14230-4 OBD): TIdle ≥ 300 ms with
  /// the line high, TiniL 25 ms low, then the StartCommunication request with
  /// its first bit at TWuP = 50 ms after the falling edge. The module answers
  /// `C1 KB1 KB2` and communication starts — unlike the 5-baud sequence there
  /// is no inverted-key-byte exchange afterwards (that step is 5-baud only).
  ///
  /// Returns null when nothing answers, so a scan can fall back to [wake].
  Future<KLineInit?> fastInit(int address) async {
    await setBaud(10400);
    await clock.sleep(const Duration(milliseconds: 300)); // TIdle
    await flush(); // stale bytes go before the pulse, so the first bit stays inside TWuP
    await link.setBreak(true);
    await clock.sleep(const Duration(milliseconds: 25)); // TiniL
    await link.setBreak(false);
    await clock.sleep(const Duration(milliseconds: 25)); // high half of TWuP
    try {
      await send(kwpKLineFrame(address, const [0x81]));
      final reply = await readKwpKLineFrame(this, timeout: const Duration(milliseconds: 100));
      if (reply.data.length >= 3 && reply.data[0] == 0xC1) {
        _log.fine('K-line 0x${_h(address)}: fast init, keywords ${_h(reply.data[1])} ${_h(reply.data[2])}');
        return KLineInit(address, 10400, reply.data[1], reply.data[2]);
      }
      _log.fine('K-line 0x${_h(address)}: fast init answered without C1: ${reply.data}');
    } on KLineException catch (e) {
      _log.fine('K-line 0x${_h(address)}: no fast init answer (${e.message})');
    }
    return null;
  }
}

String _h(int b) => b.toRadixString(16).toUpperCase().padLeft(2, '0');

/// ISO 14230 frame: format byte (0x80 | length, or 0x80 + length byte when
/// longer than 63), target, source 0xF1, data, checksum (sum of all bytes).
/// With [addressed] false the header carries no addresses (format byte
/// 0x00 | length), which modules with keywords EF 8F accept too.
List<int> kwpKLineFrame(int target, List<int> data, {int source = 0xF1, bool addressed = true}) {
  final List<int> head;
  if (addressed) {
    head = data.length < 64 ? [0x80 | data.length, target, source] : [0x80, target, source, data.length];
  } else {
    head = data.length < 64 ? [data.length] : [0x00, data.length];
  }
  final all = [...head, ...data];
  return [...all, all.fold<int>(0, (a, b) => a + b) & 0xFF];
}

class KwpKLineMessage {
  KwpKLineMessage(this.target, this.source, this.data);
  final int target, source;
  final List<int> data;
}

/// Reads one ISO 14230 frame (header, data, checksum checked).
Future<KwpKLineMessage> readKwpKLineFrame(KLinePort p, {required Duration timeout}) async {
  final fmt = await p.readByte(timeout);
  if (fmt == null) throw KLineException('no answer');
  final hasAddr = fmt & 0xC0 != 0;
  final head = <int>[fmt];
  var target = 0, source = 0;
  if (hasAddr) {
    final a = await p.read(2, const Duration(milliseconds: 50), what: 'header');
    target = a[0];
    source = a[1];
    head.addAll(a);
  }
  var len = fmt & 0x3F;
  if (len == 0) {
    len = (await p.read(1, const Duration(milliseconds: 50), what: 'length'))[0];
    head.add(len);
  }
  final data = await p.read(len, const Duration(milliseconds: 50), what: 'data');
  final cs = (await p.read(1, const Duration(milliseconds: 50), what: 'checksum'))[0];
  final sum = [...head, ...data].fold<int>(0, (a, b) => a + b) & 0xFF;
  if (sum != cs) throw KLineException('checksum ${_h(cs)}, expected ${_h(sum)}');
  return KwpKLineMessage(target, source, data);
}
