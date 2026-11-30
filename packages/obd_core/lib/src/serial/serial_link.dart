import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../log/rev_log.dart';
import '../transport.dart';

final _log = RevLog.of('serial');

/// A byte pipe whose line speed can be set: a USB-serial chip on a PC
/// (COM port, /dev/ttyUSB0, /dev/cu.usbserial-…), a Bluetooth serial port
/// that the OS exposes as a COM port, or a USB adapter on an Android phone
/// through OTG.
///
/// Implementations live outside this package (dart:ffi on desktop, a
/// platform channel on Android, an in-memory fake in tests).
abstract class SerialLink {
  /// Stable identifier for remembering settings (port path, device key…).
  String get id;

  /// Opens the port at [baud], 8 data bits, no parity, 1 stop bit, no flow
  /// control, DTR and RTS on.
  Future<void> open(int baud);

  /// Changes the line speed of an open port.
  Future<void> setBaud(int baud);

  /// Bytes as they arrive.
  Stream<Uint8List> get incoming;

  Future<void> write(Uint8List data);

  /// Discards anything buffered but not yet read.
  Future<void> flushInput();

  /// Holds the TX line low ([on]) or lets it go back to idle. A K-line (KKL)
  /// cable needs this for the 5-baud wake-up and the fast init; ELM327-type
  /// adapters never use it. Ports that can't do it throw [UnsupportedError].
  Future<void> setBreak(bool on);

  bool get isOpen;

  /// Completes when the port closes, including on unplug.
  Future<void> get closed;

  Future<void> close();
}

/// Line speeds ELM327-family adapters ship with, most common first.
/// 38400: most v1.5/v2.1 USB clones. 115200: OBDLink SX/EX, many newer
/// clones. 9600: original ELM327 v1.0-1.3 and some cheap ones.
const elmBaudCandidates = <int>[38400, 115200, 9600, 230400, 500000, 57600, 19200];

/// Result of [probeElmBaud].
class BaudProbeResult {
  BaudProbeResult(this.baud, this.reply, {required this.strong});

  final int baud;

  /// What the adapter said to ATI, cleaned (e.g. "ELM327 v1.5").
  final String reply;

  /// True when the reply looked like an ELM/STN identity string, false when
  /// it was merely clean text ending in a prompt.
  final bool strong;
}

final _identity = RegExp(r'(ELM|STN|OBD|ICAR|VGATE|VLINK|v\d+\.\d)', caseSensitive: false);

