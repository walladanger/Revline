import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/garage_car.dart';
import 'vehicle_repository.dart';

/// The cars the owner keeps in Revline, each with its own Care and the last
/// data read from it. One car is *loaded*: the Care tab, the offline Codes tab
/// and the data packs follow it. Connecting to a car loads it (and adds it the
/// first time, found by VIN).
///
/// Stored as one JSON document in shared preferences (key [storeKey]), so it
/// is part of every backup and survives app updates.
class GarageRepository extends ChangeNotifier {
  GarageRepository(this._prefs, {bool imperial = false}) : _imperial = imperial { // ignore: prefer_initializing_formals
    _load();
  }

  static const storeKey = 'garage';
  static const _openKey = 'garageOpen';

  /// The pre-garage Care keys, read once when the garage is first made.
  static const legacyKeys = ['odoKm', 'odoAt', 'odoSrc', 'careItems', 'careScheduleSource'];

  final SharedPreferences _prefs;
  final bool _imperial;

  List<GarageCar> cars = [];
  String? loadedId;

  /// The car Revline is connected to right now (null when not connected).
  String? connectedId;

  /// Set when the saved garage could not be read (a backup copy is kept).
  String? loadError;

  /// Id of the car that took over the pre-garage Care schedule, if any.
  String? get migratedCarId => _prefs.getString('garageMigratedCar');

  /// Panels the owner opened or closed by hand (id → open).
  final Map<String, bool> openOverride = {};

  GarageCar? get loaded => byId(loadedId);
  GarageCar? get connected => byId(connectedId);
  bool get loadedIsConnected => loadedId != null && loadedId == connectedId;

  GarageCar? byId(String? id) {
    if (id == null) return null;
    for (final c in cars) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Cars in panel order: the connected car, then the loaded car, then the
  /// most recently seen.
  List<GarageCar> get ordered {
    final list = [...cars];
    int rank(GarageCar c) => c.id == connectedId ? 0 : (c.id == loadedId ? 1 : 2);
    list.sort((a, b) {
      final r = rank(a) - rank(b);
      if (r != 0) return r;
      final la = a.lastSeen ?? a.added, lb = b.lastSeen ?? b.added;
      return lb.compareTo(la);
    });
    return list;
  }

  /// "All open if they fit": one or two cars start open, three or more start
  /// minimised. A panel the owner opened or closed keeps that choice.
  bool isOpen(String id) => openOverride[id] ?? cars.length <= 2;

  void setOpen(String id, bool open) {
    openOverride[id] = open;
    _prefs.setString(_openKey, jsonEncode(openOverride));
    notifyListeners();
  }

  void setAllOpen(bool open) {
    for (final c in cars) {
      openOverride[c.id] = open;
    }
    _prefs.setString(_openKey, jsonEncode(openOverride));
    notifyListeners();
  }

  // ── storage ──

  void _load() {
    try {
      final o = jsonDecode(_prefs.getString(_openKey) ?? '{}') as Map;
      for (final e in o.entries) {
        if (e.value is bool) openOverride['${e.key}'] = e.value as bool;
      }
    } catch (_) {}
    final raw = _prefs.getString(storeKey);
    if (raw == null) {
      _migrateLegacyCare();
      return;
    }
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      cars = [for (final c in (j['cars'] as List? ?? const [])) GarageCar.fromJson(Map<String, dynamic>.from(c as Map))];
      loadedId = j['loaded'] as String?;
      if (byId(loadedId) == null) loadedId = cars.isEmpty ? null : cars.first.id;
    } catch (e) {
      // Never silently drop the owner's cars: keep the unreadable copy.
      _prefs.setString('$storeKey.corrupt', raw);
      loadError = 'Your saved cars could not be read; a backup copy was kept.';
      cars = [];
      loadedId = null;
    }
  }

  void _save() {
    _prefs.setString(storeKey, jsonEncode({'v': 1, 'loaded': loadedId, 'cars': [for (final c in cars) c.toJson()]}));
  }

