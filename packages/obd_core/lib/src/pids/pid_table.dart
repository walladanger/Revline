/// SAE J1979 / ISO 15031-5 Mode 01 parameter definitions.
///
/// Formulas follow the public J1979 scaling (A, B, C, D = data bytes 0..3).
/// All values are in metric base units; the UI converts for display.
library;

import '../computed/trip_computer.dart' show computedPids;

enum PidCategory { engine, fuel, air, temperature, emissions, electrical, distance, status, computed }

typedef PidDecoder = double Function(List<int> d);

class PidDef {
  const PidDef(
    this.pid,
    this.name,
    this.unit,
    this.bytes,
    this.decode, {
    this.short,
    this.min = 0,
    this.max = 100,
    this.decimals = 0,
    this.category = PidCategory.engine,
    this.warnAbove,
  });

  final int pid;
  final String name;
  final String? short;
  final String unit;

  /// Number of data bytes in the response (needed to split multi-PID answers).
  final int bytes;
  final PidDecoder decode;
  final double min;
  final double max;
  final int decimals;
  final PidCategory category;

  /// Start of the gauge's red zone, if any.
  final double? warnAbove;

  String get hex => pid.toRadixString(16).padLeft(2, '0').toUpperCase();

  /// Full request string, e.g. "010C".
  String get request => '01$hex';
  String get label => short ?? name;
}

int _u16(List<int> d) => (d[0] << 8) | d[1];
int _s16(List<int> d) {
  final v = _u16(d);
  return v >= 0x8000 ? v - 0x10000 : v;
}

double _pct(List<int> d) => d[0] * 100 / 255;
double _trim(List<int> d) => (d[0] - 128) * 100 / 128;
double _temp(List<int> d) => d[0] - 40.0;

