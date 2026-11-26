import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Odometer + maintenance schedule. Stored in km; displayed in the user's unit.
class CareRepository extends ChangeNotifier {
  CareRepository(this._prefs, {bool imperial = false}) : _imperial = imperial {  // ignore: prefer_initializing_formals
    items = _defaults();
    _load();
  }

  final bool _imperial;

  /// US owners think in round miles; metric owners in round km.
  List<ServiceItem> _defaults() {
    if (!_imperial) return defaultServiceItems();
    double mi(double m) => m * kmPerMile;
    return [
      ServiceItem(id: 'oil', name: 'Engine oil & filter', intervalKm: mi(5000), intervalMonths: 6),
      ServiceItem(id: 'air', name: 'Engine air filter', intervalKm: mi(15000)),
      ServiceItem(id: 'cabin', name: 'Cabin filter', intervalKm: mi(15000), intervalMonths: 12),
      ServiceItem(id: 'rotate', name: 'Tire rotation', intervalKm: mi(5000)),
      ServiceItem(id: 'plugs', name: 'Spark plugs', intervalKm: mi(60000), intervalMonths: 72),
      const ServiceItem(id: 'brakefluid', name: 'Brake fluid', intervalMonths: 24),
      ServiceItem(id: 'trans', name: 'Transmission fluid', intervalKm: mi(60000)),
      ServiceItem(id: 'coolant', name: 'Coolant', intervalKm: mi(100000), intervalMonths: 60),
    ];
  }

  final SharedPreferences _prefs;

  double? odometerKm;
  DateTime? odometerUpdated;
  String odometerSource = '';
  List<ServiceItem> items = const [];
  String? loadError;

  void _load() {
    odometerKm = _prefs.getDouble('odoKm');
    final u = _prefs.getString('odoAt');
    odometerUpdated = u == null ? null : DateTime.tryParse(u);
    odometerSource = _prefs.getString('odoSrc') ?? '';
    final raw = _prefs.getString('careItems');
    if (raw != null) {
      try {
        items = [for (final j in jsonDecode(raw) as List) ServiceItem.fromJson(j as Map<String, Object?>)];
      } catch (e) {
        // Don't silently reset the user's history: keep the raw copy.
        _prefs.setString('careItems.corrupt', raw);
        loadError = 'Your saved schedule could not be read; defaults restored (backup kept).';
      }
    }
  }

  void _save() {
    _prefs.setString('careItems', jsonEncode([for (final i in items) i.toJson()]));
  }

  List<(ServiceItem, ServiceStatus)> get sorted {
    final now = DateTime.now();
    final list = [for (final i in items) (i, evaluateService(i, odometerKm: odometerKm, now: now))];
    int rank((ServiceItem, ServiceStatus) x) => x.$2.state == ServiceState.unknown ? 1 : 0;
    list.sort((a, b) {
      final r = rank(a) - rank(b);
      if (r != 0) return r;
      return a.$2.remainingFraction.compareTo(b.$2.remainingFraction);
    });
    return list;
  }

  int get attentionCount =>
      sorted.where((x) => x.$2.state == ServiceState.overdue || x.$2.state == ServiceState.dueSoon).length;

  void setOdometer(double km, {String source = 'manual'}) {
    odometerKm = km;
    odometerUpdated = DateTime.now();
    odometerSource = source;
    _prefs.setDouble('odoKm', km);
    _prefs.setString('odoAt', odometerUpdated!.toIso8601String());
    _prefs.setString('odoSrc', source);
    notifyListeners();
  }

  /// Distance integrated from vehicle speed while connected.
  double _pendingKm = 0;
  void addDrivenKm(double km) {
    if (odometerKm == null || km <= 0) return;
    _pendingKm += km;
    if (_pendingKm >= 0.1) {
      setOdometer(odometerKm! + _pendingKm, source: 'trip');
      _pendingKm = 0;
    }
  }

  void upsert(ServiceItem item) {
    final i = items.indexWhere((x) => x.id == item.id);
    if (i >= 0) {
      items = [...items]..[i] = item;
    } else {
      items = [...items, item];
    }
    _save();
    notifyListeners();
  }

  void remove(String id) {
    items = items.where((x) => x.id != id).toList();
    _save();
    notifyListeners();
  }

  void recordService(String id, {required double? km, required DateTime date}) {
    final i = items.indexWhere((x) => x.id == id);
    if (i < 0) return;
    upsert(items[i].copyWith(lastKm: km, lastDate: date));
  }

  /// Name of the manufacturer schedule last applied from a data pack.
  String get scheduleSource => _prefs.getString('careScheduleSource') ?? '';

  /// Merge a manufacturer schedule: matching ids get the manual's interval and
  /// name but keep their service history; new items are added; the owner's
  /// own items are left alone.
  void applySchedule(List<ServiceItem> schedule, {required String label}) {
    final next = [...items];
    for (final s in schedule) {
      final i = next.indexWhere((x) => x.id == s.id);
      if (i >= 0) {
        final old = next[i];
        next[i] = ServiceItem(
          id: s.id,
          name: s.name,
          intervalKm: s.intervalKm,
          intervalMonths: s.intervalMonths,
          lastKm: old.lastKm,
          lastDate: old.lastDate,
          notes: s.notes,
        );
      } else {
        next.add(s);
      }
    }
    items = next;
    _prefs.setString('careScheduleSource', label);
    _save();
    notifyListeners();
  }

  void resetDefaults() {
    _prefs.remove('careScheduleSource');
    items = _defaults();
    _save();
    notifyListeners();
  }
}
