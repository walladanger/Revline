import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:universal_ble/universal_ble.dart';

/// Known ELM327 BLE GATT layouts: (service, notify, write). Tried in order,
/// then we fall back to "any non-standard service with notify + write".
const _layouts = <(String, String, String)>[
  ('fff0', 'fff1', 'fff2'), // OBDLink CX and most clones
  ('ffe0', 'ffe1', 'ffe1'), // HM-10 style single characteristic
  ('ffe3', 'ffe4', 'ffe4'), // CC254x single-characteristic serial (19-byte writes)
  ('18f0', '2af0', '2af1'), // vLinker MC+/FS BLE
  ('6e400001-b5a3-f393-e0a9-e50e24dcca9e', '6e400003-b5a3-f393-e0a9-e50e24dcca9e', '6e400002-b5a3-f393-e0a9-e50e24dcca9e'), // Nordic UART
];

String _norm(String uuid) {
  final u = uuid.toLowerCase();
  if (u.length == 4) return '0000$u-0000-1000-8000-00805f9b34fb';
  return u;
}

bool _isStandard(String uuid) {
  final u = uuid.toLowerCase();
  // 0x1800 generic access, 0x1801 generic attribute, 0x180A device info, 0x180F battery
  return u.startsWith('00001800') || u.startsWith('00001801') || u.startsWith('0000180a') || u.startsWith('0000180f');
}

class BleObdTransport implements ObdTransport {
  BleObdTransport({required this.deviceId, required String name}) : _name = name; // ignore: prefer_initializing_formals

  final String deviceId;
  final String _name;
  late final BleDevice _device = BleDevice(deviceId: deviceId, name: _name);
  BleCharacteristic? _rx, _tx;
  bool _txNoResponse = false;
  int _writeChunk = 20;
  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  StreamSubscription<Uint8List>? _sub;
  StreamSubscription<bool>? _connSub;
  bool _connected = false;

  /// Which layout was matched, for the adapter info screen.
  String layout = '';

  @override
  TransportKind get kind => TransportKind.ble;
  @override
  String get name => _name.isEmpty ? deviceId : _name;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    Object? lastError;
    // Android often fails the first attempt with GATT 133; retry once.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _device.connect(timeout: const Duration(seconds: 15));
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    if (lastError != null) throw lastError;

    final services = await _device.discoverServices();
    BleCharacteristic? rx, tx;
    for (final (s, n, w) in _layouts) {
      final svc = services.where((x) => _norm(x.uuid) == _norm(s)).firstOrNull;
      if (svc == null) continue;
      rx = svc.characteristics.where((c) => _norm(c.uuid) == _norm(n)).firstOrNull;
      tx = svc.characteristics.where((c) => _norm(c.uuid) == _norm(w)).firstOrNull;
      if (rx != null && tx != null) {
        layout = '$s/$n/$w';
        break;
      }
    }
    if (rx == null || tx == null) {
      for (final svc in services.where((s) => !_isStandard(s.uuid))) {
        final n = svc.characteristics.where((c) =>
            c.properties.contains(CharacteristicProperty.notify) || c.properties.contains(CharacteristicProperty.indicate));
        final w = svc.characteristics.where((c) =>
            c.properties.contains(CharacteristicProperty.write) ||
            c.properties.contains(CharacteristicProperty.writeWithoutResponse));
        if (n.isNotEmpty && w.isNotEmpty) {
          rx = n.first;
          tx = w.first;
          layout = 'auto ${svc.uuid}';
          break;
        }
      }
    }
    if (rx == null || tx == null) {
      await _device.disconnect();
      throw StateError('No serial characteristic found on "$name". Is this an OBD adapter?');
    }
    _rx = rx;
    _tx = tx;
    _txNoResponse = tx.properties.contains(CharacteristicProperty.writeWithoutResponse) &&
        !tx.properties.contains(CharacteristicProperty.write);
    // Binary-framed dongles want 19-byte ATT writes so a chunk never straddles
    // their frame boundary; a raw ELM327 takes the full 20.
    _writeChunk = _norm(tx.uuid) == _norm('ffe4') ? 19 : 20;
    _sub = rx.onValueReceived.listen(_in.add);
    if (rx.properties.contains(CharacteristicProperty.notify)) {
      await rx.notifications.subscribe();
    } else {
      await rx.indications.subscribe();
    }
    _connected = true;
    _connSub = _device.connectionStream.listen((c) {
      if (!c && _connected) {
        _connected = false;
        if (!_done.isCompleted) _done.complete();
      }
    });
  }

  @override
  Future<void> write(Uint8List data) async {
    final tx = _tx;
    if (tx == null) throw StateError('not connected');
    // Default ATT MTU is 23 → 20 byte payloads; some dongles need 19.
    for (var i = 0; i < data.length; i += _writeChunk) {
      final end = i + _writeChunk > data.length ? data.length : i + _writeChunk;
      await tx.write(data.sublist(i, end), withResponse: !_txNoResponse);
    }
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    await _sub?.cancel();
    await _connSub?.cancel();
    try {
      await _rx?.unsubscribe();
    } catch (_) {}
    try {
      await _device.disconnect();
    } catch (_) {}
    if (!_done.isCompleted) _done.complete();
  }
}

/// Scan helper for the Connect sheet.
class BleScanner {
  final _found = <String, BleDevice>{};
  final _ctrl = StreamController<List<BleDevice>>.broadcast();
  StreamSubscription<BleDevice>? _sub;

  Stream<List<BleDevice>> get results => _ctrl.stream;

  Future<void> start() async {
    await UniversalBle.requestPermissions();
    _found.clear();
    _sub = UniversalBle.scanStream.listen((d) {
      if ((d.name ?? '').isEmpty && d.services.isEmpty) return;
      _found[d.deviceId] = d;
      final list = _found.values.toList()
        ..sort((a, b) {
          final ao = _looksLikeObd(a) ? 0 : 1, bo = _looksLikeObd(b) ? 0 : 1;
          if (ao != bo) return ao - bo;
          return (b.rssi ?? -200).compareTo(a.rssi ?? -200);
        });
      _ctrl.add(list);
    });
    await UniversalBle.startScan(skipDuplicates: true);
  }

  static bool _looksLikeObd(BleDevice d) {
    final n = (d.name ?? '').toUpperCase();
    return n.contains('OBD') || n.contains('ELM') || n.contains('VLINK') || n.contains('VEEPEAK') ||
        n.contains('IOS-VLINK') || n.contains('CX') || n.contains('KONNWEI') || n.contains('VGATE');
  }

  bool looksLikeObd(BleDevice d) => _looksLikeObd(d);

  /// True for the native binary-framed dongle, which advertises a distinctive
  /// name and needs a different client than a raw ELM327. The name is the only
  /// signal available before GATT discovery; the transport re-checks the
  /// characteristic once connected.
  bool looksLikeBinaryDongle(BleDevice d) {
    final n = (d.name ?? '').toUpperCase();
    return n.contains('ELEVEN') || n.contains('OBD11');
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
  }

  void dispose() {
    stop();
    _ctrl.close();
  }
}