const pidTable = <PidDef>[
  PidDef(0x04, 'Calculated engine load', '%', 1, _pct,
      short: 'Engine load', category: PidCategory.engine, decimals: 1),
  PidDef(0x05, 'Engine coolant temperature', '°C', 1, _temp,
      short: 'Coolant temp', min: -40, max: 130, warnAbove: 110, category: PidCategory.temperature),
  PidDef(0x06, 'Short term fuel trim — Bank 1', '%', 1, _trim,
      short: 'STFT B1', min: -25, max: 25, decimals: 1, category: PidCategory.fuel),
  PidDef(0x07, 'Long term fuel trim — Bank 1', '%', 1, _trim,
      short: 'LTFT B1', min: -25, max: 25, decimals: 1, category: PidCategory.fuel),
  PidDef(0x08, 'Short term fuel trim — Bank 2', '%', 1, _trim,
      short: 'STFT B2', min: -25, max: 25, decimals: 1, category: PidCategory.fuel),
  PidDef(0x09, 'Long term fuel trim — Bank 2', '%', 1, _trim,
      short: 'LTFT B2', min: -25, max: 25, decimals: 1, category: PidCategory.fuel),
  PidDef(0x0A, 'Fuel pressure (gauge)', 'kPa', 1, _fuelPressure,
      short: 'Fuel pressure', max: 765, category: PidCategory.fuel),
  PidDef(0x0B, 'Intake manifold absolute pressure', 'kPa', 1, _a,
      short: 'MAP', max: 255, category: PidCategory.air),
  PidDef(0x0C, 'Engine speed', 'rpm', 2, _rpm,
      short: 'RPM', max: 8000, warnAbove: 6500, category: PidCategory.engine),
  PidDef(0x0D, 'Vehicle speed', 'km/h', 1, _a,
      short: 'Speed', max: 240, category: PidCategory.engine),
  PidDef(0x0E, 'Timing advance', '°', 1, _timing,
      short: 'Timing', min: -64, max: 64, decimals: 1, category: PidCategory.engine),
  PidDef(0x0F, 'Intake air temperature', '°C', 1, _temp,
      short: 'Intake temp', min: -40, max: 100, category: PidCategory.temperature),
  PidDef(0x10, 'Mass air flow rate', 'g/s', 2, _maf,
      short: 'MAF', max: 300, decimals: 1, category: PidCategory.air),
  PidDef(0x11, 'Throttle position', '%', 1, _pct,
      short: 'Throttle', decimals: 1, category: PidCategory.engine),
  /// Commanded secondary air status: one of the four J1979 values (1 upstream,
  /// 2 downstream of the catalyst, 4 atmosphere/off, 8 pump on for diagnostics).
  /// Use [secondaryAirText] for the label.
  PidDef(0x12, 'Commanded secondary air status', '', 1, _secondaryAir,
      short: 'Sec. air', category: PidCategory.emissions),
  /// Oxygen sensors present, two banks: A0-A3 = bank 1 sensors 1-4,
  /// A4-A7 = bank 2 sensors 1-4. Use [o2PresentText] for the label.
  PidDef(0x13, 'Oxygen sensors present (2 banks)', '', 1, _o2Present,
      short: 'O2 present', category: PidCategory.emissions),
  PidDef(0x14, 'O2 sensor B1S1 voltage', 'V', 2, _o2v,
      short: 'O2 B1S1', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x15, 'O2 sensor B1S2 voltage', 'V', 2, _o2v,
      short: 'O2 B1S2', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x17, 'O2 sensor B1S4 voltage', 'V', 2, _o2v,
      short: 'O2 B1S4', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x18, 'O2 sensor B2S1 voltage', 'V', 2, _o2v,
      short: 'O2 B2S1', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x19, 'O2 sensor B2S2 voltage', 'V', 2, _o2v,
      short: 'O2 B2S2', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x1A, 'O2 sensor B2S3 voltage', 'V', 2, _o2v,
      short: 'O2 B2S3', max: 1.275, decimals: 3, category: PidCategory.emissions),
  PidDef(0x1B, 'O2 sensor B2S4 voltage', 'V', 2, _o2v,
      short: 'O2 B2S4', max: 1.275, decimals: 3, category: PidCategory.emissions),
  /// OBD standard the ECU conforms to (J1979 code list). Use
  /// [obdStandardText] for the label; only the first match is meaningful.
  PidDef(0x1C, 'OBD standard', '', 1, _obdStandard,
      short: 'OBD std', category: PidCategory.status),
  PidDef(0x1D, 'Oxygen sensors present (4 banks)', '', 1, _a,
      short: 'O2 sensors', max: 255, category: PidCategory.emissions),
  /// Auxiliary input status: A0 = Power Take Off (PTO) active. A1-A7 reserved.
  PidDef(0x1E, 'Auxiliary input status (PTO)', '', 1, _auxInput,
      short: 'Aux input', category: PidCategory.status),
  PidDef(0x1F, 'Run time since engine start', 's', 2, _u16d,
      short: 'Run time', max: 65535, category: PidCategory.status),
  PidDef(0x21, 'Distance travelled with MIL on', 'km', 2, _u16d,
      short: 'Dist. MIL on', max: 65535, category: PidCategory.distance),
  PidDef(0x22, 'Fuel rail pressure (rel. manifold)', 'kPa', 2, _frpRel,
      short: 'Rail pressure', max: 5177, decimals: 1, category: PidCategory.fuel),
  PidDef(0x23, 'Fuel rail gauge pressure', 'kPa', 2, _frpGauge,
      short: 'Rail pressure', max: 655350, category: PidCategory.fuel),
  PidDef(0x24, 'O2 sensor 1 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S1', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x25, 'O2 sensor 2 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S2', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x26, 'O2 sensor 3 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S3', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x27, 'O2 sensor 4 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S4', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x28, 'O2 sensor 5 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S5', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x29, 'O2 sensor 6 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S6', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x2A, 'O2 sensor 7 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S7', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x2B, 'O2 sensor 8 equivalence ratio', 'λ', 4, _lambda,
      short: 'Lambda S8', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x2C, 'Commanded EGR', '%', 1, _pct,
      short: 'EGR cmd', decimals: 1, category: PidCategory.emissions),
  PidDef(0x2D, 'EGR error', '%', 1, _trim,
      short: 'EGR error', min: -100, max: 100, decimals: 1, category: PidCategory.emissions),
  PidDef(0x2E, 'Commanded evaporative purge', '%', 1, _pct,
      short: 'EVAP purge', decimals: 1, category: PidCategory.emissions),
  PidDef(0x2F, 'Fuel tank level input', '%', 1, _pct,
      short: 'Fuel level', decimals: 1, category: PidCategory.fuel),
  PidDef(0x30, 'Warm-ups since codes cleared', '', 1, _a,
      short: 'Warm-ups', max: 255, category: PidCategory.status),
  PidDef(0x31, 'Distance since codes cleared', 'km', 2, _u16d,
      short: 'Dist. since clear', max: 65535, category: PidCategory.distance),
  PidDef(0x32, 'Evaporative system vapour pressure', 'kPa', 2, _evap16,
      short: 'Evap pressure', min: -8000, max: 8376, decimals: 2, category: PidCategory.emissions),
  PidDef(0x33, 'Absolute barometric pressure', 'kPa', 1, _a,
      short: 'Baro', max: 255, category: PidCategory.air),
  PidDef(0x34, 'O2 sensor 1: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S1', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x35, 'O2 sensor 2: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S2', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x36, 'O2 sensor 3: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S3', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x37, 'O2 sensor 4: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S4', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x38, 'O2 sensor 5: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S5', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x39, 'O2 sensor 6: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S6', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x3A, 'O2 sensor 7: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S7', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x3B, 'O2 sensor 8: equivalence ratio & current', 'λ', 4, _lambda,
      short: 'Lambda S8', max: 2, decimals: 3, category: PidCategory.emissions),
  PidDef(0x3C, 'Catalyst temperature B1S1', '°C', 2, _cat,
      short: 'Cat temp B1', min: -40, max: 1000, warnAbove: 900, category: PidCategory.temperature),
  PidDef(0x3D, 'Catalyst temperature B2S1', '°C', 2, _cat,
      short: 'Cat temp B2', min: -40, max: 1000, warnAbove: 900, category: PidCategory.temperature),
  PidDef(0x3E, 'Catalyst temperature B1S2', '°C', 2, _cat,
      short: 'Cat temp B1S2', min: -40, max: 1000, warnAbove: 900, category: PidCategory.temperature),
  PidDef(0x3F, 'Catalyst temperature B2S2', '°C', 2, _cat,
      short: 'Cat temp B2S2', min: -40, max: 1000, warnAbove: 900, category: PidCategory.temperature),
  /// Monitor status this drive cycle: A0-A7 = monitor availability, B/C/D =
  /// test values (same 4-byte shape as PID 0x01). Use [monitorDriveText].
  PidDef(0x41, 'Monitor status this drive cycle', '', 4, _monitorDrive,
      short: 'Monitor drive', category: PidCategory.emissions),
  PidDef(0x42, 'Control module voltage', 'V', 2, _cmv,
      short: 'Module volts', max: 16, decimals: 2, category: PidCategory.electrical),
  PidDef(0x43, 'Absolute load value', '%', 2, _absLoad,
      short: 'Abs. load', max: 400, decimals: 1, category: PidCategory.engine),
  PidDef(0x44, 'Commanded air-fuel equivalence ratio', 'λ', 2, _eqRatio,
      short: 'Lambda cmd', max: 2, decimals: 3, category: PidCategory.fuel),
  PidDef(0x45, 'Relative throttle position', '%', 1, _pct,
      short: 'Rel. throttle', decimals: 1, category: PidCategory.engine),
  PidDef(0x46, 'Ambient air temperature', '°C', 1, _temp,
      short: 'Ambient', min: -40, max: 60, category: PidCategory.temperature),
  PidDef(0x47, 'Absolute throttle position B', '%', 1, _pct,
      short: 'Throttle B', decimals: 1, category: PidCategory.engine),
  PidDef(0x48, 'Absolute throttle position C', '%', 1, _pct,
      short: 'Throttle C', decimals: 1, category: PidCategory.engine),
  PidDef(0x49, 'Accelerator pedal position D', '%', 1, _pct,
      short: 'Pedal D', decimals: 1, category: PidCategory.engine),
  PidDef(0x4A, 'Accelerator pedal position E', '%', 1, _pct,
      short: 'Pedal E', decimals: 1, category: PidCategory.engine),
  PidDef(0x4B, 'Accelerator pedal position F', '%', 1, _pct,
      short: 'Pedal F', decimals: 1, category: PidCategory.engine),
  PidDef(0x4C, 'Commanded throttle actuator', '%', 1, _pct,
      short: 'Throttle cmd', decimals: 1, category: PidCategory.engine),
  PidDef(0x4D, 'Time run with MIL on', 'min', 2, _u16d,
      short: 'Time MIL on', max: 65535, category: PidCategory.status),
  PidDef(0x4E, 'Time since trouble codes cleared', 'min', 2, _u16d,
      short: 'Time since clear', max: 65535, category: PidCategory.status),
  PidDef(0x51, 'Fuel type', '', 1, _a,
      short: 'Fuel type', max: 255, category: PidCategory.fuel),
  PidDef(0x52, 'Ethanol fuel percentage', '%', 1, _pct,
      short: 'Ethanol', decimals: 1, category: PidCategory.fuel),
  PidDef(0x53, 'Absolute evaporative system vapour pressure', 'kPa', 2, _evapAbs,
      short: 'Evap abs.', max: 327, decimals: 2, category: PidCategory.emissions),
  PidDef(0x54, 'Evaporative system vapour pressure (gauge)', 'kPa', 2, _evapGauge,
      short: 'Evap gauge', min: -8192, max: 8192, decimals: 2, category: PidCategory.emissions),
  PidDef(0x59, 'Fuel rail absolute pressure', 'kPa', 2, _frpGauge,
      short: 'Rail abs.', max: 655350, category: PidCategory.fuel),
  PidDef(0x5A, 'Relative accelerator pedal position', '%', 1, _pct,
      short: 'Pedal rel.', decimals: 1, category: PidCategory.engine),
  PidDef(0x5B, 'Hybrid battery pack remaining life', '%', 1, _pct,
      short: 'Hybrid batt.', decimals: 1, category: PidCategory.electrical),
  PidDef(0x5C, 'Engine oil temperature', '°C', 1, _temp,
      short: 'Oil temp', min: -40, max: 160, warnAbove: 130, category: PidCategory.temperature),
  PidDef(0x5E, 'Engine fuel rate', 'L/h', 2, _fuelRate,
      short: 'Fuel rate', max: 100, decimals: 2, category: PidCategory.fuel),
  PidDef(0x61, "Driver's demand engine torque", '%', 1, _torquePct,
      short: 'Torque demand', min: -125, max: 130, category: PidCategory.engine),
  PidDef(0x62, 'Actual engine torque', '%', 1, _torquePct,
      short: 'Torque actual', min: -125, max: 130, category: PidCategory.engine),
  PidDef(0x63, 'Engine reference torque', 'Nm', 2, _u16d,
      short: 'Ref. torque', max: 1000, category: PidCategory.engine),
  PidDef(0xA6, 'Odometer', 'km', 4, _odometer,
      short: 'Odometer', max: 999999, decimals: 1, category: PidCategory.distance),
];

