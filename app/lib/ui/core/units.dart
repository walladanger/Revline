import 'package:obd_core/obd_core.dart';

enum UnitSystem { metric, imperial }

/// Converts a PID's metric value for display and formats it.
class Units {
  const Units(this.system);
  final UnitSystem system;

  bool get imperial => system == UnitSystem.imperial;
  DistanceUnit get distance => imperial ? DistanceUnit.mi : DistanceUnit.km;

  String unit(PidDef p) {
    if (!imperial) return p.unit;
    return switch (p.unit) {
      'km/h' => 'mph',
      '°C' => '°F',
      'kPa' => 'psi',
      'km' => 'mi',
      'L/h' => 'gal/h',
      'L/100km' => 'mpg',
      'L' => 'gal',
      'Nm' => 'lb·ft',
      _ => p.unit,
    };
  }

  double convert(PidDef p, double v) {
    if (!imperial) return v;
    return switch (p.unit) {
      'km/h' => v * 0.621371,
      '°C' => v * 9 / 5 + 32,
      'kPa' => v * 0.145038,
      'km' => v * 0.621371,
      'L/h' => v * 0.264172,
      // US mpg is the inverse of L/100km; 99.9 is our "standing still" cap.
      'L/100km' => v <= 0 || v >= 99.9 ? 0 : 235.215 / v,
      'L' => v * 0.264172,
      'Nm' => v * 0.737562,
      _ => v,
    };
  }

  /// Display value → metric (inverse of [convert]); used by the alarm editor.
  double toMetric(PidDef p, double v) {
    if (!imperial) return v;
    return switch (p.unit) {
      'km/h' || 'km' => v / 0.621371,
      '°C' => (v - 32) * 5 / 9,
      'kPa' => v / 0.145038,
      'L/h' || 'L' => v / 0.264172,
      'L/100km' => v <= 0 ? 99.9 : 235.215 / v,
      'Nm' => v / 0.737562,
      _ => v,
    };
  }

  // Inverse units can't map their metric range directly; use a fixed mpg range.
  double min(PidDef p) => imperial && p.unit == 'L/100km' ? 0 : convert(p, p.min);
  double max(PidDef p) => imperial && p.unit == 'L/100km' ? 60 : convert(p, p.max);
  double? warn(PidDef p) => p.warnAbove == null ? null : convert(p, p.warnAbove!);

  int decimals(PidDef p) {
    if (imperial && p.unit == 'kPa') return 1;
    if (imperial && p.unit == 'L/100km') return 1;
    return p.decimals;
  }

  String format(PidDef p, double? metric) {
    if (metric == null || metric.isNaN) return '--';
    final v = convert(p, metric);
    final d = decimals(p);
    if (d == 0 && v.abs() >= 10000) return groupThousands(v.round());
    return v.toStringAsFixed(d);
  }

  String temp(double c) => imperial ? '${(c * 9 / 5 + 32).round()}°F' : '${c.round()}°C';
}