/// Decides whether [raw] (bytes read after sending ATI) is a sane adapter
/// answer. Returns the cleaned text, or null for garbage. Exposed for tests.
({String text, bool strong})? judgeProbeReply(List<int> raw) {
  if (raw.isEmpty) return null;
  final prompt = raw.lastIndexOf(0x3E); // '>'
  if (prompt < 0) return null;
  final body = raw.sublist(0, prompt).where((b) => b != 0).toList();
  var printable = 0;
  for (final b in body) {
    if ((b >= 0x20 && b < 0x7F) || b == 0x0D || b == 0x0A) printable++;
  }
  if (body.isNotEmpty && printable / body.length < 0.9) return null;
  final text = latin1
      .decode(body)
      .split(RegExp(r'[\r\n]+'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && l.toUpperCase() != 'ATI')
      .join(' ');
  if (_identity.hasMatch(text)) return (text: text, strong: true);
  // A clean prompt with some letters is still a talking adapter (some
  // relabelled clones answer ATI with a vendor string).
  if (RegExp('[A-Za-z]').hasMatch(text)) return (text: text, strong: false);
  return null;
}

/// Finds the line speed an ELM327-family adapter is listening at.
///
/// For each candidate: set the speed, wake the adapter with a bare CR, drop
/// whatever it printed, send `ATI` and accept the speed when the answer is
/// clean text ending in the `>` prompt. [link] must already be open.
/// Returns null when nothing answered.
Future<BaudProbeResult?> probeElmBaud(
  SerialLink link, {
  List<int> candidates = elmBaudCandidates,
  Duration settle = const Duration(milliseconds: 120),
  Duration answer = const Duration(milliseconds: 900),
  void Function(int baud)? onTry,
}) async {
  final buf = <int>[];
  final sub = link.incoming.listen(buf.addAll);
  try {
    for (final baud in candidates) {
      if (!link.isOpen) return null;
      onTry?.call(baud);
      try {
        await link.setBaud(baud);
      } catch (_) {
        continue; // this OS/driver refuses the speed; try the next one
      }
      await link.flushInput();
      buf.clear();
      await link.write(Uint8List.fromList(const [0x0D]));
      await Future<void>.delayed(settle);
      buf.clear();
      await link.write(Uint8List.fromList(ascii.encode('ATI\r')));
      final end = DateTime.now().add(answer);
      while (DateTime.now().isBefore(end) && !buf.contains(0x3E)) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      // Let the rest of a reply that is still arriving land.
      if (buf.contains(0x3E)) await Future<void>.delayed(const Duration(milliseconds: 20));
      final verdict = judgeProbeReply(List.of(buf));
      _log.fine('try $baud baud: ${verdict == null ? 'no answer' : 'answered'}');
      if (verdict != null) return BaudProbeResult(baud, verdict.text, strong: verdict.strong);
    }
    return null;
  } finally {
    await sub.cancel();
  }
}

/// Raised when no line speed got an answer from the adapter.
class BaudNotFound implements Exception {
  BaudNotFound(this.port, this.tried);
  final String port;
  final List<int> tried;
  @override
  String toString() =>
      'No answer from the adapter on $port at ${tried.join(', ')} baud. '
      'Check it is plugged into the car with the ignition on.';
}

/// [ObdTransport] over any [SerialLink]. With [baud] null it finds the speed
/// itself ([probeElmBaud]), trying [preferredBaud] first (the speed that
/// worked last time on this port).
class SerialObdTransport implements ObdTransport {
  SerialObdTransport(
    this.link, {
    required String name,
    this.kind = TransportKind.usb,
    this.baud,
    this.preferredBaud,
    this.onBaudFound,
    this.onStatus,
  }) : _name = name; // ignore: prefer_initializing_formals

  final SerialLink link;
  final String _name;

  /// Fixed line speed, or null to detect it.
  final int? baud;

  /// Tried first when detecting.
  final int? preferredBaud;

  /// Called with the speed that answered, so the app can remember it.
  final void Function(int baud)? onBaudFound;

  /// Progress text for the connection status line.
  final void Function(String text)? onStatus;

  @override
  final TransportKind kind;

  /// The speed in use once connected.
  int? activeBaud;

  /// What the adapter said to ATI while probing, if we probed.
  String? probeReply;

  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  StreamSubscription<Uint8List>? _sub;
  bool _connected = false;

  @override
  String get name => _name;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    final fixed = baud;
    final order = <int>[
      if (preferredBaud != null) preferredBaud!,
      for (final b in elmBaudCandidates)
        if (b != preferredBaud) b,
    ];
    try {
      await link.open(fixed ?? order.first);
    } catch (e) {
      _log.warning('open ${link.id} failed: $e');
      rethrow;
    }
    try {
      if (fixed != null) {
        activeBaud = fixed;
        _log.fine('using $fixed baud');
      } else {
        final r = await probeElmBaud(link,
            candidates: order, onTry: (b) => onStatus?.call('Finding adapter speed… $b baud'));
        if (r == null) throw BaudNotFound(link.id, order);
        activeBaud = r.baud;
        _log.fine('using ${r.baud} baud');
        probeReply = r.reply;
        onBaudFound?.call(r.baud);
      }
      await link.flushInput();
    } catch (_) {
      await link.close();
      rethrow;
    }
    _sub = link.incoming.listen(_in.add);
    _connected = true;
    unawaited(link.closed.then((_) => _lost()));
  }

  void _lost() {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> write(Uint8List data) {
    if (!_connected) throw StateError('not connected');
    return link.write(data);
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    await _sub?.cancel();
    _sub = null;
    try {
      await link.close();
    } catch (_) {}
    if (!_done.isCompleted) _done.complete();
  }
}

/// Serial adapter chips by USB vendor id, for labels in the device lists.
String usbChipName(int? vid, [int? pid]) => switch (vid) {
      0x0403 => 'FTDI',
      0x1A86 => pid == 0x55D4 ? 'WCH CH9102' : 'WCH CH340',
      0x10C4 => 'Silicon Labs CP210x',
      0x067B => 'Prolific PL2303',
      0x0483 => 'STMicro (CDC)',
      0x2341 || 0x2A03 => 'Arduino (CDC)',
      0x239A => 'Adafruit (CDC)',
      0x303A => 'Espressif (CDC)',
      0x16D0 => 'MCS (CDC)',
      null => '',
      _ => 'USB serial',
    };