double _a(List<int> d) => d[0].toDouble();
double _u16d(List<int> d) => _u16(d).toDouble();
double _fuelPressure(List<int> d) => d[0] * 3.0;
double _rpm(List<int> d) => _u16(d) / 4;
double _timing(List<int> d) => d[0] / 2 - 64;
double _maf(List<int> d) => _u16(d) / 100;
double _o2v(List<int> d) => d[0] / 200;
double _frpRel(List<int> d) => _u16(d) * 0.079;
double _frpGauge(List<int> d) => _u16(d) * 10.0;
double _lambda(List<int> d) => _u16(d) * 2 / 65536;
double _cat(List<int> d) => _u16(d) / 10 - 40;
double _cmv(List<int> d) => _u16(d) / 1000;
double _absLoad(List<int> d) => _u16(d) * 100 / 255;
double _eqRatio(List<int> d) => _u16(d) * 2 / 65536;
double _fuelRate(List<int> d) => _u16(d) / 20;
double _torquePct(List<int> d) => d[0] - 125.0;
double _odometer(List<int> d) =>
    ((d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3]) / 10;

/// Decodes Mode 01 PID 0x12 Commanded secondary air status.
/// Returns the raw code byte; use [secondaryAirText] for a label.
double _secondaryAir(List<int> d) => d[0].toDouble();

