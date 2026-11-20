/// Values the car doesn't report directly but we can derive from what it does:
/// fuel rate, fuel economy, boost, commanded AFR, plus a running trip and a
/// 0–60 mph / 0–100 km/h timer.
library;

import '../pids/pid_table.dart';

/// Computed "virtual PIDs". Ids are above 0xFF so they can never collide with a
/// real Mode 01 PID and are never sent to the car.
abstract final class CPid {
  static const fuelRate = 0x1001;
  static const economy = 0x1002;
  static const tripEconomy = 0x1003;
  static const tripDistance = 0x1004;
  static const tripFuel = 0x1005;
  static const boost = 0x1006;
  static const afr = 0x1007;
}

double _none(List<int> _) => double.nan;

const computedPids = <PidDef>[
  PidDef(CPid.fuelRate, 'Fuel rate (calculated)', 'L/h', 0, _none,
      short: 'Fuel rate', max: 40, decimals: 2, category: PidCategory.computed),
  PidDef(CPid.economy, 'Fuel economy (instant)', 'L/100km', 0, _none,
      short: 'Economy', max: 30, decimals: 1, category: PidCategory.computed),
  PidDef(CPid.tripEconomy, 'Fuel economy (trip average)', 'L/100km', 0, _none,
      short: 'Trip economy', max: 30, decimals: 1, category: PidCategory.computed),
  PidDef(CPid.tripDistance, 'Trip distance', 'km', 0, _none,
      short: 'Trip', max: 1000, decimals: 1, category: PidCategory.computed),
  PidDef(CPid.tripFuel, 'Trip fuel used', 'L', 0, _none,
      short: 'Trip fuel', max: 80, decimals: 2, category: PidCategory.computed),
  PidDef(CPid.boost, 'Boost pressure (MAP − baro)', 'kPa', 0, _none,
      short: 'Boost', min: -100, max: 200, decimals: 0, category: PidCategory.computed),
  PidDef(CPid.afr, 'Air-fuel ratio (commanded)', 'AFR', 0, _none,
      short: 'AFR cmd', min: 8, max: 22, decimals: 1, category: PidCategory.computed),
];

/// Real PIDs each computed value needs (any one of each inner set).
const computedInputs = <int, List<Set<int>>>{
  CPid.fuelRate: [{0x5E, 0x10}],
  CPid.economy: [{0x5E, 0x10}, {0x0D}],
  CPid.tripEconomy: [{0x5E, 0x10}, {0x0D}],
  CPid.tripDistance: [{0x0D}],
  CPid.tripFuel: [{0x5E, 0x10}],
  CPid.boost: [{0x0B}],
  CPid.afr: [{0x44}],
};

/// Computed values whose inputs this car supports (empty [supported] = unknown → all).
List<PidDef> availableComputed(Set<int> supported) => [
      for (final p in computedPids)
        if (supported.isEmpty || computedInputs[p.pid]!.every((any) => any.any(supported.contains))) p,
    ];

/// Real PIDs to poll so [wanted] computed values can be produced.
Set<int> inputsFor(Iterable<int> wanted, Set<int> supported) {
  final out = <int>{};
  for (final id in wanted) {
    for (final any in computedInputs[id] ?? const <Set<int>>[]) {
      final pick = any.firstWhere((p) => supported.isEmpty || supported.contains(p), orElse: () => any.first);
      out.add(pick);
    }
  }
  if (out.contains(0x0B)) out.add(0x33); // baro, read slowly
  if (out.contains(0x10)) out.addAll([0x51, 0x52, 0x44].where((p) => supported.isEmpty || supported.contains(p)));
  return out;
}

enum AccelState { waiting, armed, running, done }

/// 0 → target speed timer. Arms when the car is stopped, starts on the first
/// movement, stops when the target is crossed. Crossing times are linearly
/// interpolated between samples, so accuracy isn't limited to the poll rate.
class AccelTimer {
  AccelTimer({this.targetKmh = 96.5606}); // 60 mph

  double targetKmh;
  AccelState state = AccelState.waiting;
  Duration? last;
  Duration? best;
  Duration elapsed = Duration.zero;
  DateTime? _start;
  double? _prevV;
  DateTime? _prevAt;

  void reset() {
    state = AccelState.waiting;
    last = null;
    best = null;
    elapsed = Duration.zero;
    _start = null;
  }

  DateTime _interp(DateTime a, double va, DateTime b, double vb, double target) {
    if (vb == va) return b;
    final f = ((target - va) / (vb - va)).clamp(0.0, 1.0);
    return a.add(Duration(microseconds: (b.difference(a).inMicroseconds * f).round()));
  }