  /// Saves and tells the screens. Call after changing a car in place.
  void changed() {
    _save();
    notifyListeners();
  }

  /// Before the garage there was one Care schedule for "the car". It becomes
  /// the Care of the last connected car (or "My car" until a car connects).
  /// The old keys are left as they were.
  void _migrateLegacyCare() {
    final hasLegacy = _prefs.containsKey('careItems') || _prefs.containsKey('odoKm');
    if (!hasLegacy) return;
    final care = CarCare(
      odometerKm: _prefs.getDouble('odoKm'),
      odometerUpdated: DateTime.tryParse(_prefs.getString('odoAt') ?? ''),
      odometerSource: _prefs.getString('odoSrc') ?? '',
      scheduleSource: _prefs.getString('careScheduleSource') ?? '',
      items: defaultCareItems(imperial: _imperial),
    );
    final raw = _prefs.getString('careItems');
    if (raw != null) {
      try {
        care.items = [for (final j in jsonDecode(raw) as List) ServiceItem.fromJson(Map<String, Object?>.from(j as Map))];
      } catch (_) {
        _prefs.setString('careItems.corrupt', raw);
        loadError = 'Your saved schedule could not be read; defaults restored (backup kept).';
      }
    }
    final vin = _cleanVin(_prefs.getString('lastVin'));
    final demoVin = vin == DemoElm327.vin;
    final car = (vin != null && !demoVin)
        ? GarageCar(id: vin, vin: vin, care: care)
        : GarageCar(id: _newId(), placeholder: true, care: care);
    cars = [car];
    loadedId = car.id;
    _prefs.setString('garageMigratedCar', car.id);
    _save();
  }

  // ── owner actions ──

  void load(String id) {
    if (byId(id) == null || loadedId == id) return;
    loadedId = id;
    changed();
  }

  // ── one-shot tab request (top bar → "Car details") ──
  String? _tabCar;
  int? _tab;

  /// Ask the car's panel to show [tab] (0 Overview … 3 Details) next time it
  /// builds. Not saved.
  void requestTab(String id, int tab) {
    _tabCar = id;
    _tab = tab;
    notifyListeners();
  }

  /// The tab asked for [id], once; clears the request without notifying.
  int? takeTabRequest(String id) {
    if (_tabCar != id) return null;
    final t = _tab;
    _tabCar = null;
    _tab = null;
    return t;
  }

  /// Adds a car typed in by the owner and loads it. A VIN already in the
  /// garage updates that car instead of adding a second one.
  GarageCar addManual({
    String? nickname,
    String? vin,
    String? make,
    String? model,
    int? year,
    String? engine,
    double? odometerKm,
  }) {
    final v = _cleanVin(vin);
    final existing = v == null ? null : _findVin(v, demo: false);
    final car = existing ?? GarageCar(id: v ?? _newId(), vin: v, care: CarCare(items: defaultCareItems(imperial: _imperial)));
    car
      ..nickname = _blank(nickname)
      ..make = _blank(make)
      ..model = _blank(model)
      ..year = year
      ..engine = _blank(engine);
    if (odometerKm != null) {
      car.care
        ..odometerKm = odometerKm
        ..odometerUpdated = DateTime.now()
        ..odometerSource = 'manual';
    }
    if (existing == null) cars = [...cars, car];
    loadedId = car.id;
    changed();
    return car;
  }

  /// Edits the owner's fields. Giving a VIN to a car that had none lets
  /// Revline recognise it when it connects.
  void edit(
    GarageCar car, {
    String? nickname,
    String? vin,
    String? make,
    String? model,
    int? year,
    String? engine,
  }) {
    car
      ..nickname = _blank(nickname)
      ..make = _blank(make)
      ..model = _blank(model)
      ..year = year
      ..engine = _blank(engine);
    final v = _cleanVin(vin);
    if (v != null && car.vin == null && _findVin(v, demo: car.demo) == null) {
      car
        ..vin = v
        ..placeholder = false;
    }
    if ((car.nickname ?? car.make ?? car.model) != null) car.placeholder = false;
    changed();
  }