/// Decodes Mode 01 PID 0x13 Oxygen sensors present (2 banks).
/// Returns the raw bitfield; use [o2PresentText] for a label.
double _o2Present(List<int> d) => d[0].toDouble();

/// Decodes Mode 01 PID 0x1C OBD standard.
/// Returns the raw code byte; use [obdStandardText] for a label.
double _obdStandard(List<int> d) => d[0].toDouble();

/// Decodes Mode 01 PID 0x1E Auxiliary input status (PTO).
/// Returns the raw bitfield; use [auxInputText] for a label.
double _auxInput(List<int> d) => d[0].toDouble();

/// Decodes Mode 01 PID 0x41 Monitor status this drive cycle.
/// The response is 4 bytes; the monitor bits live in A. Use [monitorDriveText].
double _monitorDrive(List<int> d) => d[0].toDouble();

/// Human label for PID 0x12: J1979 defines four single-bit codes.
String secondaryAirText(int b) {
  switch (b) {
    case 0x01:
      return 'upstream of catalyst';
    case 0x02:
      return 'downstream of catalyst';
    case 0x04:
      return 'from atmosphere / off';
    case 0x08:
      return 'pump on for diagnostics';
    default:
      return 'unknown (0x${b.toRadixString(16).padLeft(2, '0')})';
  }
}

