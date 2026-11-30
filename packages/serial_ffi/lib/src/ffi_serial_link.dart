import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:obd_core/obd_core.dart';

import 'native_port.dart';
import 'windows_port.dart';

final _log = RevLog.of('serial');

/// [SerialLink] over a desktop serial port: `COM5` on Windows,
/// `/dev/ttyUSB0` / `/dev/rfcomm0` on Linux, `/dev/cu.usbserial-…` on macOS.
///
/// Opening runs in a background isolate (a Bluetooth COM port connects to
/// the adapter inside CreateFile, which can take several seconds). After
/// that the port is polled with non-blocking reads: every [pollEvery] while
/// a conversation is going (a write or data in the last 300 ms), every
/// [idlePoll] otherwise, so an idle port costs next to nothing.
class FfiSerialLink implements SerialLink {
  FfiSerialLink(this.path,
      {this.pollEvery = const Duration(milliseconds: 2), this.idlePoll = const Duration(milliseconds: 10)});

  final String path;
  final Duration pollEvery;
  final Duration idlePoll;
  DateTime _lastActivity = DateTime.now();

  @override
  String get id => path;

  NativePort? _port;
  Timer? _poll;
  Pointer<Uint8>? _buf;
  final _in = StreamController<Uint8List>.broadcast();
  Completer<void> _closed = Completer<void>();
  int _ticks = 0;
  static const _bufSize = 4096;

  /// Why the port closed itself, if it did (unplug, link loss).
  String? closeReason;

  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isOpen => _port != null;
  @override
  Future<void> get closed => _closed.future;

  @override
  Future<void> open(int baud) async {
    if (_port != null) return;
    if (_closed.isCompleted) _closed = Completer<void>();
    _log.fine('open $path @ $baud');
    final int handle;
    try {
      handle = await Isolate.run(_openTask(path, baud));
    } catch (e) {
      final why = e is PortOpenFailed ? '${e.reason}${e.code == null ? '' : ' (code ${e.code})'}' : '$e';
      _log.warning('open $path failed: $why');
      rethrow;
    }
    _port = NativePort.fromHandle(handle);
    _buf = malloc<Uint8>(_bufSize);
    closeReason = null;
    if (Platform.isWindows) WindowsPort.highResTimers(true);
    _lastActivity = DateTime.now();
    _schedule();
  }

  void _schedule() {
    if (_port == null) return;
    final busy = DateTime.now().difference(_lastActivity) < const Duration(milliseconds: 300);
    _poll = Timer(busy ? pollEvery : idlePoll, _drain);
  }

  void _drain() {
    final port = _port;
    final buf = _buf;
    if (port == null || buf == null) return;
    try {
      // Read until empty so a burst (multi-frame reply) lands in one go.
      for (var i = 0; i < 16; i++) {
        final n = port.readInto(buf, _bufSize);
        if (n <= 0) break;
        _lastActivity = DateTime.now();
        _in.add(Uint8List.fromList(buf.asTypedList(n)));
      }
      // Some drivers only report a vanished device on a status call (~every 0.5-2.5 s).
      if (++_ticks % 250 == 0 && !port.alive()) throw PortGone('device removed');
    } on PortGone catch (e) {
      _shutdown(e.reason);
      return;
    }
    _schedule();
  }

  @override
  Future<void> setBaud(int baud) async {
    final port = _port;
    if (port == null) throw StateError('port closed');
    port.setBaud(baud);
  }

  @override
  Future<void> flushInput() async {
    _port?.flushInput();
  }

  @override
  Future<void> setBreak(bool on) async {
    final port = _port;
    if (port == null) throw StateError('port closed');
    port.setBreak(on);
  }

  @override
  Future<void> write(Uint8List data) async {
    final port = _port;
    if (port == null) throw StateError('port closed');
    _lastActivity = DateTime.now();
    try {
      port.write(data);
    } on PortGone catch (e) {
      _shutdown(e.reason);
      rethrow;
    }
  }

  void _shutdown(String? reason) {
    final port = _port;
    if (port == null) return;
    closeReason = reason;
    _log.fine(reason == null ? 'close $path' : 'close $path ($reason)');
    _poll?.cancel();
    _poll = null;
    _port = null;
    try {
      port.close();
    } catch (_) {}
    final b = _buf;
    if (b != null) malloc.free(b);
    _buf = null;
    if (Platform.isWindows) WindowsPort.highResTimers(false);
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  Future<void> close() async => _shutdown(null);
}

/// Built outside the class so the closure sent to the isolate captures only
/// the path and speed, not the link (which holds unsendable state).
int Function() _openTask(String path, int baud) => () => NativePort.openRaw(path, baud);
