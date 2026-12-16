import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/classic_transport.dart';
import '../../../data/services/platform/io_bits.dart';
import '../../../data/services/platform/serial_bits.dart';
import '../../../data/services/usb_otg.dart';
import 'transport_specs.dart';

enum LastAdapterKind { demo, ble, classic, wifi, otg, port }

/// The adapter that connected last, remembered so one tap brings it back.
class LastAdapter {
  const LastAdapter({
    required this.kind,
    required this.label,
    this.id = '',
    this.host,
    this.port,
    this.isDongle = false,
    this.rememberKey,
    this.bluetoothPort = false,
    this.protocol,
  });

  final LastAdapterKind kind;
  final String label;

  /// BLE device id, Bluetooth address, OTG remember key or serial port path.
  final String id;
  final String? host;
  final int? port;
  final bool isDongle;

  /// Desktop serial ports: the key their line speed is remembered under.
  final String? rememberKey;

  /// Desktop serial port that is really a Bluetooth link (COM port).
  final bool bluetoothPort;
  final ObdProtocol? protocol;

  static const prefsKey = 'lastAdapter';

  String get kindLabel => switch (kind) {
        LastAdapterKind.demo => 'Demo',
        LastAdapterKind.ble => 'Bluetooth LE',
        LastAdapterKind.classic => 'Bluetooth',
        LastAdapterKind.wifi => 'Wi-Fi',
        LastAdapterKind.otg => 'USB',
        LastAdapterKind.port => bluetoothPort ? 'Bluetooth' : 'USB',
      };

  String get detail => switch (kind) {
        LastAdapterKind.demo => 'Simulated car',
        LastAdapterKind.wifi => '$kindLabel · $host:$port',
        _ => id.isEmpty ? kindLabel : '$kindLabel · $id',
      };

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'label': label,
        'id': id,
        if (host != null) 'host': host,
        if (port != null) 'port': port,
        if (isDongle) 'dongle': true,
        if (rememberKey != null) 'remember': rememberKey,
        if (bluetoothPort) 'btPort': true,
        if (protocol != null) 'protocol': protocol!.name,
      };

  static LastAdapter? fromJson(Map<String, Object?> j) {
    final kind = LastAdapterKind.values.asNameMap()[j['kind']];
    final label = j['label'];
    if (kind == null || label is! String) return null;
    return LastAdapter(
      kind: kind,
      label: label,
      id: j['id'] as String? ?? '',
      host: j['host'] as String?,
      port: (j['port'] as num?)?.toInt(),
      isDongle: j['dongle'] == true,
      rememberKey: j['remember'] as String?,
      bluetoothPort: j['btPort'] == true,
      protocol: ObdProtocol.values.asNameMap()[j['protocol']],
    );
  }

  static LastAdapter? load(SharedPreferences prefs) {
    final raw = prefs.getString(prefsKey);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      return j is Map<String, Object?> ? fromJson(j) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(SharedPreferences prefs, {ObdProtocol? selectedProtocol}) =>
      prefs.setString(prefsKey, jsonEncode({
        ...toJson(),
        if (selectedProtocol != null) 'protocol': selectedProtocol.name,
      }));

  static Future<void> forget(SharedPreferences prefs) => prefs.remove(prefsKey);

  /// The connection recipe, or null for a USB OTG adapter (needs the device
  /// list and permission first: see [reconnectLastAdapter]).
  TransportSpec? spec({required VehicleRepository repo, required SharedPreferences prefs, ObdProtocol? force, int? baud}) {
    switch (kind) {
      case LastAdapterKind.demo:
        return TransportSpec(label, () => DemoTransport(), forceProtocol: force);
      case LastAdapterKind.ble:
        return bleSpec(deviceId: id, name: label, prefs: prefs, isDongle: isDongle, force: force);
      case LastAdapterKind.classic:
        return TransportSpec(label, () => ClassicObdTransport(address: id, name: label), forceProtocol: force);
      case LastAdapterKind.wifi:
        final h = host, p = port;
        if (h == null || p == null) return null;
        return TransportSpec(label, () => createWifiTransport(h, p), forceProtocol: force);
      case LastAdapterKind.port:
        return serialSpec(
          label: label,
          rememberKey: rememberKey ?? id,
          link: () => createDesktopSerialLink(id),
          kind: bluetoothPort ? TransportKind.bluetoothClassic : TransportKind.usb,
          repo: repo,
          prefs: prefs,
          baud: baud,
          force: force,
        );
      case LastAdapterKind.otg:
        return null;
    }
  }
}

/// The connection recipe for the remembered adapter, or a message saying
/// why it cannot be done in one tap (OTG adapter unplugged or not allowed).
Future<(TransportSpec?, String?)> resolveLastAdapter(VehicleRepository repo, {ObdProtocol? force}) async {
  final prefs = await SharedPreferences.getInstance();
  final last = LastAdapter.load(prefs);
  if (last == null) return (null, 'No adapter remembered yet.');
  final b = prefs.getInt('baudChoice');
  final baud = baudChoices.contains(b) ? b : null;
  force ??= last.protocol;
  if (last.kind == LastAdapterKind.otg) {
    if (!UsbOtg.available) return (null, 'USB adapters only work on Android.');
    final list = await UsbOtg.list();
    final d = list.where((x) => x.rememberKey == last.id).firstOrNull;
    if (d == null) return (null, '${last.label} is not plugged in.');
    if (!d.permitted && !await UsbOtg.requestPermission(d.id).catchError((Object _) => false)) {
      return (null, 'USB access was not allowed. Tap again and choose Allow.');
    }
    return (rememberAdapterOnSuccess(otgSpec(d, repo: repo, prefs: prefs, baud: baud, force: force), last, prefs), null);
  }
  final spec = last.spec(repo: repo, prefs: prefs, force: force, baud: baud);
  return spec == null ? (null, 'Pick the adapter again.') : (rememberAdapterOnSuccess(spec, last, prefs), null);
}


/// Keep the previous working adapter until this selection answers its handshake.
TransportSpec rememberAdapterOnSuccess(TransportSpec spec, LastAdapter adapter, SharedPreferences prefs) =>
    TransportSpec(spec.label, spec.create,
        forceProtocol: spec.forceProtocol,
        isDongle: spec.isDongle,
        isSimulated: spec.isSimulated,
        onAdapterReady: (isCurrent) async {
          if (!isCurrent()) return;
          await spec.onAdapterReady?.call(isCurrent);
          if (isCurrent()) await adapter.save(prefs, selectedProtocol: spec.forceProtocol ?? ObdProtocol.auto);
        });