/// Human label for PID 0x13: which oxygen sensors the ECU reports.
String o2PresentText(int b) {
  final parts = <String>[];
  for (var i = 0; i < 4; i++) {
    if (b & (1 << i) != 0) parts.add('B1S${i + 1}');
    if (b & (1 << (i + 4)) != 0) parts.add('B2S${i + 1}');
  }
  return parts.isEmpty ? 'none' : parts.join(', ');
}

/// Human label for PID 0x1C: the J1979 table of OBD standards.
String obdStandardText(int b) {
  switch (b) {
    case 0x01:
      return 'OBD-II as defined by CARB';
    case 0x02:
      return 'OBD as defined by EPA';
    case 0x03:
      return 'OBD and OBD-II';
    case 0x04:
      return 'OBD-I';
    case 0x05:
      return 'not OBD compliant';
    case 0x06:
      return 'EOBD';
    case 0x07:
      return 'EOBD and OBD-II';
    case 0x08:
      return 'EOBD and OBD';
    case 0x09:
      return 'EOBD, OBD and OBD-II';
    case 0x0A:
      return 'JOBD';
    case 0x0B:
      return 'JOBD and OBD-II';
    case 0x0C:
      return 'JOBD and EOBD';
    case 0x0D:
      return 'JOBD, EOBD and OBD-II';
    case 0x11:
      return 'engine manufacturer diagnostics (EMD)';
    case 0x12:
      return 'engine manufacturer diagnostics enhanced (EMD+)';
    case 0x13:
      return 'heavy duty OBD (child/partial)';
    case 0x14:
      return 'heavy duty OBD';
    case 0x15:
      return 'world wide harmonized OBD';
    case 0x17:
      return 'heavy duty Euro OBD stage I without NOx control';
    case 0x18:
      return 'heavy duty Euro OBD stage I with NOx control';
    case 0x19:
      return 'heavy duty Euro OBD stage II without NOx control';
    case 0x1A:
      return 'heavy duty Euro OBD stage II with NOx control';
    default:
      return 'reserved/unknown (0x${b.toRadixString(16).padLeft(2, '0')})';
  }
}

/// Human label for PID 0x1E: A0 is the only defined bit.
String auxInputText(int b) => (b & 0x01) != 0 ? 'PTO active' : 'PTO off';

/// Human label for PID 0x41 A-byte monitor availability bits.
String monitorDriveText(int b) {
  final parts = <String>[];
  if (b & 0x01 != 0) parts.add('misfire');
  if (b & 0x02 != 0) parts.add('fuel system');
  if (b & 0x04 != 0) parts.add('components');
  if (b & 0x08 != 0) parts.add('catalyst');
  if (b & 0x10 != 0) parts.add('heated catalyst');
  if (b & 0x20 != 0) parts.add('evaporative system');
  if (b & 0x40 != 0) parts.add('secondary air');
  if (b & 0x80 != 0) parts.add('A/C refrigerant');
  return parts.isEmpty ? 'none' : parts.join(' + ');
}

/// Evap vapour pressure (PID 32): signed quarter-kPa.
double _evap16(List<int> d) => _s16(d) / 4;

/// Absolute evap pressure (PID 53): (A·256+B)/200 kPa.
double _evapAbs(List<int> d) => _u16(d) / 200;

/// Gauge evap pressure (PID 54): ((A·256+B) − 32767)/200 kPa.
double _evapGauge(List<int> d) => (_u16(d) - 32767) / 200;

/// Mode 01 PID 0x1C — which OBD-II standard the vehicle conforms to (ISO 15031).
String obdComplianceText(int a) => switch (a) {
      0x01 => 'OBD II (CARB)',
      0x02 => 'OBD (USA)',
      0x03 => 'OBD II (EU diesel)',
      0x04 => 'OBD II (EU petrol)',
      0x05 => 'JOBD (Japan diesel)',
      0x06 => 'JOBD (Japan petrol/gasoline)',
      0x07 => 'EOBD (Euro II)',
      0x08 => 'In-use supplement for heavy-duty engines',
      0x09 => 'OBD II (Canada)',
      0x0A => 'Heavy-duty OBD (HD-OBD)',
      0x0B => 'Manufacturer-specific',
      0x0F => 'Light-duty EU',
      _ => 'Unknown (0x${a.toRadixString(16).toUpperCase().padLeft(2, '0')})',
    };

