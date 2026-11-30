import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'posix_port.dart';
import 'windows_port.dart';

/// Raised when the port vanished (cable pulled, Bluetooth link gone).
class PortGone implements Exception {
  PortGone(this.reason);
  final String reason;
  @override
  String toString() => 'Port closed: $reason';
}

/// Raised when a port cannot be opened, with a reason a person can act on.
class PortOpenFailed implements Exception {
  PortOpenFailed(this.path, this.reason, {this.code});
  final String path;
  final String reason;
  final int? code;
  @override
  String toString() => 'Could not open $path: $reason';
}

/// A raw OS serial handle (Windows HANDLE or POSIX fd). All calls are
/// synchronous and non-blocking except [open], which can take seconds for a
/// Bluetooth COM port and so runs in a background isolate (see
/// [FfiSerialLink]). The handle is a plain integer, so it can be opened in
/// one isolate and used in another.
abstract class NativePort {
  int get handle;

  /// Reads whatever is waiting into [buf] (up to [max] bytes) and returns the
  /// count, 0 when nothing is waiting. Throws [PortGone] on device loss.
  int readInto(Pointer<Uint8> buf, int max);

  /// Writes everything in [data]; throws [PortGone] on device loss.
  void write(Uint8List data);

  void setBaud(int baud);

  void flushInput();

  /// TX line held low (break) or released.
  void setBreak(bool on);

  /// True while the OS still has the device; used to spot a dead link on
  /// ports that report errors lazily.
  bool alive();

  void close();

  /// Opens [path] at [baud] (8N1, no flow control, DTR+RTS on) and returns
  /// the raw handle. Safe to call from any isolate.
  static int openRaw(String path, int baud) =>
      Platform.isWindows ? WindowsPort.openRaw(path, baud) : PosixPort.openRaw(path, baud);

  /// Wraps a handle from [openRaw].
  static NativePort fromHandle(int handle) =>
      Platform.isWindows ? WindowsPort(handle) : PosixPort(handle);
}
