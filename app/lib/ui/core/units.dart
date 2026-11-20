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
      'Nm' => v * 0.737562,
      _ => v,
    };
  }

  double min(PidDef p) => convert(p, p.min);
  double max(PidDef p) => convert(p, p.max);
  double? warn(PidDef p) => p.warnAbove == null ? null : convert(p, p.warnAbove!);

  int decimals(PidDef p) {
    if (imperial && p.unit == 'kPa') return 1;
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
