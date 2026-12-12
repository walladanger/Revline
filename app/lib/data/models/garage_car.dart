import 'package:obd_core/obd_core.dart';

/// One car in the garage: who it is, the last data Revline read from it, and
/// its own Care (odometer, schedule, service history). Everything is kept on
/// the device and survives disconnecting, so the car can be checked any time.
class GarageCar {
  GarageCar({
    required this.id,
    this.nickname,
    this.vin,
    this.make,
    this.model,
    this.year,
    this.engine,
    this.demo = false,
    this.placeholder = false,
    this.fingerprint,
    this.recalls,
    this.recallsCheckedAt,
    DateTime? added,
    this.lastSeen,
    CarSnapshot? snapshot,
    CarCare? care,
  })  : added = added ?? DateTime.now(),
        snapshot = snapshot ?? CarSnapshot(),
        care = care ?? CarCare();

  /// The VIN for cars that report one (demo cars get a `demo-` prefix), or a
  /// generated `car-…` id.
  final String id;

  /// Name the owner gave the car; null = built from make and model.
  String? nickname;
  String? vin;
  String? make;
  String? model;
  int? year;
  String? engine;

  /// Added by connecting the built-in demo.
  bool demo;

  /// Made automatically to hold Care data before any car was known (the
  /// schedule from before the garage, or Care set up on a fresh install). The
  /// first real car that connects takes it over.
  bool placeholder;

  /// For cars that don't report a VIN: engine computer name + calibration ID,
  /// so the same car is recognised next time.
  String? fingerprint;

  /// Open recalls for this VIN, filled in by a recall lookup (NHTSA or
  /// manufacturer). Null until the first lookup; empty list means none found.
  List<RecallInfo>? recalls;

  /// When recalls were last checked for this car, so the UI can offer to
  /// refresh after a cooldown.
  DateTime? recallsCheckedAt;

  final DateTime added;

  /// Last time Revline was connected to this car.
  DateTime? lastSeen;

  CarSnapshot snapshot;
  CarCare care;

  /// VIN decode (null without a valid VIN).
  VinInfo? get vinInfo {
    final v = vin;
    if (v == null || v.length != 17) return null;
    final i = decodeVin(v);
    return i.valid ? i : null;
  }

  String? get makeOrDecoded {
    if ((make ?? '').isNotEmpty) return make;
    final m = vinInfo?.manufacturer;
    if (m == null || m == 'Unknown') return null;
    // "Audi (SUV)" → "Audi".
    return m.replaceAll(RegExp(r'\s*\(.*\)$'), '');
  }

  int? get yearOrDecoded => year ?? vinInfo?.modelYear;

  /// Engine shown on the panel: the owner's text, else the displacement in
  /// the engine computer's name ("8K5907115N 2.0l R4/4V TF" → "2.0 l").
  String? get engineOrDecoded {
    if ((engine ?? '').isNotEmpty) return engine;
    final ecu = snapshot.ecuName ?? '';
    final m = RegExp(r'(\d\.\d)\s*l\b', caseSensitive: false).firstMatch(ecu);
    return m == null ? null : '${m.group(1)} l';
  }

  /// Display name. [packModel] is the data pack's model name for the VIN.
  String title({String? packModel}) {
    if ((nickname ?? '').trim().isNotEmpty) return nickname!.trim();
    final mk = makeOrDecoded;
    final md = (model ?? '').isNotEmpty ? model : shortModel(packModel);
    if (demo) return md == null ? 'Demo car' : 'Demo ${mk ?? ''} $md'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (mk != null && md != null) return '$mk $md';
    if (mk != null) return mk;
    if (md != null) return md;
    return placeholder ? 'My car' : 'Unnamed car';
  }

  /// "A5 / S5 (8T) (2008 >)" → "A5 / S5 (8T)".
  static String? shortModel(String? m) {
    if (m == null || m.isEmpty) return null;
    return m.replaceAll(RegExp(r'\s*\(\d{4}\s*>\)$'), '');
  }

