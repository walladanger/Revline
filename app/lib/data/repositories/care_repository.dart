import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/garage_car.dart';
import 'garage_repository.dart';

/// Odometer + maintenance schedule of the **loaded** garage car. Stored in km;
/// displayed in the user's unit. Every car keeps its own Care in the garage;
/// this follows whichever car is loaded.
///
/// With an empty garage it shows the default schedule, and the first change
/// makes a "My car" placeholder that the first connected car takes over.
class CareRepository extends ChangeNotifier {
  CareRepository(SharedPreferences prefs, {bool imperial = false, GarageRepository? garage})
      : _imperial = imperial,
        garage = garage ?? GarageRepository(prefs, imperial: imperial) {
    this.garage.addListener(notifyListeners);
  }

  final bool _imperial;
  final GarageRepository garage;

  @override
  void dispose() {
    garage.removeListener(notifyListeners);
    super.dispose();
  }

  GarageCar? get car => garage.loaded;
  CarCare? get _care => garage.loaded?.care;

  /// The loaded car's Care, making the placeholder car when needed.
  CarCare _writable() => garage.ensureLoaded().care;

  double? get odometerKm => _care?.odometerKm;
  DateTime? get odometerUpdated => _care?.odometerUpdated;
  String get odometerSource => _care?.odometerSource ?? '';
  List<ServiceItem> get items => _care?.items ?? defaultCareItems(imperial: _imperial);
  String? get loadError => garage.loadError;

  List<(ServiceItem, ServiceStatus)> get sorted => (_care ?? CarCare(items: items)).sorted();

  int get attentionCount =>
      sorted.where((x) => x.$2.state == ServiceState.overdue || x.$2.state == ServiceState.dueSoon).length;

  void setOdometer(double km, {String source = 'manual'}) {
    _writable()
      ..odometerKm = km
      ..odometerUpdated = DateTime.now()
      ..odometerSource = source;
    garage.changed();
  }

  /// Distance integrated from vehicle speed while connected. Goes to the
  /// connected car, which may not be the loaded one.
  double _pendingKm = 0;
  void addDrivenKm(double km) {
    final c = garage.connected ?? garage.loaded;
    if (c == null || c.care.odometerKm == null || km <= 0) return;
    _pendingKm += km;
    if (_pendingKm >= 0.1) {
      c.care
        ..odometerKm = c.care.odometerKm! + _pendingKm
        ..odometerUpdated = DateTime.now()
        ..odometerSource = 'trip';
      _pendingKm = 0;
      garage.changed();
    }
  }

  void upsert(ServiceItem item) {
    final care = _writable();
    final i = care.items.indexWhere((x) => x.id == item.id);
    if (i >= 0) {
      care.items = [...care.items]..[i] = item;
    } else {
      care.items = [...care.items, item];
    }
    garage.changed();
  }

  void remove(String id) {
    final care = _writable();
    care.items = care.items.where((x) => x.id != id).toList();
    garage.changed();
  }

  void recordService(String id, {required double? km, required DateTime date}) {
    final i = items.indexWhere((x) => x.id == id);
    if (i < 0) return;
    upsert(items[i].copyWith(lastKm: km, lastDate: date));
  }

  /// Name of the manufacturer schedule last applied from a data pack.
  String get scheduleSource => _care?.scheduleSource ?? '';

  /// Merge a manufacturer schedule: matching ids get the manual's interval and
  /// name but keep their service history; new items are added; the owner's
  /// own items are left alone.
  void applySchedule(List<ServiceItem> schedule, {required String label}) {
    final care = _writable();
    final next = [...care.items];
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
    care
      ..items = next
      ..scheduleSource = label;
    garage.changed();
  }

  void resetDefaults() {
    _writable()
      ..scheduleSource = ''
      ..items = defaultCareItems(imperial: _imperial);
    garage.changed();
  }
}
