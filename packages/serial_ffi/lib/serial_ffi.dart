/// Desktop serial ports for Revline: Windows COM (USB and Bluetooth), Linux
/// tty (USB, ACM, rfcomm) and macOS cu.* devices, in pure Dart over
/// dart:ffi. Opened ports implement obd_core's [SerialLink].
library;

export 'src/ffi_serial_link.dart';
export 'src/list_ports.dart';
export 'src/native_port.dart' show PortGone, PortOpenFailed;
export 'src/port_info.dart';