  Map<String, Object?> toJson() => {
        'id': id,
        if (nickname != null) 'nickname': nickname,
        if (vin != null) 'vin': vin,
        if (make != null) 'make': make,
        if (model != null) 'model': model,
        if (year != null) 'year': year,
        if (engine != null) 'engine': engine,
        if (demo) 'demo': true,
        if (placeholder) 'placeholder': true,
        if (fingerprint != null) 'fingerprint': fingerprint,
        if (recalls != null) 'recalls': [for (final r in recalls!) r.toJson()],
        if (recallsCheckedAt != null) 'recallsCheckedAt': recallsCheckedAt!.toIso8601String(),
        'added': added.toIso8601String(),
        if (lastSeen != null) 'lastSeen': lastSeen!.toIso8601String(),
        'snapshot': snapshot.toJson(),
        'care': care.toJson(),
      };

  factory GarageCar.fromJson(Map<String, dynamic> j) => GarageCar(
        id: j['id'] as String,
        nickname: j['nickname'] as String?,
        vin: j['vin'] as String?,
        make: j['make'] as String?,
        model: j['model'] as String?,
        year: (j['year'] as num?)?.toInt(),
        engine: j['engine'] as String?,
        demo: j['demo'] as bool? ?? false,
        placeholder: j['placeholder'] as bool? ?? false,
        fingerprint: j['fingerprint'] as String?,
        recalls: (j['recalls'] as List?)
            ?.map((e) => RecallInfo.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        recallsCheckedAt: _date(j['recallsCheckedAt']),
        added: _date(j['added']),
        lastSeen: _date(j['lastSeen']),
        snapshot: j['snapshot'] is Map ? CarSnapshot.fromJson(Map<String, dynamic>.from(j['snapshot'] as Map)) : null,
        care: j['care'] is Map ? CarCare.fromJson(Map<String, dynamic>.from(j['care'] as Map)) : null,
      );
}

/// The last data read from a car, kept for viewing while not connected. Each
/// part carries the time it was read.
class CarSnapshot {
  CarSnapshot({
    this.ecuName,
    this.calId,
    this.protocol,
    this.adapter,
    this.link,
    this.adapterVersion,
    this.supportedCount,
    this.identityAt,
    this.voltage,
    this.voltageAt,
    this.dtcs,
    this.freeze,
    this.codesAt,
    this.readiness,
    this.readinessAt,
    this.modules,
    this.modulesAt,
  });

  String? ecuName, calId, protocol, adapter, link, adapterVersion;
  int? supportedCount;
  DateTime? identityAt;

  double? voltage;
  DateTime? voltageAt;

  /// Null = codes never read from this car.
  List<Dtc>? dtcs;
  FreezeFrame? freeze;
  DateTime? codesAt;

  MonitorStatus? readiness;
  DateTime? readinessAt;

  List<ModuleResult>? modules;
  DateTime? modulesAt;

  bool get isEmpty => identityAt == null && codesAt == null && readinessAt == null && modulesAt == null && voltageAt == null;

  Map<String, Object?> toJson() => {
        if (ecuName != null) 'ecu': ecuName,
        if (calId != null) 'calId': calId,
        if (protocol != null) 'protocol': protocol,
        if (adapter != null) 'adapter': adapter,
        if (link != null) 'link': link,
        if (adapterVersion != null) 'adapterVersion': adapterVersion,
        if (supportedCount != null) 'supported': supportedCount,
        if (identityAt != null) 'identityAt': identityAt!.toIso8601String(),
        if (voltage != null) 'voltage': voltage,
        if (voltageAt != null) 'voltageAt': voltageAt!.toIso8601String(),
        if (dtcs != null) 'codes': encodeCodes(dtcs!),
        if (freeze != null) 'freeze': encodeFreeze(freeze!),
        if (codesAt != null) 'codesAt': codesAt!.toIso8601String(),
        if (readiness != null) 'readiness': encodeReadiness(readiness!),
        if (readinessAt != null) 'readinessAt': readinessAt!.toIso8601String(),
        if (modules != null) 'modules': encodeModules(modules!),
        if (modulesAt != null) 'modulesAt': modulesAt!.toIso8601String(),
      };

