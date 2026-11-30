import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'free_space.dart';

export 'free_space.dart' show parseDfAvailableKb;

/// Folders and device facts Android reports for the data folder choices.
class AndroidStorageInfo {
  const AndroidStorageInfo({
    required this.sdk,
    required this.manufacturer,
    required this.model,
    required this.documents,
    required this.download,
    required this.appExternal,
    required this.sdCards,
  });

  final int sdk;
  final String manufacturer, model, documents, download;
  final String? appExternal;
  final List<String> sdCards;
}

/// Platform storage and device info. Android and iOS go through the
/// "revline/storage" channel; desktop uses dart:io / dart:ffi; web has nothing.
class PlatformStorage {
  static const channel = MethodChannel('revline/storage');

  /// Android folders and device facts; null off Android or when the call fails.
  Future<AndroidStorageInfo?> androidInfo() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final m = await channel.invokeMapMethod<String, dynamic>('info');
      if (m == null) return null;
      return AndroidStorageInfo(
        sdk: (m['sdk'] as num).toInt(),
        manufacturer: m['manufacturer'] as String? ?? '',
        model: m['model'] as String? ?? '',
        documents: m['documents'] as String,
        download: m['download'] as String,
        appExternal: m['appExternal'] as String?,
        sdCards: [
          for (final s in (m['sdCards'] as List? ?? const [])) s as String,
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// True when Revline may write to shared storage: always on API 30+, asks on 29 and older.
  Future<bool> ensureWritePermission() async {
    try {
      final info = await androidInfo();
      if (info == null || info.sdk >= 30) return true;
      if (await channel.invokeMethod<bool>('checkWritePermission') == true) {
        return true;
      }
      return await channel.invokeMethod<bool>('requestWritePermission') == true;
    } catch (_) {
      return false;
    }
  }

  /// One line for the debug-log header. Never throws.
  Future<String> deviceDescription() async {
    try {
      if (kIsWeb) return 'Web';
      switch (defaultTargetPlatform) {
        case TargetPlatform.android:
          final i = await androidInfo();
          return i == null
              ? 'Android'
              : '${i.manufacturer} ${i.model}, Android SDK ${i.sdk}';
        case TargetPlatform.iOS:
          final machine =
              await channel.invokeMethod<String>('machine') ?? 'iOS device';
          final v = RegExp(r'\d+(\.\d+)*')
              .firstMatch(osVersionString())
              ?.group(0);
          return v == null ? machine : '$machine, iOS $v';
        case TargetPlatform.linux:
          return desktopDetail('Linux');
        case TargetPlatform.windows:
          return desktopDetail('Windows');
        case TargetPlatform.macOS:
          return desktopDetail('macOS');
        case TargetPlatform.fuchsia:
          return 'Fuchsia';
      }
    } catch (_) {
      return defaultTargetPlatform.name;
    }
  }
}

/// Free bytes on the volume holding [path]; null when unknown. Never throws.
Future<int?> freeBytes(String path) async {
  try {
    if (kIsWeb) return null;
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      final v = await PlatformStorage.channel.invokeMethod<num>('free', {
        'path': path,
      });
      return v?.toInt();
    }
    return await desktopFreeBytes(path);
  } catch (_) {
    return null;
  }
}
