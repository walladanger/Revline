import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/garage_car.dart';

final _log = RevLog.of('care');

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

  /// Call whenever Care data changes, with every garage car. Cheap; only
  /// notifies on transitions. Each car's items are tracked separately; with
  /// more than one car the notification names the car. [migratedCarId] is the
  /// car that took over the pre-garage schedule, whose old (unprefixed) state
  /// still counts so nothing notifies twice after the update.
  Future<void> check(List<GarageCar> cars, DistanceUnit unit, {required bool enabled, String? migratedCarId}) async {
    final stored = _load();
    final last = {...stored};
    if (migratedCarId != null) {
      for (final e in stored.entries) {
        if (!e.key.contains('/')) last.putIfAbsent('$migratedCarId/${e.key}', () => e.value);
      }
    }
    final current = <(ServiceItem, ServiceStatus)>[];
    final titles = <String, String>{};
    final multi = cars.length > 1;
    for (final car in cars) {
      for (final (item, status) in car.care.sorted()) {
        final key = '${car.id}/${item.id}';
        current.add((
          ServiceItem(
            id: key,
            name: item.name,
            intervalKm: item.intervalKm,
            intervalMonths: item.intervalMonths,
            lastKm: item.lastKm,
            lastDate: item.lastDate,
          ),
          status,
        ));
        titles[key] = multi ? '${car.title()}: ${item.name}' : item.name;
      }
    }
    final (due, next) = reminderTransitions(current, last);
    final changed = jsonEncode(next) != _prefs.getString(_key);
    if (changed) await _prefs.setString(_key, jsonEncode(next));
    if (!enabled || !_ready || due.isEmpty) return;
    for (final (item, status) in due) {
      final overdue = status.state == ServiceState.overdue;
      final name = titles[item.id] ?? item.name;
      try {
        await _plugin.show(
          id: item.id.hashCode & 0x7fffffff,
          title: overdue ? '$name is overdue' : '$name is due soon',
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
        _log.info('reminder posted: ${overdue ? 'overdue' : 'due soon'} (${item.name})');
      } catch (e) {
        _log.warning('reminder could not be posted: $e');
      }
    }
  }
}
