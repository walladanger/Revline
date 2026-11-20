import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which items should notify now: those that got *worse* (ok → due soon →
/// overdue) since we last told the user. Recording a service resets an item.
/// Returns the items to notify and the new state map to persist.
(List<(ServiceItem, ServiceStatus)>, Map<String, String>) reminderTransitions(
  List<(ServiceItem, ServiceStatus)> current,
  Map<String, String> lastNotified,
) {
  int rank(String s) => switch (s) {
        'dueSoon' => 1,
        'overdue' => 2,
        _ => 0,
      };
  final out = <(ServiceItem, ServiceStatus)>[];
  final next = <String, String>{};
  for (final (item, status) in current) {
    final now = status.state.name;
    final before = lastNotified[item.id] ?? 'ok';
    if (rank(now) > rank(before)) out.add((item, status));
    // Remember the current state. A recorded service lowers it back to ok,
    // so the item can notify again next time it comes due.
    next[item.id] = rank(now) == 0 ? 'ok' : now;
  }
  return (out, next);
}

/// Local (on-device) maintenance notifications. No server, no account.
class ReminderService {
  ReminderService(this._prefs);

  final SharedPreferences _prefs;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  static const _key = 'careNotified';

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> init() async {
    if (!_supported) return;
    try {
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: darwin,
          macOS: darwin,
        ),
      );
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  /// Ask once (Android 13+ / iOS). Returns whether notifications are allowed.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) return await android.requestNotificationsPermission() ?? false;
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) return await ios.requestPermissions(alert: true, sound: true, badge: false) ?? false;
    } catch (_) {}
    return false;
  }

  Map<String, String> _load() {
    try {
      return Map<String, String>.from(jsonDecode(_prefs.getString(_key) ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  /// Call whenever Care data changes. Cheap; only notifies on transitions.
  Future<void> check(List<(ServiceItem, ServiceStatus)> items, DistanceUnit unit, {required bool enabled}) async {
    final (due, next) = reminderTransitions(items, _load());
    final changed = jsonEncode(next) != _prefs.getString(_key);
    if (changed) await _prefs.setString(_key, jsonEncode(next));
    if (!enabled || !_ready || due.isEmpty) return;
    for (final (item, status) in due) {
      final overdue = status.state == ServiceState.overdue;
      try {
        await _plugin.show(
          id: item.id.hashCode & 0x7fffffff,
          title: overdue ? '${item.name} is overdue' : '${item.name} is due soon',
          body: status.describe(unit),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'care',
              'Maintenance reminders',
              channelDescription: 'Service items coming due, from Revline Care',
              importance: Importance.defaultImportance,
              priority: Priority.defaultPriority,
            ),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails(),
          ),
        );
      } catch (_) {}
    }
  }
}
