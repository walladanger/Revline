import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_port.dart';

/// Linux and macOS serial ports over libc (open/termios/read/write).
///
/// The two systems agree on the calls but not on the numbers: flag values,
/// the termios struct layout and how speeds are encoded all differ, so they
/// are kept in [_Abi].
class PosixPort implements NativePort {
  PosixPort(this.handle);

  @override
  final int handle;

  static final _Abi _abi = Platform.isMacOS ? _Abi.macos : _Abi.linux;
  static final _Libc _c = _Libc(DynamicLibrary.process(), _abi);

  static int openRaw(String path, int baud) {
    final p = path.toNativeUtf8();
    try {
      final fd = _c.open(p, _abi.oRdwr | _abi.oNoctty | _abi.oNonblock | _abi.oCloexec);
      if (fd < 0) {
        final e = _c.errno;
        throw PortOpenFailed(path, _describeOpenError(e), code: e);
      }
      // Ask for exclusive use so two programs do not fight over the adapter.
      _c.ioctl(fd, _abi.tiocexcl);
      final port = PosixPort(fd);
      try {
        port._configure(baud);
      } catch (_) {
        _c.close(fd);
        rethrow;
      }
      return fd;
    } finally {
      malloc.free(p);
    }
  }

  static String _describeOpenError(int e) {
    if (e == 2) return 'no such port (unplugged?)';
    if (e == 13) {
      return Platform.isLinux
          ? 'permission denied. Add yourself to the "dialout" group (sudo usermod -aG dialout \$USER) and log in again'
          : 'permission denied';
    }
    if (e == 16) return 'port is busy (another program has it open)';
    return 'error $e';
  }

  void _configure(int baud) {
    var speed = _abi.speedCode(baud);
    // Speeds termios has no code for (10400 for K-line): set a standard one,
    // then the real one with termios2 (Linux) or IOSSIOSPEED (macOS).
    final custom = speed == null;
    if (custom) speed = _abi.speedCode(9600);
    if (speed == null) throw ArgumentError('$baud baud is not supported on this system');
    final t = calloc<Uint8>(256);
    try {
      if (_c.tcgetattr(handle, t) != 0) throw PortOpenFailed('fd $handle', 'not a serial port (tcgetattr ${_c.errno})');
      _c.cfmakeraw(t);
      var cflag = _abi.readFlag(t, _abi.cflagOffset);
      cflag |= _abi.clocal | _abi.cread;
      cflag &= ~_abi.crtscts;
      _abi.writeFlag(t, _abi.cflagOffset, cflag);
      // VMIN=1/VTIME=0 with O_NONBLOCK: "no data" reads as EAGAIN and a
      // hang-up reads as 0, so the two can be told apart.
      t[_abi.ccOffset + _abi.vmin] = 1;
      t[_abi.ccOffset + _abi.vtime] = 0;
      if (_c.cfsetispeed(t, speed) != 0 || _c.cfsetospeed(t, speed) != 0) {
        throw ArgumentError('$baud baud rejected');
      }
      if (_c.tcsetattr(handle, 0 /* TCSANOW */, t) != 0) {
        throw ArgumentError('$baud baud rejected by the driver (error ${_c.errno})');
      }
      if (custom) _customSpeed(baud);
    } finally {
      calloc.free(t);
    }
  }

  void _customSpeed(int baud) {
    if (Platform.isMacOS) {
      final sp = calloc<Uint64>()..value = baud;
      try {
        if (_c.ioctlPtr(handle, 0x80085402 /* IOSSIOSPEED */, sp.cast()) != 0) {
          throw ArgumentError('$baud baud rejected by the driver (IOSSIOSPEED error ${_c.errno})');
        }
      } finally {
        calloc.free(sp);
      }
      return;
    }
    // struct termios2 { tcflag_t iflag, oflag, cflag, lflag; cc_t line; cc_t cc[19]; speed_t ispeed, ospeed; } = 44 bytes
    final t2 = calloc<Uint8>(64);
    try {
      if (_c.ioctlPtr(handle, 0x802C542A /* TCGETS2 */, t2.cast()) != 0) {
        throw ArgumentError('$baud baud: TCGETS2 failed (error ${_c.errno})');
      }
      final cflag = (t2 + 8).cast<Uint32>();
      cflag.value = (cflag.value & ~0x100F /* CBAUD */ & ~(0x100F << 16) /* CIBAUD */) | 0x1000 /* BOTHER */;
      (t2 + 36).cast<Uint32>().value = baud;
      (t2 + 40).cast<Uint32>().value = baud;
      if (_c.ioctlPtr(handle, 0x402C542B /* TCSETS2 */, t2.cast()) != 0) {
        throw ArgumentError('$baud baud rejected by the driver (TCSETS2 error ${_c.errno})');
      }
    } finally {
      calloc.free(t2);
    }
  }

