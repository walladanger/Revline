import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'native_port.dart';

/// Windows COM ports over kernel32 (CreateFile / SetCommState / ReadFile).
///
/// The handle is opened synchronous (not overlapped) with read timeouts set
/// so ReadFile returns at once with whatever is buffered; [FfiSerialLink]
/// polls it. That keeps reads and writes from blocking each other, which a
/// synchronous handle would otherwise do.
class WindowsPort implements NativePort {
  WindowsPort(this.handle);

  @override
  final int handle;

  static final _Kernel32 _k = _Kernel32(DynamicLibrary.open('kernel32.dll'));

  static const _invalid = -1;

  /// `COM10` and up need the `\\.\` prefix; it works for all of them.
  static String devicePath(String path) => path.startsWith(r'\\.\') ? path : '\\\\.\\$path';

  static int openRaw(String path, int baud) {
    final p = devicePath(path).toNativeUtf16();
    try {
      final h = _k.createFile(p, 0xC0000000 /* GENERIC_READ|WRITE */, 0, nullptr, 3 /* OPEN_EXISTING */,
          0x80 /* FILE_ATTRIBUTE_NORMAL */, 0);
      if (h == _invalid || h == 0) {
        final e = _k.getLastError();
        throw PortOpenFailed(path, describeError(e), code: e);
      }
      try {
        _k.setupComm(h, 4096, 4096);
        WindowsPort(h)._configure(baud);
        _setTimeouts(h);
        _k.purgeComm(h, 0x0002 | 0x0008); // PURGE_RXABORT | PURGE_RXCLEAR
      } catch (_) {
        _k.closeHandle(h);
        rethrow;
      }
      return h;
    } finally {
      malloc.free(p);
    }
  }

  /// Plain-words text for the errors people actually hit.
  static String describeError(int e) => switch (e) {
        2 || 3 => 'no such port (unplugged?)',
        5 => 'port is busy: another program (OBDeleven, VCDS, a terminal) has it open, or Windows is still setting it up',
        31 => 'the device is not working (check Device Manager for a driver problem)',
        121 => 'the Bluetooth adapter did not answer (is it powered and in range?)',
        1167 => 'the device is not connected',
        _ => 'Windows error $e',
      };

  void _configure(int baud) {
    final dcb = calloc<_Dcb>();
    try {
      dcb.ref.dcbLength = sizeOf<_Dcb>();
      if (_k.getCommState(handle, dcb) == 0) {
        throw PortOpenFailed('COM', 'not a serial port (GetCommState ${_k.getLastError()})');
      }
      dcb.ref
        ..baudRate = baud
        // fBinary=1, fDtrControl=ENABLE (bits 4-5 = 1), fTXContinueOnXoff=1,
        // fRtsControl=ENABLE (bits 12-13 = 1); no CTS/DSR/XON flow control,
        // fAbortOnError=0 so a framing error does not stall the port.
        ..flags = 0x1 | (1 << 4) | (1 << 7) | (1 << 12)
        ..byteSize = 8
        ..parity = 0
        ..stopBits = 0;
      if (_k.setCommState(handle, dcb) == 0) {
        final e = _k.getLastError();
        throw ArgumentError('$baud baud rejected by the driver (Windows error $e)');
      }
    } finally {
      calloc.free(dcb);
    }
  }

  static void _setTimeouts(int h) {
    final t = calloc<_CommTimeouts>();
    try {
      t.ref
        ..readIntervalTimeout = 0xFFFFFFFF // MAXDWORD with zero totals: return at once
        ..readTotalTimeoutMultiplier = 0
        ..readTotalTimeoutConstant = 0
        ..writeTotalTimeoutMultiplier = 0
        ..writeTotalTimeoutConstant = 800;
      _k.setCommTimeouts(h, t);
    } finally {
      calloc.free(t);
    }
  }

  @override
  void setBaud(int baud) => _configure(baud);

  @override
  void setBreak(bool on) {
    final ok = on ? _k.setCommBreak(handle) : _k.clearCommBreak(handle);
    if (ok == 0) throw UnsupportedError('${on ? 'SetCommBreak' : 'ClearCommBreak'} failed (Windows error ${_k.getLastError()})');
  }

  Pointer<Uint32>? _countPtr;

  @override
  int readInto(Pointer<Uint8> buf, int max) {
    final count = _countPtr ??= calloc<Uint32>();
    count.value = 0;
    if (_k.readFile(handle, buf.cast(), max, count, nullptr) == 0) {
      throw PortGone('read failed: ${describeError(_k.getLastError())}');
    }
    return count.value;
  }

  @override
  void write(Uint8List data) {
    if (data.isEmpty) return;
    final buf = malloc<Uint8>(data.length);
    final n = calloc<Uint32>();
    try {
      buf.asTypedList(data.length).setAll(0, data);
      if (_k.writeFile(handle, buf.cast(), data.length, n, nullptr) == 0) {
        throw PortGone('write failed: ${describeError(_k.getLastError())}');
      }
      if (n.value < data.length) throw PortGone('write timed out (${n.value} of ${data.length} bytes)');
    } finally {
      malloc.free(buf);
      calloc.free(n);
    }
  }

  @override
  void flushInput() => _k.purgeComm(handle, 0x0002 | 0x0008);

  @override
  bool alive() {
    final errs = calloc<Uint32>();
    try {
      // Fails once the USB device or Bluetooth link behind the port is gone.
      return _k.clearCommError(handle, errs, nullptr) != 0;
    } finally {
      calloc.free(errs);
    }
  }

  @override
  void close() {
    _k.closeHandle(handle);
    final c = _countPtr;
    if (c != null) calloc.free(c);
    _countPtr = null;
  }

  /// Ask Windows for 1 ms timers while a port is open so polling every 2 ms
  /// really is 2 ms and not the default 15.6 ms tick.
  static void highResTimers(bool on) {
    try {
      final w = DynamicLibrary.open('winmm.dll');
      final f = w.lookupFunction<Uint32 Function(Uint32), int Function(int)>(on ? 'timeBeginPeriod' : 'timeEndPeriod');
      f(1);
    } catch (_) {}
  }
}

/// DCB: 28 bytes. The 32-bit `flags` word holds the fBinary…fAbortOnError
/// bitfield.
final class _Dcb extends Struct {
  @Uint32()
  external int dcbLength;
  @Uint32()
  external int baudRate;
  @Uint32()
  external int flags;
  @Uint16()
  external int wReserved;
  @Uint16()
  external int xonLim;
  @Uint16()
  external int xoffLim;
  @Uint8()
  external int byteSize;
  @Uint8()
  external int parity;
  @Uint8()
  external int stopBits;
  @Int8()
  external int xonChar;
  @Int8()
  external int xoffChar;
  @Int8()
  external int errorChar;
  @Int8()
  external int eofChar;
  @Int8()
  external int evtChar;
  @Uint16()
  external int wReserved1;
}

final class _CommTimeouts extends Struct {
  @Uint32()
  external int readIntervalTimeout;
  @Uint32()
  external int readTotalTimeoutMultiplier;
  @Uint32()
  external int readTotalTimeoutConstant;
  @Uint32()
  external int writeTotalTimeoutMultiplier;
  @Uint32()
  external int writeTotalTimeoutConstant;
}

typedef _CreateFileC = IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr);
typedef _CreateFileD = int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int);
typedef _HC = Int32 Function(IntPtr);
typedef _HD = int Function(int);
typedef _HUC = Int32 Function(IntPtr, Uint32);
typedef _HUD = int Function(int, int);
typedef _HUUC = Int32 Function(IntPtr, Uint32, Uint32);
typedef _HUUD = int Function(int, int, int);
typedef _DcbC = Int32 Function(IntPtr, Pointer<_Dcb>);
typedef _DcbD = int Function(int, Pointer<_Dcb>);
typedef _ToC = Int32 Function(IntPtr, Pointer<_CommTimeouts>);
typedef _ToD = int Function(int, Pointer<_CommTimeouts>);
typedef _RwC = Int32 Function(IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Void>);
typedef _RwD = int Function(int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Void>);
typedef _CceC = Int32 Function(IntPtr, Pointer<Uint32>, Pointer<Void>);
typedef _CceD = int Function(int, Pointer<Uint32>, Pointer<Void>);

