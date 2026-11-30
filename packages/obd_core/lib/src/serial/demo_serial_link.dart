import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../demo/demo_elm.dart';
import 'serial_link.dart';

/// In-memory [SerialLink] wired to a [DemoElm327] that only understands the
/// port at [adapterBaud]. At any other speed it answers with line noise, the
/// way a real UART does when the two ends disagree on the bit rate.
///
/// Used by tests and by the demo car when you pick "USB" with no hardware.
class DemoSerialLink implements SerialLink {
  DemoSerialLink({
    DemoElm327? elm,
    this.adapterBaud = 38400,
    this.id = 'demo-serial',
    this.latency = const Duration(milliseconds: 20),
    this.refusedBauds = const {},
  }) : elm = elm ?? DemoElm327();

  final DemoElm327 elm;
  final int adapterBaud;
  @override
  final String id;
  final Duration latency;

  /// Speeds this "driver" rejects outright (macOS refuses non-standard ones).
  final Set<int> refusedBauds;

  final _in = StreamController<Uint8List>.broadcast();
  Completer<void> _closed = Completer<void>();
  final _line = StringBuffer();
  final _rng = math.Random(7);
  int _baud = 0;
  bool _open = false;

  /// Every speed the port was set to, in order (for tests).
  final baudHistory = <int>[];

  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isOpen => _open;
  @override
  Future<void> get closed => _closed.future;

  @override
  Future<void> open(int baud) async {
    if (_closed.isCompleted) _closed = Completer<void>();
    _open = true;
    await setBaud(baud);
  }

  @override
  Future<void> setBaud(int baud) async {
    if (!_open) throw StateError('port closed');
    if (refusedBauds.contains(baud)) throw ArgumentError('speed $baud not supported');
    _baud = baud;
    baudHistory.add(baud);
    _line.clear();
  }

  @override
  Future<void> flushInput() async {}

  /// Break requests seen (the demo ELM327 ignores them, as a real one would).
  final breaks = <bool>[];

  @override
  Future<void> setBreak(bool on) async => breaks.add(on);

  @override
  Future<void> write(Uint8List data) async {
    if (!_open) throw StateError('port closed');
    if (_baud != adapterBaud) {
      // Wrong speed: the adapter sees garbage and we see garbage back.
      final noise = Uint8List.fromList(List.generate(data.length + 3, (_) => 0x80 + _rng.nextInt(0x7F)));
      Future<void>.delayed(latency, () {
        if (_open) _in.add(noise);
      });
      return;
    }
    for (final b in data) {
      if (b == 0x0D) {
        final cmd = _line.toString();
        _line.clear();
        final reply = cmd.trim().isEmpty ? '' : elm.handle(cmd);
        final wait = cmd.toUpperCase().startsWith('ATZ') ? latency * 6 : latency;
        Future<void>.delayed(wait, () {
          if (_open) _in.add(Uint8List.fromList(ascii.encode('$reply\r>')));
        });
      } else if (b != 0x0A) {
        _line.writeCharCode(b);
      }
    }
  }

  /// Simulates pulling the cable out.
  void unplug() {
    _open = false;
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  Future<void> close() async {
    _open = false;
    if (!_closed.isCompleted) _closed.complete();
  }
}
