/// Platform-neutral description of a desktop serial port (COM5,
/// /dev/ttyUSB0, /dev/cu.usbserial-…). Filled in by serial_bits_ffi.dart;
/// the web build gets an empty list from serial_bits_stub.dart.
library;

enum DesktopPortKind { usb, bluetooth, other }

class DesktopPort {
  DesktopPort({
    required this.path,
    required this.label,
    required this.detail,
    required this.kind,
    required this.rememberKey,
    required this.likelyObd,
  });

  /// What to open.
  final String path;

  /// "OBDII (COM6)", "FT232R USB UART (ttyUSB0)".
  final String label;

  /// "FTDI · 0403:6001", "Bluetooth AA:BB:CC:DD:EE:FF".
  final String detail;
  final DesktopPortKind kind;

  /// Key for remembering the adapter's line speed across replugs.
  final String rememberKey;
  final bool likelyObd;
}
