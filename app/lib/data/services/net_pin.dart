import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone's Wi-Fi as Android sees it (see NetBridge.kt).
class WifiInfo {
  WifiInfo(Map<Object?, Object?> m)
      : connected = m['connected'] as bool? ?? false,
        internet = m['internet'] as bool? ?? false,
        gateway = m['gateway'] as String?,
        addresses = [for (final a in (m['addresses'] as List?) ?? const []) a as String];

  final bool connected;

  /// Android validated internet on it. An OBD hotspot normally has none.
  final bool internet;

  /// Router address: on adapter hotspots this is usually the adapter itself.
  final String? gateway;
  final List<String> addresses;
}

/// Pins Revline's network traffic to Wi-Fi while a Wi-Fi adapter is in use.
///
/// Without this, Android routes new connections over mobile data when the
/// Wi-Fi has no internet (every OBD hotspot), and 192.168.0.10 is never
/// reached. Reference counted: the finder and a live connection can both
/// hold the pin. No-op off Android.
class NetPin {
  NetPin._();

  static const _ch = MethodChannel('revline/net');
  static int _holds = 0;

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<WifiInfo?> wifiInfo() async {
    if (!_android) return null;
    try {
      final m = await _ch.invokeMapMethod<Object?, Object?>('wifiInfo');
      return m == null ? null : WifiInfo(m);
    } catch (_) {
      return null;
    }
  }

  /// Returns true when traffic is now pinned to Wi-Fi (or nothing to do).
  static Future<bool> hold() async {
    if (!_android) return true;
    _holds++;
    if (_holds > 1) return true;
    try {
      return await _ch.invokeMethod<bool>('bindWifi') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> release() async {
    if (!_android || _holds == 0) return;
    _holds--;
    if (_holds > 0) return;
    try {
      await _ch.invokeMethod<bool>('unbindWifi');
    } catch (_) {}
  }
}
