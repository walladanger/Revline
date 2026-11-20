/// Distance/time based maintenance schedule ("Care").
///
/// Everything is stored in kilometres; the UI converts for miles users.
/// An item is due at whichever comes first: distance interval or time interval.
library;

const double kmPerMile = 1.609344;

enum DistanceUnit { km, mi }

extension DistanceUnitX on DistanceUnit {
  String get label => this == DistanceUnit.km ? 'km' : 'mi';
  double fromKm(double km) => this == DistanceUnit.km ? km : km / kmPerMile;
  double toKm(double v) => this == DistanceUnit.km ? v : v * kmPerMile;
}

enum ServiceState { unknown, ok, dueSoon, overdue }

class ServiceItem {
  const ServiceItem({
    required this.id,
    required this.name,
    this.intervalKm,
    this.intervalMonths,
    this.lastKm,
    this.lastDate,
    this.notes = '',
  });

  final String id;
  final String name;
  final double? intervalKm;
  final int? intervalMonths;
  final double? lastKm;
  final DateTime? lastDate;
  final String notes;

  bool get hasHistory => lastKm != null || lastDate != null;

  ServiceItem copyWith({
    String? name,
    double? intervalKm,
    int? intervalMonths,
    double? lastKm,
    DateTime? lastDate,
    String? notes,
    bool clearIntervalKm = false,
    bool clearIntervalMonths = false,
  }) =>
      ServiceItem(
        id: id,
        name: name ?? this.name,
        intervalKm: clearIntervalKm ? null : intervalKm ?? this.intervalKm,
        intervalMonths: clearIntervalMonths ? null : intervalMonths ?? this.intervalMonths,
        lastKm: lastKm ?? this.lastKm,
        lastDate: lastDate ?? this.lastDate,
        notes: notes ?? this.notes,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'intervalKm': intervalKm,
        'intervalMonths': intervalMonths,
        'lastKm': lastKm,
        'lastDate': lastDate?.toIso8601String(),
        'notes': notes,
      };

  factory ServiceItem.fromJson(Map<String, Object?> j) => ServiceItem(
        id: j['id'] as String,
        name: j['name'] as String,
        intervalKm: (j['intervalKm'] as num?)?.toDouble(),
        intervalMonths: (j['intervalMonths'] as num?)?.toInt(),
        lastKm: (j['lastKm'] as num?)?.toDouble(),
        lastDate: j['lastDate'] == null ? null : DateTime.parse(j['lastDate'] as String),
        notes: (j['notes'] as String?) ?? '',
      );
}

class ServiceStatus {
  ServiceStatus({
    required this.state,
    required this.remainingFraction,
    this.kmLeft,
    this.daysLeft,
    this.dueAtKm,
    this.dueDate,
  });

  final ServiceState state;

  /// 1.0 = just serviced, 0.0 = due now, negative = overdue. Drives the bar.
  final double remainingFraction;
  final double? kmLeft;
  final int? daysLeft;
  final double? dueAtKm;
  final DateTime? dueDate;

  /// e.g. "10 000 km left · 12 months left" / "1 200 mi overdue".
  String describe(DistanceUnit unit) {
    if (state == ServiceState.unknown) return 'Tap to record the last service';
    final parts = <String>[];
    if (kmLeft != null) {
      final v = unit.fromKm(kmLeft!.abs()).round();
      parts.add(kmLeft! >= 0 ? '${groupThousands(v)} ${unit.label} left' : '${groupThousands(v)} ${unit.label} overdue');
    }
    if (daysLeft != null) {
      final d = daysLeft!;
      final abs = d.abs();
      final txt = abs >= 60 ? '${(abs / 30.44).round()} months' : '$abs days';
      parts.add(d >= 0 ? '$txt left' : '$txt overdue');
    }
    return parts.join(' · ');
  }
}

/// "Add months" that clamps to the end of shorter months (Jan 31 + 1 = Feb 28).
DateTime addMonths(DateTime d, int months) {
  final y = d.year + ((d.month - 1 + months) ~/ 12);
  final m = (d.month - 1 + months) % 12 + 1;
  final lastDay = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, d.day > lastDay ? lastDay : d.day, d.hour, d.minute);
}

/// [dueSoonFraction]: below this share of the interval remaining → "due soon".
ServiceStatus evaluateService(ServiceItem item, {required double? odometerKm, required DateTime now, double dueSoonFraction = 0.1}) {
  if (!item.hasHistory) {
    return ServiceStatus(state: ServiceState.unknown, remainingFraction: 0);
  }
  double? kmLeft, dueAtKm, fracKm;
  if (item.intervalKm != null && item.lastKm != null && odometerKm != null) {
    dueAtKm = item.lastKm! + item.intervalKm!;
    kmLeft = dueAtKm - odometerKm;
    fracKm = kmLeft / item.intervalKm!;
  }
  int? daysLeft;
  DateTime? dueDate;
  double? fracTime;
  if (item.intervalMonths != null && item.lastDate != null) {
    dueDate = addMonths(item.lastDate!, item.intervalMonths!);
    daysLeft = dueDate.difference(now).inHours ~/ 24;
    final total = dueDate.difference(item.lastDate!).inHours / 24;
    fracTime = total <= 0 ? 0 : daysLeft / total;
  }
  final fracs = [?fracKm, ?fracTime];
  if (fracs.isEmpty) {
    return ServiceStatus(state: ServiceState.unknown, remainingFraction: 0);
  }
  final frac = fracs.reduce((a, b) => a < b ? a : b);
  final state = frac < 0
      ? ServiceState.overdue
      : frac <= dueSoonFraction
          ? ServiceState.dueSoon
          : ServiceState.ok;
  return ServiceStatus(
    state: state,
    remainingFraction: frac,
    kmLeft: kmLeft,
    daysLeft: daysLeft,
    dueAtKm: dueAtKm,
    dueDate: dueDate,
  );
}

String groupThousands(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return b.toString();
}

/// Sensible generic defaults. Owners should check their maintenance booklet.
List<ServiceItem> defaultServiceItems() => const [
      ServiceItem(id: 'oil', name: 'Engine oil & filter', intervalKm: 10000, intervalMonths: 12),
      ServiceItem(id: 'air', name: 'Engine air filter', intervalKm: 20000),
      ServiceItem(id: 'cabin', name: 'Cabin filter', intervalKm: 20000, intervalMonths: 12),
      ServiceItem(id: 'plugs', name: 'Spark plugs', intervalKm: 60000, intervalMonths: 72),
      ServiceItem(id: 'brakefluid', name: 'Brake fluid', intervalMonths: 24),
      ServiceItem(id: 'rotate', name: 'Tyre rotation', intervalKm: 10000),
      ServiceItem(id: 'trans', name: 'Transmission fluid', intervalKm: 60000),
      ServiceItem(id: 'coolant', name: 'Coolant', intervalKm: 100000, intervalMonths: 60),
    ];
