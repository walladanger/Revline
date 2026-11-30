import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:obd_core/obd_core.dart';
import 'package:universal_ble/universal_ble.dart';

import 'log/debug_log.dart';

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

final _log = RevLog.of('ble');

class BleObdTransport implements ObdTransport {
  BleObdTransport({
    required this.deviceId,
    required String name,
    this.preferredLayout,
    this.onLayoutFound,
    this.probeTimeout = const Duration(milliseconds: 900),
  }) : _name = name; // ignore: prefer_initializing_formals

  final String deviceId;
  final String _name;

  /// "service|notify|write" that worked on this device last time, tried first.
  final String? preferredLayout;

  /// Told which characteristic pair answered, so the next connect skips the probe.
  final void Function(String layout)? onLayoutFound;

  /// How long one candidate pair gets to answer a bare CR with a prompt.
  final Duration probeTimeout;

  /// MTU the link agreed on (23 = the BLE default, 20-byte payloads).
  int mtu = 23;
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
    // Android shows a MAC, iOS a per-phone UUID: both hidden on export.
    DebugLog.instance.redactor.note(RedactKind.adapterId, _device.deviceId,
        tag: defaultTargetPlatform == TargetPlatform.android ? 'MAC' : 'DEV');
    _log.fine('connect $name (${_device.deviceId})');
    // Android often fails the first attempt with GATT 133; retry once.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _device.connect(timeout: const Duration(seconds: 15));
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        _log.fine('$name: connect attempt ${attempt + 1} failed: $e');
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    if (lastError != null) {
      _log.info('connect $name failed: $lastError');
      throw lastError;
    }

    await _tuneLink();

    final services = await _device.discoverServices();
    BleCharacteristic? rx, tx;
    BleCharacteristic? find(BleService svc, String uuid) =>
        svc.characteristics.where((c) => _norm(c.uuid) == _norm(uuid)).firstOrNull;

    // 1. The pair that worked on this device last time.
    final pref = preferredLayout?.split('|');
    if (pref != null && pref.length == 3) {
      final svc = services.where((x) => _norm(x.uuid) == _norm(pref[0])).firstOrNull;
      if (svc != null) {
        rx = find(svc, pref[1]);
        tx = find(svc, pref[2]);
        if (rx != null && tx != null) layout = 'saved ${pref.join('/')}';
      }
    }
    // 2. Known adapter layouts.
    if (rx == null || tx == null) {
      rx = tx = null;
      for (final (s, n, w) in _layouts) {
        final svc = services.where((x) => _norm(x.uuid) == _norm(s)).firstOrNull;
        if (svc == null) continue;
        rx = find(svc, n);
        tx = find(svc, w);
        if (rx != null && tx != null) {
          layout = '$s/$n/$w';
          break;
        }
      }
    }
    // 3. Unknown adapter: every notify + write pair on a non-standard service,
    //    and when there is more than one, the pair that answers a CR with ">".
    if (rx == null || tx == null) {
      final pairs = <(BleService, BleCharacteristic, BleCharacteristic)>[
        for (final svc in services.where((s) => !_isStandard(s.uuid)))
          for (final n in svc.characteristics.where((c) =>
              c.properties.contains(CharacteristicProperty.notify) || c.properties.contains(CharacteristicProperty.indicate)))
            for (final w in svc.characteristics.where((c) =>
                c.properties.contains(CharacteristicProperty.write) ||
                c.properties.contains(CharacteristicProperty.writeWithoutResponse)))
              (svc, n, w),
      ];
      if (pairs.length == 1) {
        rx = pairs.single.$2;
        tx = pairs.single.$3;
        layout = 'auto ${pairs.single.$1.uuid}';
      } else {
        for (final (svc, n, w) in pairs) {
          if (await _probe(n, w)) {
            rx = n;
            tx = w;
            layout = 'probed ${svc.uuid}';
            break;
          }
        }
        if ((rx == null || tx == null) && pairs.isNotEmpty) {
          // Nothing answered (adapter asleep?): fall back to the first pair.
          rx = pairs.first.$2;
          tx = pairs.first.$3;
          layout = 'auto ${pairs.first.$1.uuid}';
        }
      }
      if (rx != null && tx != null) {
        final svc = services.firstWhere((s) => s.characteristics.contains(rx));
        onLayoutFound?.call('${svc.uuid}|${rx.uuid}|${tx.uuid}');
      }
    }
    if (rx == null || tx == null) {
      await _device.disconnect();
      throw StateError('No serial characteristic found on "$name". Is this an OBD adapter?');
    }
    _log.fine('$name: layout $layout, MTU $mtu');
    _rx = rx;
    _tx = tx;
    _txNoResponse = tx.properties.contains(CharacteristicProperty.writeWithoutResponse) &&
        !tx.properties.contains(CharacteristicProperty.write);
    // Binary-framed dongles want 19-byte ATT writes so a chunk never straddles
    // their frame boundary; a raw ELM327 takes the full 20.
    _writeChunk = _norm(tx.uuid) == _norm('ffe4') ? 19 : 20;
    _sub = rx.onValueReceived.listen((v) {
      _log.finest(() => 'rx ${v.length} bytes ${hexAscii(v)}');
      _in.add(v);
    });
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

  /// Ask for a bigger MTU and a short connection interval. Both are hints:
  /// adapters that refuse simply keep the defaults.
  Future<void> _tuneLink() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await UniversalBle.requestConnectionPriority(deviceId, BleConnectionPriority.highPerformance);
      } catch (e) {
        _log.fine('$name: connection priority refused: $e');
      }
    }
    try {
      mtu = await _device.requestMtu(247);
    } catch (e) {
      _log.fine('$name: MTU request refused: $e');
    }
  }

  /// Does this notify/write pair answer a bare CR with an ELM prompt?
  Future<bool> _probe(BleCharacteristic n, BleCharacteristic w) async {
    final got = StringBuffer();
    final answered = Completer<bool>();
    StreamSubscription<Uint8List>? sub;
    var ok = false;
    try {
      sub = n.onValueReceived.listen((v) {
        got.write(String.fromCharCodes(v));
        if (got.toString().contains('>') && !answered.isCompleted) answered.complete(true);
      });
      if (n.properties.contains(CharacteristicProperty.notify)) {
        await n.notifications.subscribe();
      } else {
        await n.indications.subscribe();
      }
      final noResponse = w.properties.contains(CharacteristicProperty.writeWithoutResponse) &&
          !w.properties.contains(CharacteristicProperty.write);
      await w.write(Uint8List.fromList(const [0x0D]), withResponse: !noResponse);
      ok = await answered.future.timeout(probeTimeout, onTimeout: () => false);
      return ok;
    } catch (e) {
      _log.fine('$name: probe ${n.uuid}/${w.uuid} failed: $e');
      return false;
    } finally {
      await sub?.cancel();
      if (!ok) {
        try {
          await n.unsubscribe();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> write(Uint8List data) async {
    final tx = _tx;
    if (tx == null) throw StateError('not connected');
    _log.finest(() => 'tx ${data.length} bytes ${hexAscii(data)}');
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
    _log.fine('scan started');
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
    if (_sub != null) _log.fine('scan stopped: ${_found.length} devices (${_found.values.where(_looksLikeObd).length} look like OBD)');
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
