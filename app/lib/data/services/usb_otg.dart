import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:obd_core/obd_core.dart';

import 'log/debug_log.dart';

final _log = RevLog.of('usb');

/// A USB device plugged into the phone or tablet through OTG, as Android
/// reports it (see UsbSerialBridge.kt).
class OtgDevice {
  OtgDevice.fromMap(Map<Object?, Object?> m)
      : id = m['id']! as String,
        vid = m['vid'] as int? ?? 0,
        pid = m['pid'] as int? ?? 0,
        manufacturer = m['manufacturer'] as String?,
        product = m['product'] as String?,
        serial = m['serial'] as String?,
        chip = m['chip'] as String? ?? '',
        supported = m['supported'] as bool? ?? false,
        permitted = m['permitted'] as bool? ?? false;

  /// Android device path, e.g. /dev/bus/usb/001/004 (changes on replug).
  final String id;
  final int vid, pid;
  final String? manufacturer, product, serial;
  final String chip;

  /// Has a serial driver (FTDI, CH340, CP210x, PL2303, CDC).
  final bool supported;

  /// Revline already has the user's permission for it.
  final bool permitted;

  String get vidPid =>
      '${vid.toRadixString(16).padLeft(4, '0')}:${pid.toRadixString(16).padLeft(4, '0')}'.toUpperCase();

  String get label {
    final p = (product ?? '').trim();
    if (p.isNotEmpty) return p;
    if (chip.isNotEmpty) return '$chip adapter';
    return 'USB device $vidPid';
  }

  /// Survives replugging (the /dev/bus/usb path does not).
  String get rememberKey => serial == null ? 'otg:$vidPid' : 'otg:$vidPid:$serial';

  bool get likelyObd {
    final t = '${product ?? ''} ${manufacturer ?? ''}'.toUpperCase();
    return RegExp('OBD|ELM|VLINK|KKL|SCANTOOL|STN|VGATE').hasMatch(t) || const {0x0403, 0x1A86, 0x10C4, 0x067B}.contains(vid);
  }
}

/// Android OTG serial: device list, permission, hot-plug events.
class UsbOtg {
  UsbOtg._();

  static const _method = MethodChannel('revline/usb');
  static const _eventChannel = EventChannel('revline/usb/events');

  /// One platform subscription shared by every listener.
  static final Stream<Map<Object?, Object?>> events =
      _eventChannel.receiveBroadcastStream().map((e) => (e as Map).cast<Object?, Object?>());

  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool>? _ready;

  /// True once the native bridge has answered. Listen to [events] only after
  /// this (an EventChannel with no native side reports an error, e.g. in
  /// widget tests).
  static Future<bool> ready() => _ready ??= () async {
        if (!available) return false;
        try {
          await _method.invokeListMethod<Object?>('list');
          return true;
        } catch (_) {
          return false;
        }
      }();

  static Future<List<OtgDevice>> list() async {
    if (!available) return [];
    final raw = await _method.invokeListMethod<Object?>('list') ?? const [];
    final out = [for (final m in raw) OtgDevice.fromMap((m! as Map).cast<Object?, Object?>())];
    out.sort((a, b) {
      final x = (a.supported ? 0 : 2) + (a.likelyObd ? 0 : 1);
      final y = (b.supported ? 0 : 2) + (b.likelyObd ? 0 : 1);
      return x - y;
    });
    for (final d in out) {
      if (d.serial != null && d.serial!.isNotEmpty) {
        DebugLog.instance.redactor.note(RedactKind.adapterId, d.serial!, tag: 'SERIAL');
      }
    }
    _log.fine('OTG: ${out.length} devices'
        '${out.isEmpty ? '' : ' (${out.map((d) => '${d.vidPid}${d.supported ? '' : ' unsupported'}').join(', ')})'}');
    return out;
  }

  /// Shows Android's "Allow Revline to access …" prompt if needed.
  static Future<bool> requestPermission(String id) async {
    _log.fine('OTG: asking for USB permission');
    final ok = await _method.invokeMethod<bool>('requestPermission', {'id': id}) ?? false;
    _log.info('OTG: USB permission ${ok ? 'allowed' : 'refused'}');
    return ok;
  }