/// Mode 01 PID 0x51 — fuel type (SAE J1979 table).
String fuelTypeText(int a) => switch (a) {
      0x01 => 'Gasoline',
      0x02 => 'Diesel',
      0x03 => 'Gas (E85)',
      0x04 => 'Hydrogen',
      0x05 => 'Propane LP',
      0x06 => 'CNG',
      0x07 => 'LNG',
      0x08 => 'Electric',
      0x09 => 'Bio-diesel',
      0x0A => 'Methane',
      _ => 'Other/unknown (0x${a.toRadixString(16).toUpperCase().padLeft(2, '0')})',
    };

/// Evap system vapour pressure (signed) — exported for completeness.
double evapPressure(List<int> d) => _s16(d) / 4;

/// Real Mode 01 PIDs plus Revline's computed values (ids > 0xFF).
final Map<int, PidDef> pidById = {for (final p in pidTable) p.pid: p, for (final p in computedPids) p.pid: p};

bool isComputedPid(int pid) => pid > 0xFF;

/// Decode the 4-byte "supported PIDs" bitmask returned for PID 0x00/0x20/0x40...
/// [base] is the PID that was requested (0x00, 0x20, ...).
Set<int> decodeSupportedPids(int base, List<int> d) {
  final out = <int>{};
  for (var byte = 0; byte < 4 && byte < d.length; byte++) {
    for (var bit = 0; bit < 8; bit++) {
      if (d[byte] & (0x80 >> bit) != 0) out.add(base + byte * 8 + bit + 1);
    }
  }
  return out;
}

/// Mode 01 PID 01: monitor status since DTCs cleared.
class MonitorStatus {
  MonitorStatus({
    required this.milOn,
    required this.dtcCount,
    required this.isDiesel,
    required this.monitors,
  });
  final bool milOn;
  final int dtcCount;
  final bool isDiesel;

  /// name -> (available, complete)
  final Map<String, (bool available, bool complete)> monitors;

  factory MonitorStatus.decode(List<int> d) {
    final a = d[0], b = d[1], c = d[2], dd = d[3];
    final diesel = b & 0x08 != 0;
    final m = <String, (bool, bool)>{
      'Misfire': (b & 0x01 != 0, b & 0x10 == 0),
      'Fuel system': (b & 0x02 != 0, b & 0x20 == 0),
      'Components': (b & 0x04 != 0, b & 0x40 == 0),
    };
    final names = diesel
        ? ['NMHC catalyst', 'NOx/SCR', '', 'Boost pressure', '', 'Exhaust gas sensor', 'PM filter', 'EGR/VVT']
        : ['Catalyst', 'Heated catalyst', 'Evaporative system', 'Secondary air', 'A/C refrigerant', 'Oxygen sensor', 'Oxygen sensor heater', 'EGR/VVT'];
    for (var i = 0; i < 8; i++) {
      if (names[i].isEmpty) continue;
      final avail = c & (1 << i) != 0;
      if (!avail) continue;
      m[names[i]] = (true, dd & (1 << i) == 0);
    }
    return MonitorStatus(milOn: a & 0x80 != 0, dtcCount: a & 0x7F, isDiesel: diesel, monitors: m);
  }
}

/// Split a (possibly multi-PID) Mode 01 response payload "41 0C xx xx 0D yy"
/// into pid -> data bytes. Unknown PIDs stop the walk (length unknown).
Map<int, List<int>> splitMode01(List<int> payload) {
  final out = <int, List<int>>{};
  if (payload.isEmpty || payload[0] != 0x41) return out;
  var i = 1;
  while (i < payload.length) {
    final pid = payload[i];
    final len = switch (pid) {
      0x00 || 0x20 || 0x40 || 0x60 || 0x80 || 0xA0 || 0xC0 || 0x01 || 0x41 => 4,
      _ => pidById[pid]?.bytes,
    };
    if (len == null || i + 1 + len > payload.length) break;
    out[pid] = payload.sublist(i + 1, i + 1 + len);
    i += 1 + len;
  }
  return out;
}