  /// Removes a car with its Care and saved data. Drive files are not touched.
  void remove(String id) {
    cars = cars.where((c) => c.id != id).toList();
    openOverride.remove(id);
    if (loadedId == id) loadedId = cars.isEmpty ? null : ordered.first.id;
    if (connectedId == id) connectedId = null;
    changed();
  }

  /// The loaded car, making a "My car" placeholder when the garage is empty
  /// (Care can be set up before any car is connected or added).
  GarageCar ensureLoaded() {
    final l = loaded;
    if (l != null) return l;
    final car = GarageCar(id: _newId(), placeholder: true, care: CarCare(items: defaultCareItems(imperial: _imperial)));
    cars = [...cars, car];
    loadedId = car.id;
    _save();
    return car;
  }

  // ── following the connection ──

  VehicleRepository? _vehicle;
  Timer? _codesTimer;

  /// Read codes once after a car is found, so its panel shows current codes
  /// without visiting the Codes tab. Tests turn it off.
  bool autoReadCodes = true;
  Duration autoReadDelay = const Duration(seconds: 2);

  List<Dtc>? _seenDtcs;
  MonitorStatus? _seenMonitors;
  List<ModuleResult>? _seenModules;
  DateTime? _voltageSavedAt;

  void attach(VehicleRepository v) {
    _vehicle?.removeListener(_onVehicle);
    _vehicle = v;
    v.addListener(_onVehicle);
    _onVehicle();
  }

  @override
  void dispose() {
    _vehicle?.removeListener(_onVehicle);
    _codesTimer?.cancel();
    super.dispose();
  }

  void _onVehicle() {
    final v = _vehicle;
    if (v == null) return;
    if (!v.isConnected) {
      // A reconnect keeps the car; only a real disconnect lets it go.
      if (connectedId != null && (v.state == ConnState.idle || v.state == ConnState.failed)) {
        connected?.lastSeen = DateTime.now();
        connectedId = null;
        _codesTimer?.cancel();
        changed();
      }
      return;
    }
    if (connectedId == null) {
      if (!v.identityRead) return; // wait until the VIN has been asked for
      final car = _matchOrAdd(v);
      connectedId = car.id;
      loadedId = car.id;
      car.lastSeen = DateTime.now();
      _seenDtcs = null;
      _seenMonitors = null;
      _seenModules = null;
      _voltageSavedAt = null;
      _capture(v, car, force: true);
      changed();
      _scheduleCodesRead(v);
      return;
    }
    final car = connected;
    if (car == null) return;
    if (_capture(v, car)) changed();
  }

  void _scheduleCodesRead(VehicleRepository v) {
    _codesTimer?.cancel();
    if (!autoReadCodes) return;
    final id = connectedId;
    _codesTimer = Timer(autoReadDelay, () {
      if (connectedId != id || !v.isConnected || v.dtcsLoaded || v.busy) return;
      unawaited(v.readCodes());
    });
  }

