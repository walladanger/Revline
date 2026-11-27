import 'package:obd_core/obd_core.dart' show usbChipName;

/// What kind of physical link sits behind a serial port.
enum SerialPortKind {
  /// USB-serial chip (FTDI, CH340, CP210x, PL2303) or USB CDC device.
  usb,

  /// Bluetooth Classic SPP port the OS created for a paired adapter
  /// (Windows "Standard Serial over Bluetooth link", macOS cu.<name>,
  /// Linux /dev/rfcommN).
  bluetooth,

  /// Anything else (on-board UART, virtual port).
  other,
}

/// One serial port as the OS lists it.
class SerialPortInfo {
  SerialPortInfo({
    required this.path,
    required this.kind,
    String? description,
    this.vid,
    this.pid,
    this.serialNumber,
    this.manufacturer,
    this.product,
    this.btAddress,
    this.btName,
  }) : description = description ?? path;

  /// What to open: `COM5`, `/dev/ttyUSB0`, `/dev/cu.usbserial-A50285BI`.
  final String path;
  final SerialPortKind kind;

  /// OS description, e.g. "USB-SERIAL CH340 (COM4)".
  final String description;
  final int? vid, pid;
  final String? serialNumber, manufacturer, product;

  /// Bluetooth device address (AA:BB:CC:DD:EE:FF) and paired name, when known.
  final String? btAddress, btName;

  /// Chip family from the USB vendor id ("FTDI", "WCH CH340"…), or a guess
  /// from the device name on macOS.
  String get chip {
    final byId = usbChipName(vid, pid);
    if (byId.isNotEmpty) return byId;
    final p = path.toLowerCase();
    if (p.contains('wchusb')) return 'WCH CH340';
    if (p.contains('slab_usbtouart')) return 'Silicon Labs CP210x';
    if (p.contains('usbmodem') || p.contains('ttyacm')) return 'USB CDC';
    if (p.contains('usbserial')) return 'USB serial';
    return '';
  }

  /// Short name for lists: "OBDII (COM6)", "FT232R USB UART (COM4)".
  String get label {
    final short = path.contains('/') ? path.split('/').last : path;
    final n = btName ?? product;
    if (n != null && n.isNotEmpty) return '$n ($short)';
    if (description != path) return description;
    return short;
  }

  /// Key for remembering per-adapter settings across replugs (the COM number
  /// or ttyUSB index can change; the USB serial number does not).
  String get rememberKey {
    if (serialNumber != null && serialNumber!.isNotEmpty) {
      return 'usb:${_hex(vid)}:${_hex(pid)}:$serialNumber';
    }
    if (btAddress != null) return 'bt:$btAddress';
    return 'port:$path';
  }

  /// Likely an OBD adapter, to sort it to the top of the list.
  bool get likelyObd {
    final text = '${btName ?? ''} ${product ?? ''} $description $path'.toUpperCase();
    if (RegExp('OBD|ELM|VLINK|V-LINK|VGATE|KKL|409|STN|SCANTOOL|VEEPEAK|KONNWEI').hasMatch(text)) return true;
    return const {0x0403, 0x1A86, 0x10C4, 0x067B}.contains(vid);
  }

  static String _hex(int? v) => v == null ? '?' : v.toRadixString(16).padLeft(4, '0');

  @override
  String toString() => 'SerialPortInfo($path, $kind, "$description", chip=$chip, key=$rememberKey)';
}

/// Parses VID/PID from a Windows hardware or instance id
/// ("USB\VID_1A86&PID_7523\…", "FTDIBUS\VID_0403+PID_6001+A50285BIA\0000").
({int? vid, int? pid}) parseVidPid(String id) {
  final v = RegExp(r'VID_([0-9A-Fa-f]{4})').firstMatch(id);
  final p = RegExp(r'PID_([0-9A-Fa-f]{4})').firstMatch(id);
  return (
    vid: v == null ? null : int.parse(v.group(1)!, radix: 16),
    pid: p == null ? null : int.parse(p.group(1)!, radix: 16),
  );
}

/// FTDI's Windows driver puts the chip serial in the instance id:
/// `FTDIBUS\VID_0403+PID_6001+A50285BIA\0000` → `A50285BI` (the last letter
/// is the port index FTDI appends).
String? parseFtdiSerial(String instanceId) {
  final m = RegExp(r'PID_[0-9A-Fa-f]{4}\+([0-9A-Za-z]+)\\').firstMatch(instanceId);
  if (m == null) return null;
  final s = m.group(1)!;
  return s.length > 1 ? s.substring(0, s.length - 1) : s;
}

/// Windows creates two COM ports per paired SPP device. The outgoing one
/// (the one an app must open) carries the device address in its instance id:
/// `BTHENUM\{00001101-…}_LOCALMFG&0002\7&32C5E4B1&0&AABBCCDDEEFF_C00000000`.
/// Returns "AA:BB:CC:DD:EE:FF" for an outgoing port, null for an incoming one.
String? parseBtOutgoingAddress(String instanceId) {
  final m = RegExp(r'&([0-9A-Fa-f]{12})_[0-9A-Fa-f]+$').firstMatch(instanceId);
  if (m == null) return null;
  final a = m.group(1)!.toUpperCase();
  if (a == '000000000000') return null;
  return [for (var i = 0; i < 12; i += 2) a.substring(i, i + 2)].join(':');
}