  factory CarSnapshot.fromJson(Map<String, dynamic> j) {
    T? part<T>(String key, T Function(Map<String, dynamic>) decode) {
      final v = j[key];
      if (v is! Map) return null;
      try {
        return decode(Map<String, dynamic>.from(v));
      } catch (_) {
        return null; // one unreadable part never loses the rest
      }
    }

    return CarSnapshot(
      ecuName: j['ecu'] as String?,
      calId: j['calId'] as String?,
      protocol: j['protocol'] as String?,
      adapter: j['adapter'] as String?,
      link: j['link'] as String?,
      adapterVersion: j['adapterVersion'] as String?,
      supportedCount: (j['supported'] as num?)?.toInt(),
      identityAt: _date(j['identityAt']),
      voltage: (j['voltage'] as num?)?.toDouble(),
      voltageAt: _date(j['voltageAt']),
      dtcs: part('codes', decodeCodes),
      freeze: part('freeze', decodeFreeze),
      codesAt: _date(j['codesAt']),
      readiness: part('readiness', decodeReadiness),
      readinessAt: _date(j['readinessAt']),
      modules: part('modules', decodeModules),
      modulesAt: _date(j['modulesAt']),
    );
  }
}

/// A car's own Care data. Stored in km.
class CarCare {
  CarCare({
    this.odometerKm,
    this.odometerUpdated,
    this.odometerSource = '',
    List<ServiceItem>? items,
    this.scheduleSource = '',
  }) : items = items ?? const [];

  double? odometerKm;
  DateTime? odometerUpdated;
  String odometerSource;
  List<ServiceItem> items;

  /// Label of the manufacturer schedule last applied from a data pack.
  String scheduleSource;

  /// Items with their status, most urgent first; unknown last.
  List<(ServiceItem, ServiceStatus)> sorted({DateTime? now}) {
    final at = now ?? DateTime.now();
    final list = [for (final i in items) (i, evaluateService(i, odometerKm: odometerKm, now: at))];
    int rank((ServiceItem, ServiceStatus) x) => x.$2.state == ServiceState.unknown ? 1 : 0;
    list.sort((a, b) {
      final r = rank(a) - rank(b);
      if (r != 0) return r;
      return a.$2.remainingFraction.compareTo(b.$2.remainingFraction);
    });
    return list;
  }

  int attentionCount({DateTime? now}) =>
      sorted(now: now).where((x) => x.$2.state == ServiceState.overdue || x.$2.state == ServiceState.dueSoon).length;

  Map<String, Object?> toJson() => {
        if (odometerKm != null) 'odoKm': odometerKm,
        if (odometerUpdated != null) 'odoAt': odometerUpdated!.toIso8601String(),
        if (odometerSource.isNotEmpty) 'odoSrc': odometerSource,
        'items': [for (final i in items) i.toJson()],
        if (scheduleSource.isNotEmpty) 'scheduleSource': scheduleSource,
      };

  factory CarCare.fromJson(Map<String, dynamic> j) => CarCare(
        odometerKm: (j['odoKm'] as num?)?.toDouble(),
        odometerUpdated: _date(j['odoAt']),
        odometerSource: j['odoSrc'] as String? ?? '',
        items: [
          for (final x in (j['items'] as List? ?? const []))
            ServiceItem.fromJson(Map<String, Object?>.from(x as Map)),
        ],
        scheduleSource: j['scheduleSource'] as String? ?? '',
      );
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;