  void update(double kmh, DateTime at) {
    final pv = _prevV, pa = _prevAt;
    switch (state) {
      case AccelState.waiting:
      case AccelState.done:
        if (kmh < 1.0) state = AccelState.armed;
      case AccelState.armed:
        if (kmh >= 1.0) {
          _start = (pv != null && pa != null && pv < 1.0) ? _interp(pa, pv, at, kmh, 0.5) : at;
          state = AccelState.running;
          if (kmh >= targetKmh) _finish(at);
        }
      case AccelState.running:
        if (kmh < 0.5) {
          state = AccelState.armed; // aborted: stopped again
          elapsed = Duration.zero;
        } else if (kmh >= targetKmh) {
          final cross = (pv != null && pa != null) ? _interp(pa, pv, at, kmh, targetKmh) : at;
          _finish(cross);
        } else {
          elapsed = at.difference(_start!);
        }
    }
    _prevV = kmh;
    _prevAt = at;
  }

  void _finish(DateTime cross) {
    final d = cross.difference(_start!);
    last = d;
    elapsed = d;
    if (best == null || d < best!) best = d;
    state = AccelState.done;
  }
}

/// Integrates distance and fuel over time and derives the computed PIDs.
class TripComputer {
  TripComputer({this.idleKmh = 2});

  final double idleKmh;
  double distanceKm = 0;
  double fuelL = 0;
  Duration driving = Duration.zero;
  Duration idling = Duration.zero;
  double maxKmh = 0;
  DateTime? started;
  DateTime? _last;
  double? _lastFuelLph;
  double? _lastKmh;
  final accel = AccelTimer();

  void reset() {
    distanceKm = 0;
    fuelL = 0;
    driving = Duration.zero;
    idling = Duration.zero;
    maxKmh = 0;
    started = null;
    _last = null;
  }

  Duration get total => driving + idling;
  double? get avgKmh => total.inMilliseconds == 0 ? null : distanceKm / (total.inMilliseconds / 3600000);
  double? get avgLper100 => distanceKm < 0.1 ? null : fuelL / distanceKm * 100;
  double get idleShare => total.inMilliseconds == 0 ? 0 : idling.inMilliseconds / total.inMilliseconds;

  /// Fuel flow in L/h from PID 5E, or from MAF using the fuel's stoichiometric
  /// ratio and density, corrected by commanded lambda when available.
  static double? fuelRateLph(Map<int, double> v) {
    final direct = v[0x5E];
    if (direct != null) return direct;
    final maf = v[0x10];
    if (maf == null) return null;
    final diesel = v[0x51] == 4 || v[0x51] == 23; // 4 = diesel, 23 = diesel hybrid
    final e = ((v[0x52] ?? 0) / 100).clamp(0.0, 1.0);
    final stoich = diesel ? 14.5 : 14.7 * (1 - e) + 9.0 * e;
    final density = diesel ? 832.0 : 745.0 * (1 - e) + 789.0 * e; // g/L
    final lambda = (v[0x44] ?? 1.0).clamp(0.5, 2.0);
    return maf * 3600 / (stoich * lambda) / density;
  }

  /// Feed one polling cycle. Returns the computed values for this instant.
  Map<int, double> update(Map<int, double> v, DateTime at) {
    final kmh = v[0x0D];
    final fuel = fuelRateLph(v);
    final last = _last;
    if (last != null) {
      final dt = at.difference(last);
      // Ignore gaps (link drops) longer than 5 s rather than inventing data.
      if (dt > Duration.zero && dt < const Duration(seconds: 5)) {
        final h = dt.inMicroseconds / 3.6e9;
        if (kmh != null) {
          final vAvg = _lastKmh == null ? kmh : (kmh + _lastKmh!) / 2;
          distanceKm += vAvg * h;
          if (kmh < idleKmh) {
            idling += dt;
          } else {
            driving += dt;
          }
        }
        if (fuel != null) {
          final fAvg = _lastFuelLph == null ? fuel : (fuel + _lastFuelLph!) / 2;
          fuelL += fAvg * h;
        }
      }
    }
    started ??= at;
    _last = at;
    _lastKmh = kmh ?? _lastKmh;
    _lastFuelLph = fuel ?? _lastFuelLph;
    if (kmh != null) {
      if (kmh > maxKmh) maxKmh = kmh;
      accel.update(kmh, at);
    }

    final out = <int, double>{CPid.tripDistance: distanceKm, CPid.tripFuel: fuelL};
    if (fuel != null) out[CPid.fuelRate] = fuel;
    if (fuel != null && kmh != null) {
      // Below walking pace L/100km is meaningless (infinite); cap for display.
      out[CPid.economy] = kmh < 3 ? 99.9 : (fuel / kmh * 100).clamp(0, 99.9);
    }
    final avg = avgLper100;
    if (avg != null) out[CPid.tripEconomy] = avg;
    final map = v[0x0B];
    if (map != null) out[CPid.boost] = map - (v[0x33] ?? 101.3);
    final lam = v[0x44];
    if (lam != null) out[CPid.afr] = lam * 14.7;
    return out;
  }
}