class _Kernel32 {
  _Kernel32(DynamicLibrary k)
      : createFile = k.lookupFunction<_CreateFileC, _CreateFileD>('CreateFileW'),
        closeHandle = k.lookupFunction<_HC, _HD>('CloseHandle'),
        setupComm = k.lookupFunction<_HUUC, _HUUD>('SetupComm'),
        getCommState = k.lookupFunction<_DcbC, _DcbD>('GetCommState'),
        setCommState = k.lookupFunction<_DcbC, _DcbD>('SetCommState'),
        setCommTimeouts = k.lookupFunction<_ToC, _ToD>('SetCommTimeouts'),
        purgeComm = k.lookupFunction<_HUC, _HUD>('PurgeComm'),
        readFile = k.lookupFunction<_RwC, _RwD>('ReadFile', isLeaf: true),
        writeFile = k.lookupFunction<_RwC, _RwD>('WriteFile', isLeaf: true),
        clearCommError = k.lookupFunction<_CceC, _CceD>('ClearCommError'),
        setCommBreak = k.lookupFunction<_HC, _HD>('SetCommBreak'),
        clearCommBreak = k.lookupFunction<_HC, _HD>('ClearCommBreak'),
        getLastError = k.lookupFunction<Uint32 Function(), int Function()>('GetLastError', isLeaf: true);

  final _CreateFileD createFile;
  final _HD closeHandle;
  final _HUUD setupComm;
  final _DcbD getCommState, setCommState;
  final _ToD setCommTimeouts;
  final _HUD purgeComm;
  final _RwD readFile, writeFile;
  final _CceD clearCommError;
  final _HD setCommBreak, clearCommBreak;
  final int Function() getLastError;
}