  /// The line speed the driver has now (Linux termios2), for tests.
  int? currentSpeed() {
    if (!Platform.isLinux) return null;
    final t2 = calloc<Uint8>(64);
    try {
      if (_c.ioctlPtr(handle, 0x802C542A, t2.cast()) != 0) return null;
      return (t2 + 40).cast<Uint32>().value;
    } finally {
      calloc.free(t2);
    }
  }

  @override
  void setBreak(bool on) {
    final req = Platform.isMacOS ? (on ? 0x2000747B : 0x2000747A) : (on ? 0x5427 : 0x5428); // TIOCSBRK / TIOCCBRK
    if (_c.ioctl(handle, req) != 0) {
      throw UnsupportedError('${on ? 'TIOCSBRK' : 'TIOCCBRK'} failed (error ${_c.errno})');
    }
  }

  @override
  void setBaud(int baud) => _configure(baud);

  @override
  int readInto(Pointer<Uint8> buf, int max) {
    final n = _c.read(handle, buf.cast(), max);
    if (n > 0) return n;
    if (n == 0) throw PortGone('hang-up');
    final e = _c.errno;
    if (e == _abi.eagain || e == 4 /* EINTR */) return 0;
    throw PortGone('read error $e');
  }

  @override
  void write(Uint8List data) {
    if (data.isEmpty) return;
    final buf = malloc<Uint8>(data.length);
    try {
      buf.asTypedList(data.length).setAll(0, data);
      var off = 0;
      final deadline = DateTime.now().add(const Duration(milliseconds: 800));
      while (off < data.length) {
        final n = _c.write(handle, (buf + off).cast(), data.length - off);
        if (n > 0) {
          off += n;
          continue;
        }
        final e = _c.errno;
        if (n < 0 && e != _abi.eagain && e != 4) throw PortGone('write error $e');
        if (DateTime.now().isAfter(deadline)) throw PortGone('write timed out');
        sleep(const Duration(milliseconds: 1));
      }
    } finally {
      malloc.free(buf);
    }
  }

  @override
  void flushInput() => _c.tcflush(handle, _abi.tciflush);

  @override
  bool alive() {
    final t = calloc<Uint8>(256);
    try {
      return _c.tcgetattr(handle, t) == 0;
    } finally {
      calloc.free(t);
    }
  }

  @override
  void close() => _c.close(handle);
}

/// Numbers that differ between Linux (glibc, x86-64 and arm64) and macOS.
class _Abi {
  const _Abi({
    required this.oRdwr,
    required this.oNoctty,
    required this.oNonblock,
    required this.oCloexec,
    required this.eagain,
    required this.tiocexcl,
    required this.tciflush,
    required this.flagSize,
    required this.cflagOffset,
    required this.ccOffset,
    required this.vmin,
    required this.vtime,
    required this.clocal,
    required this.cread,
    required this.crtscts,
    required this.speeds,
    required this.speedIsNumeric,
  });

  final int oRdwr, oNoctty, oNonblock, oCloexec, eagain, tiocexcl, tciflush;

  /// sizeof(tcflag_t) and sizeof(speed_t).
  final int flagSize;
  final int cflagOffset, ccOffset, vmin, vtime, clocal, cread, crtscts;
  final Map<int, int> speeds;
  final bool speedIsNumeric;

  int? speedCode(int baud) => speedIsNumeric ? (speeds.containsKey(baud) ? baud : null) : speeds[baud];

  int readFlag(Pointer<Uint8> t, int off) =>
      flagSize == 8 ? (t + off).cast<Uint64>().value : (t + off).cast<Uint32>().value;

  void writeFlag(Pointer<Uint8> t, int off, int v) {
    if (flagSize == 8) {
      (t + off).cast<Uint64>().value = v;
    } else {
      (t + off).cast<Uint32>().value = v & 0xFFFFFFFF;
    }
  }

  // struct termios { tcflag_t iflag, oflag, cflag, lflag; cc_t line; cc_t cc[32]; speed_t ispeed, ospeed; }
  static const linux = _Abi(
    oRdwr: 2,
    oNoctty: 0x100,
    oNonblock: 0x800,
    oCloexec: 0x80000,
    eagain: 11,
    tiocexcl: 0x540C,
    tciflush: 0,
    flagSize: 4,
    cflagOffset: 8,
    ccOffset: 17,
    vmin: 6,
    vtime: 5,
    clocal: 0x800,
    cread: 0x80,
    crtscts: 0x80000000,
    speedIsNumeric: false,
    speeds: {
      1200: 0x9,
      2400: 0xB,
      4800: 0xC,
      9600: 0xD,
      19200: 0xE,
      38400: 0xF,
      57600: 0x1001,
      115200: 0x1002,
      230400: 0x1003,
      460800: 0x1004,
      500000: 0x1005,
      921600: 0x1007,
      1000000: 0x1008,
      2000000: 0x100B,
    },
  );

