import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ui/core/tokens.dart';
import '../../ui/core/units.dart';

/// One gauge tile on the Live screen.
class GaugeSlot {
  const GaugeSlot(this.pid, [this.style]);
  final int pid;

  /// null = follow the preset's default style.
  final GaugeStyle? style;

  GaugeSlot copyWith({int? pid, GaugeStyle? style, bool resetStyle = false}) =>
      GaugeSlot(pid ?? this.pid, resetStyle ? null : style ?? this.style);

  Map<String, Object?> toJson() => {'pid': pid, 'style': style?.name};
  factory GaugeSlot.fromJson(Map<String, dynamic> j) => GaugeSlot(
        j['pid'] as int,
        j['style'] == null ? null : GaugeStyle.values.byName(j['style'] as String),
      );
}

enum DashSkin { gt, twinBar, pursuit, sportSedan, vector }

extension DashSkinX on DashSkin {
  String get label => switch (this) {
        DashSkin.gt => 'GT',
        DashSkin.twinBar => 'Twin bar',
        DashSkin.pursuit => 'Pursuit LED',
        DashSkin.sportSedan => 'Sport sedan',
        DashSkin.vector => 'Vector',
      };
  String get blurb => switch (this) {
        DashSkin.gt => 'Yellow centre tach, black speedo, pale LCD with mini arcs.',
        DashSkin.twinBar => 'Twin LCD windows over a long tach bar and boost bar.',
        DashSkin.pursuit => 'Red LED columns, seven-segment speed and a sweeping scanner bar.',
        DashSkin.sportSedan => 'Four dials with orange needles and an amber-to-red tach band.',
        DashSkin.vector => 'Thin vector lines: ladder tach, gear column and a speed ring.',
      };
}

class SettingsRepository extends ChangeNotifier {
  SettingsRepository(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  RevTokens preset = Presets.garage;
  UnitSystem units = UnitSystem.imperial;
  DashSkin dashSkin = DashSkin.gt;
  bool showRpmBar = true;
  bool keepScreenOn = true;

  /// Page content scrolls under see-through, blurred top and bottom bars.
  bool glassBars = true;
  bool autoOdometer = true;
  List<GaugeSlot> slots = defaultSlots;
  List<AlarmRule> alarmRules = defaultAlarmRules;
  bool alarmSound = true;
  bool reminders = true;

  static const defaultSlots = [
    GaugeSlot(0x0D),
    GaugeSlot(0x05),
    GaugeSlot(0x04),
    GaugeSlot(0x0B),
    GaugeSlot(0x0F),
    GaugeSlot(0x11),
  ];

  /// Quick sets for the "Choose telemetry" picker.
  static const groups = <String, List<int>>{
    'Essentials': [0x0C, 0x0D, 0x05, 0x04, 0x11, 0x42],
    'Fuel & air': [0x06, 0x07, 0x0B, 0x10, 0x2F, 0x44, 0x5E],
    'Temperatures': [0x05, 0x0F, 0x46, 0x5C, 0x3C],
  };

  Units get unitsHelper => Units(units);

  void _load() {
    preset = Presets.byId(_prefs.getString('preset'));
    units = UnitSystem.values.asNameMap()[_prefs.getString('units')] ?? UnitSystem.imperial;
    dashSkin = DashSkin.values.asNameMap()[_prefs.getString('dashSkin')] ?? DashSkin.gt;
    showRpmBar = _prefs.getBool('rpmBar') ?? true;
    keepScreenOn = _prefs.getBool('keepOn') ?? true;
    glassBars = _prefs.getBool('glassBars') ?? true;
    autoOdometer = _prefs.getBool('autoOdo') ?? true;
    alarmSound = _prefs.getBool('alarmSound') ?? true;
    reminders = _prefs.getBool('reminders') ?? true;
    final rawAlarms = _prefs.getString('alarms');
    if (rawAlarms != null) {
      try {
        alarmRules = [for (final j in jsonDecode(rawAlarms) as List) AlarmRule.fromJson(j as Map<String, dynamic>)];
      } catch (_) {
        alarmRules = defaultAlarmRules;
      }
    }
    final raw = _prefs.getString('slots');
    if (raw != null) {
      try {
        slots = [for (final j in jsonDecode(raw) as List) GaugeSlot.fromJson(j as Map<String, dynamic>)];
      } catch (_) {
        slots = defaultSlots;
      }
    }
  }

  void setPreset(RevTokens p) {
    preset = p;
    _prefs.setString('preset', p.id);
    notifyListeners();
  }

  void setUnits(UnitSystem u) {
    units = u;
    _prefs.setString('units', u.name);
    notifyListeners();
  }

  void setDashSkin(DashSkin s) {
    dashSkin = s;
    _prefs.setString('dashSkin', s.name);
    notifyListeners();
  }

  void setShowRpmBar(bool v) {
    showRpmBar = v;
    _prefs.setBool('rpmBar', v);
    notifyListeners();
  }

  void setKeepScreenOn(bool v) {
    keepScreenOn = v;
    _prefs.setBool('keepOn', v);
    notifyListeners();
  }

  void setGlassBars(bool v) {
    glassBars = v;
    _prefs.setBool('glassBars', v);
    notifyListeners();
  }

  void setAutoOdometer(bool v) {
    autoOdometer = v;
    _prefs.setBool('autoOdo', v);
    notifyListeners();
  }

  void setAlarmRules(List<AlarmRule> rules) {
    alarmRules = List.unmodifiable(rules);
    _prefs.setString('alarms', jsonEncode([for (final r in rules) r.toJson()]));
    notifyListeners();
  }

  void upsertAlarm(int? index, AlarmRule rule) {
    final list = [...alarmRules];
    if (index == null) {
      list.add(rule);
    } else {
      list[index] = rule;
    }
    setAlarmRules(list);
  }

  void removeAlarm(int index) => setAlarmRules([...alarmRules]..removeAt(index));

  void setReminders(bool v) {
    reminders = v;
    _prefs.setBool('reminders', v);
    notifyListeners();
  }

  void setAlarmSound(bool v) {
    alarmSound = v;
    _prefs.setBool('alarmSound', v);
    notifyListeners();
  }

  void setSlots(List<GaugeSlot> s) {
    slots = List.unmodifiable(s);
    _prefs.setString('slots', jsonEncode([for (final x in s) x.toJson()]));
    notifyListeners();
  }

  void updateSlot(int i, GaugeSlot s) {
    final list = [...slots];
    list[i] = s;
    setSlots(list);
  }
}
