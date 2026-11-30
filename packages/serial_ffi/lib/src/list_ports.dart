import 'dart:io';
import 'dart:isolate';

import 'package:obd_core/obd_core.dart' show RevLog;

import 'list_windows.dart';
import 'port_info.dart';

final _log = RevLog.of('serial');

/// Serial ports on this computer, likely OBD adapters first.
///
/// Windows: every COM port SetupAPI knows, with USB VID/PID and the paired
/// name for Bluetooth ports (incoming Bluetooth ports are left out: they
/// cannot reach an adapter). Linux: ttyUSB*, ttyACM*, rfcomm*. macOS: cu.*.
Future<List<SerialPortInfo>> listSerialPorts() async {
  final ports = await Isolate.run(() {
    if (Platform.isWindows) return listWindowsPorts();
    if (Platform.isMacOS) return listMacPorts();
    if (Platform.isLinux) return listLinuxPorts();
    return <SerialPortInfo>[];
  });
  _log.fine('list: ${ports.length} ports');
  return sortPorts(ports);
}

List<SerialPortInfo> sortPorts(List<SerialPortInfo> ports) => ports
  ..sort((a, b) {
    final ao = a.likelyObd ? 0 : 1, bo = b.likelyObd ? 0 : 1;
    if (ao != bo) return ao - bo;
    return _natural(a.path).compareTo(_natural(b.path));
  });

String _natural(String s) => s.replaceAllMapped(RegExp(r'\d+'), (m) => m.group(0)!.padLeft(5, '0'));

// ───────────── Linux ─────────────

/// Reads /sys/class/tty. [sysRoot] and [devRoot] are swappable for tests.
List<SerialPortInfo> listLinuxPorts({String sysRoot = '/sys/class/tty', String devRoot = '/dev'}) {
  final out = <SerialPortInfo>[];
  final dir = Directory(sysRoot);
  if (!dir.existsSync()) return out;
  for (final e in dir.listSync()) {
    final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final isUsb = RegExp(r'^tty(USB|ACM)\d+$').hasMatch(name);
    final isBt = RegExp(r'^rfcomm\d+$').hasMatch(name);
    if (!isUsb && !isBt) continue;
    final dev = '$devRoot/$name';
    if (!File(dev).existsSync() && FileSystemEntity.typeSync(dev) == FileSystemEntityType.notFound) continue;
    if (isBt) {
      out.add(SerialPortInfo(path: dev, kind: SerialPortKind.bluetooth, description: 'Bluetooth serial ($name)'));
      continue;
    }
    String? usbDir;
    try {
      var d = Directory('$sysRoot/$name/device').resolveSymbolicLinksSync();
      for (var i = 0; i < 6; i++) {
        if (File('$d/idVendor').existsSync()) {
          usbDir = d;
          break;
        }
        final parent = Directory(d).parent.path;
        if (parent == d) break;
        d = parent;
      }
    } catch (_) {}
    String? attr(String a) {
      if (usbDir == null) return null;
      try {
        final v = File('$usbDir/$a').readAsStringSync().trim();
        return v.isEmpty ? null : v;
      } catch (_) {
        return null;
      }
    }

    final vid = int.tryParse(attr('idVendor') ?? '', radix: 16);
    final pid = int.tryParse(attr('idProduct') ?? '', radix: 16);
    final product = attr('product');
    out.add(SerialPortInfo(
      path: dev,
      kind: SerialPortKind.usb,
      description: product == null ? name : '$product ($name)',
      vid: vid,
      pid: pid,
      serialNumber: attr('serial'),
      manufacturer: attr('manufacturer'),
      product: product,
    ));
  }
  return out;
}

// ───────────── macOS ─────────────

const _macSkip = {'cu.Bluetooth-Incoming-Port', 'cu.debug-console', 'cu.wlan-debug'};

List<SerialPortInfo> listMacPorts({String devRoot = '/dev'}) {
  final out = <SerialPortInfo>[];
  final dir = Directory(devRoot);
  if (!dir.existsSync()) return out;
  for (final e in dir.listSync()) {
    final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
    if (!name.startsWith('cu.') || _macSkip.contains(name)) continue;
    final usb = RegExp('usbserial|usbmodem|SLAB_USBtoUART|wchusb', caseSensitive: false).hasMatch(name);
    final pretty = name.substring(3).replaceAll(RegExp(r'-(SPPDev|SerialPort|Port)(-\d+)?$'), '');
    out.add(SerialPortInfo(
      path: '$devRoot/$name',
      kind: usb ? SerialPortKind.usb : SerialPortKind.bluetooth,
      description: usb ? name.substring(3) : pretty,
      btName: usb ? null : pretty,
    ));
  }
  return out;
}