  // struct termios { tcflag_t iflag, oflag, cflag, lflag; cc_t cc[20]; speed_t ispeed, ospeed; } (unsigned long fields)
  static const macos = _Abi(
    oRdwr: 2,
    oNoctty: 0x20000,
    oNonblock: 0x4,
    oCloexec: 0x1000000,
    eagain: 35,
    tiocexcl: 0x2000740D,
    tciflush: 1,
    flagSize: 8,
    cflagOffset: 16,
    ccOffset: 32,
    vmin: 16,
    vtime: 17,
    clocal: 0x8000,
    cread: 0x800,
    crtscts: 0x30000,
    speedIsNumeric: true,
    // Standard termios speeds only; 500000 needs IOSSIOSPEED, so the probe
    // skips it on macOS.
    speeds: {1200: 0, 2400: 0, 4800: 0, 9600: 0, 19200: 0, 38400: 0, 57600: 0, 115200: 0, 230400: 0},
  );
}

typedef _OpenC = Int32 Function(Pointer<Utf8>, Int32);
typedef _OpenD = int Function(Pointer<Utf8>, int);
typedef _FdC = Int32 Function(Int32);
typedef _FdD = int Function(int);
typedef _IoctlC = Int32 Function(Int32, UnsignedLong);
typedef _IoctlD = int Function(int, int);
typedef _IoctlPtrC = Int32 Function(Int32, UnsignedLong, VarArgs<(Pointer<Void>,)>);
typedef _IoctlPtrD = int Function(int, int, Pointer<Void>);
typedef _RwC = IntPtr Function(Int32, Pointer<Void>, IntPtr);
typedef _RwD = int Function(int, Pointer<Void>, int);
typedef _TcgetC = Int32 Function(Int32, Pointer<Uint8>);
typedef _TcgetD = int Function(int, Pointer<Uint8>);
typedef _TcsetC = Int32 Function(Int32, Int32, Pointer<Uint8>);
typedef _TcsetD = int Function(int, int, Pointer<Uint8>);
typedef _MakeRawC = Void Function(Pointer<Uint8>);
typedef _MakeRawD = void Function(Pointer<Uint8>);
typedef _SpeedC32 = Int32 Function(Pointer<Uint8>, Uint32);
typedef _SpeedC64 = Int32 Function(Pointer<Uint8>, Uint64);
typedef _SpeedD = int Function(Pointer<Uint8>, int);
typedef _FlushC = Int32 Function(Int32, Int32);
typedef _FlushD = int Function(int, int);
typedef _ErrnoC = Pointer<Int32> Function();

class _Libc {
  _Libc(DynamicLibrary l, _Abi abi)
      : open = l.lookupFunction<_OpenC, _OpenD>('open'),
        close = l.lookupFunction<_FdC, _FdD>('close'),
        ioctl = l.lookupFunction<_IoctlC, _IoctlD>('ioctl'),
        ioctlPtr = l.lookupFunction<_IoctlPtrC, _IoctlPtrD>('ioctl'),
        read = l.lookupFunction<_RwC, _RwD>('read', isLeaf: true),
        write = l.lookupFunction<_RwC, _RwD>('write', isLeaf: true),
        tcgetattr = l.lookupFunction<_TcgetC, _TcgetD>('tcgetattr'),
        tcsetattr = l.lookupFunction<_TcsetC, _TcsetD>('tcsetattr'),
        cfmakeraw = l.lookupFunction<_MakeRawC, _MakeRawD>('cfmakeraw'),
        cfsetispeed = abi.flagSize == 8
            ? l.lookupFunction<_SpeedC64, _SpeedD>('cfsetispeed')
            : l.lookupFunction<_SpeedC32, _SpeedD>('cfsetispeed'),
        cfsetospeed = abi.flagSize == 8
            ? l.lookupFunction<_SpeedC64, _SpeedD>('cfsetospeed')
            : l.lookupFunction<_SpeedC32, _SpeedD>('cfsetospeed'),
        tcflush = l.lookupFunction<_FlushC, _FlushD>('tcflush'),
        _errno = l.lookupFunction<_ErrnoC, _ErrnoC>(Platform.isMacOS ? '__error' : '__errno_location', isLeaf: true);

  final _OpenD open;
  final _FdD close;
  final _IoctlD ioctl;
  final _IoctlPtrD ioctlPtr;
  final _RwD read, write;
  final _TcgetD tcgetattr;
  final _TcsetD tcsetattr;
  final _MakeRawD cfmakeraw;
  final _SpeedD cfsetispeed, cfsetospeed;
  final _FlushD tcflush;
  final Pointer<Int32> Function() _errno;

  int get errno => _errno().value;
}