  /// Plug-in events: {t: attached, id, vid, pid, …, launch?} / {t: detached, id}.
  static Stream<OtgDevice> get attached =>
      events.where((e) => e['t'] == 'attached').map(OtgDevice.fromMap);
}

/// [SerialLink] for an OTG adapter. Finds the device again by vendor,
/// product and serial number if Android gave it a new path after a replug.
class UsbOtgLink implements SerialLink {
  UsbOtgLink(this.device);

  OtgDevice device;
  int? _handle;
  StreamSubscription<Map<Object?, Object?>>? _sub;
  final _in = StreamController<Uint8List>.broadcast();
  Completer<void> _closed = Completer<void>();

  /// Why the port closed itself (unplugged, link error).
  String? closeReason;

  @override
  String get id => device.rememberKey;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isOpen => _handle != null;
  @override
  Future<void> get closed => _closed.future;

  Future<OtgDevice> _resolve() async {
    final now = await UsbOtg.list();
    final same = now.where((d) => d.id == device.id).firstOrNull ??
        now.where((d) => d.vid == device.vid && d.pid == device.pid && (device.serial == null || d.serial == device.serial)).firstOrNull;
    if (same == null) throw StateError('${device.label} is not plugged in');
    return same;
  }

  @override
  Future<void> open(int baud) async {
    if (_handle != null) return;
    if (_closed.isCompleted) _closed = Completer<void>();
    device = await _resolve();
    if (!device.supported) throw StateError('${device.label} (${device.vidPid}) is not a USB serial adapter Revline can drive');
    if (!device.permitted && !await UsbOtg.requestPermission(device.id)) {
      throw StateError('USB access was not allowed. Unplug and replug the adapter, then tap Allow.');
    }
    // Listen before opening so the first bytes are not missed.
    _sub = UsbOtg.events.listen(_onEvent);
    try {
      _handle = await UsbOtg._method.invokeMethod<int>('open', {'id': device.id, 'baud': baud});
    } on PlatformException catch (e) {
      await _sub?.cancel();
      _sub = null;
      _log.info('OTG: open ${device.vidPid} failed: ${e.message}');
      throw StateError(e.message ?? 'Could not open the USB adapter');
    }
    closeReason = null;
    _log.fine('OTG: opened ${device.label} (${device.vidPid}) at $baud baud');
  }

  void _onEvent(Map<Object?, Object?> e) {
    final h = _handle;
    if (h == null || e['h'] != h) return;
    switch (e['t']) {
      case 'data':
        final d = e['d']! as Uint8List;
        _log.finest(() => 'rx ${d.length} bytes ${hexAscii(d)}');
        _in.add(d);
      case 'closed':
        closeReason = e['reason'] as String?;
        _log.info('OTG: ${device.vidPid} closed (${closeReason ?? 'no reason'})');
        _finish();
    }
  }

  void _finish() {
    _handle = null;
    _sub?.cancel();
    _sub = null;
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  Future<void> setBaud(int baud) async {
    final h = _handle;
    if (h == null) throw StateError('port closed');
    try {
      await UsbOtg._method.invokeMethod<void>('setBaud', {'h': h, 'baud': baud});
    } on PlatformException catch (e) {
      throw ArgumentError(e.message);
    }
  }

  @override
  Future<void> flushInput() async {
    final h = _handle;
    if (h != null) await UsbOtg._method.invokeMethod<void>('flush', {'h': h});
  }

  @override
  Future<void> setBreak(bool on) async {
    final h = _handle;
    if (h == null) throw StateError('port closed');
    try {
      await UsbOtg._method.invokeMethod<void>('setBreak', {'h': h, 'on': on});
    } on PlatformException catch (e) {
      throw UnsupportedError(e.message ?? 'break not supported');
    }
  }

  @override
  Future<void> write(Uint8List data) async {
    final h = _handle;
    if (h == null) throw StateError('port closed');
    _log.finest(() => 'tx ${data.length} bytes ${hexAscii(data)}');
    await UsbOtg._method.invokeMethod<void>('write', {'h': h, 'data': data});
  }

  @override
  Future<void> close() async {
    final h = _handle;
    if (h != null) {
      try {
        await UsbOtg._method.invokeMethod<void>('close', {'h': h});
      } catch (_) {}
    }
    _finish();
  }
}