  /// Copies what changed from the connection into the car. Returns true when
  /// something was saved. Called on every vehicle update, so it only compares
  /// references and a few strings.
  bool _capture(VehicleRepository v, GarageCar car, {bool force = false}) {
    final s = car.snapshot;
    final now = DateTime.now();
    var dirty = force;

    final protocol = v.info?.protocolText.replaceFirst('AUTO, ', '');
    final adapter = v.adapterName;
    if (force ||
        s.ecuName != (v.ecuName ?? s.ecuName) ||
        s.calId != (v.calId ?? s.calId) ||
        s.protocol != (protocol ?? s.protocol) ||
        s.adapter != adapter ||
        s.supportedCount != v.supported.length) {
      s
        ..ecuName = v.ecuName ?? s.ecuName
        ..calId = v.calId ?? s.calId
        ..protocol = protocol ?? s.protocol
        ..adapter = adapter
        ..link = v.transportKind?.label ?? s.link
        ..adapterVersion = v.info?.version ?? s.adapterVersion
        ..supportedCount = v.supported.length
        ..identityAt = now;
      dirty = true;
    }
    final volts = v.voltage;
    if (volts != null && (_voltageSavedAt == null || now.difference(_voltageSavedAt!) >= const Duration(minutes: 1))) {
      s
        ..voltage = volts
        ..voltageAt = now;
      _voltageSavedAt = now;
      dirty = true;
    }
    if (v.dtcsLoaded && !identical(v.dtcs, _seenDtcs)) {
      _seenDtcs = v.dtcs;
      s
        ..dtcs = [...v.dtcs]
        ..freeze = v.freezeFrame
        ..codesAt = now;
      dirty = true;
    }
    if (v.monitors != null && !identical(v.monitors, _seenMonitors)) {
      _seenMonitors = v.monitors;
      s
        ..readiness = v.monitors
        ..readinessAt = now;
      dirty = true;
    }
    if (v.moduleScan != null && !v.scanningModules && !identical(v.moduleScan, _seenModules)) {
      _seenModules = v.moduleScan;
      s
        ..modules = v.moduleScan
        ..modulesAt = v.moduleScanAt ?? now;
      dirty = true;
    }
    return dirty;
  }

  /// The garage car for the car on the line: by VIN, else by engine computer
  /// fingerprint (cars without a VIN), else a new car. The "My car"
  /// placeholder is taken over by the first real car.
  GarageCar _matchOrAdd(VehicleRepository v) {
    final demo = v.isDemo;
    final vin = _cleanVin(v.vin);
    final fp = _fingerprint(v.ecuName, v.calId);
    final l = loaded;
    final adoptable = (!demo && l != null && l.placeholder && l.vin == null) ? l : null;

    if (vin != null) {
      final hit = _findVin(vin, demo: demo);
      if (hit != null) return hit;
      if (adoptable != null) {
        adoptable
          ..vin = vin
          ..placeholder = false;
        return adoptable;
      }
      final car = GarageCar(
        id: demo ? 'demo-$vin' : vin,
        vin: vin,
        demo: demo,
        care: CarCare(items: defaultCareItems(imperial: _imperial)),
      );
      cars = [...cars, car];
      return car;
    }
    if (fp != null) {
      for (final c in cars) {
        if (c.vin == null && c.fingerprint == fp && c.demo == demo) return c;
      }
    }
    if (adoptable != null) {
      adoptable
        ..fingerprint = fp
        ..placeholder = false;
      return adoptable;
    }
    // No VIN and nothing to recognise it by: the loaded car, when it has no
    // VIN or fingerprint of its own either (an older car added by hand, or
    // the one from last time), instead of a new car on every connection.
    if (l != null && l.demo == demo && l.vin == null && (l.fingerprint == null || fp == null)) {
      l.fingerprint ??= fp;
      return l;
    }
    final car = GarageCar(id: _newId(), demo: demo, fingerprint: fp, care: CarCare(items: defaultCareItems(imperial: _imperial)));
    cars = [...cars, car];
    return car;
  }

  GarageCar? _findVin(String vin, {required bool demo}) {
    for (final c in cars) {
      if (c.vin == vin && c.demo == demo) return c;
    }
    return null;
  }

  static String? _fingerprint(String? ecu, String? cal) {
    final e = (ecu ?? '').trim(), c = (cal ?? '').trim();
    if (e.isEmpty && c.isEmpty) return null;
    return '$e|$c';
  }

  static String? _cleanVin(String? vin) {
    final v = (vin ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    return v.length >= 11 ? v : null;
  }

  static String? _blank(String? s) => (s ?? '').trim().isEmpty ? null : s!.trim();

  int _seq = 0;
  String _newId() => 'car-${DateTime.now().microsecondsSinceEpoch}-${_seq++}';
}

/// The starting schedule for a new car. US owners think in round miles,
/// metric owners in round km.
List<ServiceItem> defaultCareItems({required bool imperial}) {
  if (!imperial) return defaultServiceItems();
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
