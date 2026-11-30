import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:obd_core/obd_core.dart';

/// A Linux pseudo-terminal pair standing in for a USB-serial adapter: the
/// code under test opens [slavePath] like /dev/ttyUSB0; this side plays the
/// ELM327 on the master end. Because a pty master reports the slave's
/// termios, the fake adapter can see the line speed the app picked and
/// answer with noise when it is wrong, exactly like a real UART.
class PtyAdapter {
  PtyAdapter({this.adapterBaud = 38400, DemoElm327? elm}) : elm = elm ?? DemoElm327();

  final int adapterBaud;
  final DemoElm327 elm;
  late final int masterFd;
  late final String slavePath;
  Timer? _poll;
  final _line = StringBuffer();
  final speedsSeen = <int>[];
  final received = BytesBuilder();
  bool _closed = false;

  static final _l = DynamicLibrary.process();
  static final _open = _l.lookupFunction<Int32 Function(Pointer<Utf8>, Int32), int Function(Pointer<Utf8>, int)>('open');
  static final _close = _l.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _grant = _l.lookupFunction<Int32 Function(Int32), int Function(int)>('grantpt');
  static final _unlock = _l.lookupFunction<Int32 Function(Int32), int Function(int)>('unlockpt');
  static final _ptsname = _l.lookupFunction<Pointer<Utf8> Function(Int32), Pointer<Utf8> Function(int)>('ptsname');
  static final _read =
      _l.lookupFunction<IntPtr Function(Int32, Pointer<Void>, IntPtr), int Function(int, Pointer<Void>, int)>('read');
  static final _write =
      _l.lookupFunction<IntPtr Function(Int32, Pointer<Void>, IntPtr), int Function(int, Pointer<Void>, int)>('write');
  static final _tcget =
      _l.lookupFunction<Int32 Function(Int32, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('tcgetattr');
  static final _getospeed = _l.lookupFunction<Uint32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('cfgetospeed');

  static const _codes = {0xD: 9600, 0xE: 19200, 0xF: 38400, 0x1001: 57600, 0x1002: 115200, 0x1003: 230400, 0x1005: 500000};

  void start() {
    final p = '/dev/ptmx'.toNativeUtf8();
    masterFd = _open(p, 2 | 0x100 | 0x800); // O_RDWR | O_NOCTTY | O_NONBLOCK
    malloc.free(p);
    if (masterFd < 0) throw StateError('no /dev/ptmx');
    _grant(masterFd);
    _unlock(masterFd);
    slavePath = _ptsname(masterFd).toDartString();
    _poll = Timer.periodic(const Duration(milliseconds: 2), (_) => _tick());
  }

  /// Line speed the other end has set, or null if unknown.
  static final _ioctlPtr = _l.lookupFunction<Int32 Function(Int32, UnsignedLong, VarArgs<(Pointer<Void>,)>),
      int Function(int, int, Pointer<Void>)>('ioctl');

  /// The slave's output speed from termios2, which also holds speeds that
  /// have no termios code (10400 baud for K-line).
  int? get slaveSpeed2 {
    final t2 = calloc<Uint8>(64);
    try {
      if (_ioctlPtr(masterFd, 0x802C542A /* TCGETS2 */, t2.cast()) != 0) return null;
      return (t2 + 40).cast<Uint32>().value;
    } finally {
      calloc.free(t2);
    }
  }

  int? get slaveBaud {
    final t = calloc<Uint8>(256);
    try {
      if (_tcget(masterFd, t) != 0) return null;
      return _codes[_getospeed(t)];
    } finally {
      calloc.free(t);
    }
  }

  void _tick() {
    if (_closed) return;
    final buf = malloc<Uint8>(512);
    try {
      final n = _read(masterFd, buf.cast(), 512);
      if (n <= 0) return;
      final bytes = Uint8List.fromList(buf.asTypedList(n));
      received.add(bytes);
      final speed = slaveBaud;
      if (speed != null && (speedsSeen.isEmpty || speedsSeen.last != speed)) speedsSeen.add(speed);
      if (speed != adapterBaud) {
        _send(Uint8List.fromList([for (var i = 0; i < n + 2; i++) 0x80 | ((i * 37) & 0x7F)]));
        return;
      }
      for (final b in bytes) {
        if (b == 0x0D) {
          final cmd = _line.toString();
          _line.clear();
          final reply = cmd.trim().isEmpty ? '' : elm.handle(cmd);
          _send(Uint8List.fromList(ascii.encode('$reply\r>')));
        } else if (b != 0x0A) {
          _line.writeCharCode(b);
        }
      }
    } finally {
      malloc.free(buf);
    }
  }

  void _send(Uint8List data) {
    final buf = malloc<Uint8>(data.length);
    buf.asTypedList(data.length).setAll(0, data);
    _write(masterFd, buf.cast(), data.length);
    malloc.free(buf);
  }

  /// Pulls the plug: the slave side sees a hang-up.
  void close() {
    if (_closed) return;
    _closed = true;
    _poll?.cancel();
    _close(masterFd);
  }
}
