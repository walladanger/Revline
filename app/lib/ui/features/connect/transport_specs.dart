import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/ble_transport.dart';
import '../../../data/services/platform/serial_bits.dart';
import '../../../data/services/usb_otg.dart';

/// Line speeds offered in "Setup & adapter options". null = detect.
const baudChoices = <int?>[null, 9600, 19200, 38400, 57600, 115200, 230400, 500000];

/// Builds the connection recipe for a serial adapter (OTG, desktop USB,
/// desktop Bluetooth COM port). The speed that answered is remembered per
/// adapter and tried first next time, so reconnects skip the probe.
TransportSpec serialSpec({
  required String label,
  required String rememberKey,
  required SerialLink Function() link,
  required TransportKind kind,
  required VehicleRepository repo,
  required SharedPreferences prefs,
  int? baud,
  ObdProtocol? force,
}) {
  final key = 'baud:$rememberKey';
  return TransportSpec(
    label,
    () => SerialObdTransport(
      link(),
      name: label,
      kind: kind,
      baud: baud,
      // Read at every (re)connect so a speed found a moment ago is used.
      preferredBaud: prefs.getInt(key),
      onBaudFound: (b) => prefs.setInt(key, b),
      onStatus: repo.reportProgress,
    ),
    forceProtocol: force,
  );
}

TransportSpec otgSpec(OtgDevice d, {required VehicleRepository repo, required SharedPreferences prefs, int? baud, ObdProtocol? force}) =>
    serialSpec(
      label: d.label,
      rememberKey: d.rememberKey,
      link: () => UsbOtgLink(d),
      kind: TransportKind.usb,
      repo: repo,
      prefs: prefs,
      baud: baud,
      force: force,
    );

TransportSpec desktopPortSpec(DesktopPort p,
        {required VehicleRepository repo, required SharedPreferences prefs, int? baud, ObdProtocol? force}) =>
    serialSpec(
      label: p.label,
      rememberKey: p.rememberKey,
      link: () => createDesktopSerialLink(p.path),
      kind: p.kind == DesktopPortKind.bluetooth ? TransportKind.bluetoothClassic : TransportKind.usb,
      repo: repo,
      prefs: prefs,
      baud: baud,
      force: force,
    );

/// Preference (milliseconds) for how long each BLE channel probe waits for an
/// answer to `ATI`. Default 1500. Slow or sleepy adapters may need more.
const bleProbeMsKey = 'bleProbeMs';

/// BLE adapter. A verified layout is tried first next time and saved only
/// after the protocol handshake confirms that this adapter is working.
TransportSpec bleSpec({
  required String deviceId,
  required String name,
  required SharedPreferences prefs,
  bool isDongle = false,
  ObdProtocol? force,
}) {
  final key = 'bleLayout:$deviceId';
  late BleObdTransport current;
  return TransportSpec(
    name.isEmpty ? deviceId : name,
    () => current = BleObdTransport(
      deviceId: deviceId,
      name: name,
      preferredLayout: prefs.getString(key),
      probeTimeout: Duration(milliseconds: prefs.getInt(bleProbeMsKey) ?? 1500),
      isDongle: isDongle,
      onLayoutFound: (l) async { await prefs.setString(key, l); },
    ),
    forceProtocol: force,
    isDongle: isDongle,
    onAdapterReady: (isCurrent) => current.confirmLayout(isCurrent: isCurrent),
  );
}

