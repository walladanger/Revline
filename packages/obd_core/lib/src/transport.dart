import 'dart:async';
import 'dart:typed_data';

/// The physical/virtual link to an ELM327-compatible adapter.
///
/// Implementations live in the app (BLE, Bluetooth Classic SPP, Wi-Fi TCP,
/// USB serial) or in this package ([DemoTransport]). The protocol layer
/// ([ElmSession]) only ever sees bytes in and bytes out.
enum TransportKind { bluetoothClassic, ble, wifi, usb, demo }

extension TransportKindLabel on TransportKind {
  String get label => switch (this) {
        TransportKind.bluetoothClassic => 'Bluetooth',
        TransportKind.ble => 'Bluetooth LE',
        TransportKind.wifi => 'Wi-Fi',
        TransportKind.usb => 'USB',
        TransportKind.demo => 'Demo',
      };
}

abstract class ObdTransport {
  TransportKind get kind;

  /// Human readable name of the adapter, e.g. "OBDII" or "vLinker MC+".
  String get name;

  /// Raw bytes received from the adapter.
  Stream<Uint8List> get incoming;

  bool get isConnected;

  /// Completes when the link drops unexpectedly (or is closed).
  Future<void> get done;

  Future<void> connect();

  Future<void> write(Uint8List data);

  Future<void> disconnect();
}
