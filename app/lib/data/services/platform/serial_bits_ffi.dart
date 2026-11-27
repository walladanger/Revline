import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';
import 'package:serial_ffi/serial_ffi.dart';

import 'serial_api.dart';

/// Windows, macOS and Linux open serial ports directly. (Android and iOS
/// also have dart:ffi but no usable tty devices: Android uses OTG instead.)
bool get desktopSerialAvailable =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

Future<List<DesktopPort>> listDesktopPorts() async {
  if (!desktopSerialAvailable) return const [];
  final ports = await listSerialPorts();
  return [
    for (final p in ports)
      DesktopPort(
        path: p.path,
        label: p.label,
        detail: _detail(p),
        kind: switch (p.kind) {
          SerialPortKind.usb => DesktopPortKind.usb,
          SerialPortKind.bluetooth => DesktopPortKind.bluetooth,
          SerialPortKind.other => DesktopPortKind.other,
        },
        rememberKey: p.rememberKey,
        likelyObd: p.likelyObd,
      ),
  ];
}

String _detail(SerialPortInfo p) {
  String hex(int v) => v.toRadixString(16).padLeft(4, '0').toUpperCase();
  final bits = <String>[
    if (p.kind == SerialPortKind.bluetooth) 'Bluetooth${p.btAddress == null ? '' : ' ${p.btAddress}'}',
    if (p.chip.isNotEmpty) p.chip,
    if (p.vid != null && p.pid != null) '${hex(p.vid!)}:${hex(p.pid!)}',
    if (p.serialNumber != null) 'S/N ${p.serialNumber}',
    if (p.label != p.description && p.description != p.path) p.description,
  ];
  return bits.isEmpty ? p.path : bits.join(' · ');
}

SerialLink createDesktopSerialLink(String path) => FfiSerialLink(path);
