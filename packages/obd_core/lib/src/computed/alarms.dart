/// Threshold alarms on live values (real or computed PIDs).
library;

class AlarmRule {
  const AlarmRule({required this.pid, this.above, this.below, this.enabled = true});

  final int pid;

  /// Metric thresholds (same units as the PID's metric value).
  final double? above;
  final double? below;
  final bool enabled;

  String get key => '$pid:${above ?? ''}:${below ?? ''}';

  AlarmRule copyWith({int? pid, double? above, double? below, bool? enabled, bool clearAbove = false, bool clearBelow = false}) =>
      AlarmRule(
        pid: pid ?? this.pid,
        above: clearAbove ? null : above ?? this.above,
        below: clearBelow ? null : below ?? this.below,
        enabled: enabled ?? this.enabled,
      );

  Map<String, Object?> toJson() => {'pid': pid, 'above': above, 'below': below, 'enabled': enabled};
  factory AlarmRule.fromJson(Map<String, dynamic> j) => AlarmRule(
        pid: j['pid'] as int,
        above: (j['above'] as num?)?.toDouble(),
        below: (j['below'] as num?)?.toDouble(),
        enabled: (j['enabled'] as bool?) ?? true,
      );
}

/// Sensible defaults: overheating, oil temperature, charging fault, over-rev.
const defaultAlarmRules = <AlarmRule>[
  AlarmRule(pid: 0x05, above: 110), // coolant °C
  AlarmRule(pid: 0x5C, above: 130), // oil °C
  AlarmRule(pid: 0x42, below: 11.8), // module voltage while running
  AlarmRule(pid: 0x0C, above: 6500, enabled: false), // over-rev
];

class ActiveAlarm {
  ActiveAlarm(this.rule, this.value, this.since, {required this.high});
  final AlarmRule rule;
  final double value;
  final DateTime since;

  /// True when the value is above the "above" limit, false when below "below".
  final bool high;
}

/// Evaluates rules each frame with hysteresis so a value hovering on a limit
/// doesn't flap the alarm on and off.
class AlarmMonitor {
  AlarmMonitor({this.hysteresis = 0.02});

  final double hysteresis;
  final active = <String, ActiveAlarm>{};

  /// Returns alarms that became active during this call (for haptics/sound).
  List<ActiveAlarm> check(List<AlarmRule> rules, Map<int, double> values, DateTime at) {
    final fresh = <ActiveAlarm>[];
    final keys = <String>{};
    for (final r in rules) {
      if (!r.enabled) continue;
      keys.add(r.key);
      final v = values[r.pid];
      if (v == null || v.isNaN) continue;
      final was = active[r.key];
      bool high = false, low = false;
      if (r.above != null) {
        final band = r.above!.abs() * hysteresis;
        high = was != null && was.high ? v > r.above! - band : v > r.above!;
      }
      if (r.below != null) {
        final band = r.below!.abs() * hysteresis;
        low = was != null && !was.high ? v < r.below! + band : v < r.below!;
      }
      if (high || low) {
        if (was == null) {
          final a = ActiveAlarm(r, v, at, high: high);
          active[r.key] = a;
          fresh.add(a);
        } else {
          active[r.key] = ActiveAlarm(r, v, was.since, high: high);
        }
      } else {
        active.remove(r.key);
      }
    }
    active.removeWhere((k, _) => !keys.contains(k));
    return fresh;
  }

  void clear() => active.clear();
}
