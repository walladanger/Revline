import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_classic_bluetooth/flutter_classic_bluetooth.dart';
import 'package:obd_core/obd_core.dart';

/// Bluetooth Classic SPP (RFCOMM) — Android, plus MFi adapters on iOS later.
/// This is what the cheap blue "ELM327 v1.5/v2.1" dongles speak.
class ClassicObdTransport implements ObdTransport {
  ClassicObdTransport({required this.address, required String name}) : _name = name; // ignore: prefer_initializing_formals

  final String address;
  final String _name;
  final _bt = FlutterClassicBluetooth();
  dynamic _conn; // BtcConnection; kept dynamic to stay resilient to minor API changes.
  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  StreamSubscription<Uint8List>? _sub;
  bool _connected = false;

  @override
  TransportKind get kind => TransportKind.bluetoothClassic;
  @override
  String get name => _name.isEmpty ? address : _name;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    await _bt.requestPermissions();
    Object? last;
    // Some clones only accept an insecure RFCOMM socket.
    for (final secure in [true, false]) {
      try {
        _conn = await _bt.connect(address: address, secure: secure, timeout: const Duration(seconds: 12));
        last = null;
        break;
      } catch (e) {
        last = e;
      }
    }
    if (last != null) throw last;
    final Stream<Uint8List> input = _conn.input as Stream<Uint8List>;
    _sub = input.listen(_in.add, onDone: _closed, onError: (Object _) => _closed());
    _connected = true;
  }

  void _closed() {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> write(Uint8List data) async {
    if (_conn == null) throw StateError('not connected');
    await _conn.output.add(data);
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    await _sub?.cancel();
    try {
      await _conn?.close();
      _conn?.dispose();
    } catch (_) {}
    if (!_done.isCompleted) _done.complete();
  }
}

class PairedDevice {
  PairedDevice(this.name, this.address);
  final String name;
  final String address;
  bool get looksLikeObd {
    final n = name.toUpperCase();
    return n.contains('OBD') || n.contains('ELM') || n.contains('VLINK') || n.contains('V-LINK') || n.contains('MX');
  }
}

Future<List<PairedDevice>> listPairedClassic() async {
  final bt = FlutterClassicBluetooth();
  await bt.requestPermissions();
  final devices = await bt.getPairedDevices();
  final out = [for (final d in devices) PairedDevice(d.name ?? d.address, d.address)];
  out.sort((a, b) => (a.looksLikeObd ? 0 : 1) - (b.looksLikeObd ? 0 : 1));
  return out;
}
