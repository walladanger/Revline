/// Diagnostic trouble codes: Mode 03 (stored), 07 (pending), 0A (permanent).
library;

enum DtcKind { stored, pending, permanent }

extension DtcKindInfo on DtcKind {
  String get mode => switch (this) {
        DtcKind.stored => '03',
        DtcKind.pending => '07',
        DtcKind.permanent => '0A',
      };
  int get responseSid => switch (this) {
        DtcKind.stored => 0x43,
        DtcKind.pending => 0x47,
        DtcKind.permanent => 0x4A,
      };
  String get label => switch (this) {
        DtcKind.stored => 'Confirmed',
        DtcKind.pending => 'Pending',
        DtcKind.permanent => 'Permanent',
      };
}

class Dtc {
  const Dtc(this.code, this.kind, {this.ecu = ''});
  final String code;
  final DtcKind kind;
  final String ecu;

  String get description => describeDtc(code);
  String get system => dtcSystem(code);

  /// SAE-defined (generic) when the 2nd character is 0 (or 2 for P2xxx, 3 for P34-39).
  bool get isGeneric => code[1] == '0' || (code[0] == 'P' && code[1] == '2');

  @override
  bool operator ==(Object other) => other is Dtc && other.code == code && other.kind == kind;
  @override
  int get hashCode => Object.hash(code, kind);
  @override
  String toString() => '$code (${kind.label})';
}

/// Two raw bytes -> "P0301" style code.
String decodeDtcBytes(int a, int b) {
  const letters = ['P', 'C', 'B', 'U'];
  final letter = letters[(a >> 6) & 0x03];
  final d1 = (a >> 4) & 0x03;
  final d2 = (a & 0x0F).toRadixString(16).toUpperCase();
  final rest = b.toRadixString(16).padLeft(2, '0').toUpperCase();
  return '$letter$d1$d2$rest';
}

/// Parse one ECU's Mode 03/07/0A payload.
/// CAN responses carry a count byte after the SID; K-line/J1850 ones don't and
/// pad with 00 00.
List<Dtc> parseDtcPayload(List<int> payload, DtcKind kind, {required bool isCan, String ecu = ''}) {
  if (payload.isEmpty || payload[0] != kind.responseSid) return const [];
  var i = isCan ? 2 : 1;
  final out = <Dtc>[];
  while (i + 1 < payload.length) {
    final a = payload[i], b = payload[i + 1];
    i += 2;
    if (a == 0 && b == 0) continue;
    final d = Dtc(decodeDtcBytes(a, b), kind, ecu: ecu);
    if (!out.contains(d)) out.add(d);
  }
  return out;
}

String dtcSystem(String code) => switch (code[0]) {
      'P' => 'Powertrain',
      'C' => 'Chassis',
      'B' => 'Body',
      'U' => 'Network',
      _ => 'Unknown',
    };

/// Extra text sources consulted before the built-in table — installed data
/// packs register here (make-specific wording first, then generic).
typedef DtcTextLookup = String? Function(String code);
final List<DtcTextLookup> dtcTextLookups = [];

/// Built-in descriptions for the most common generic codes. Unknown codes fall
/// back to a category description derived from the code's structure.
String describeDtc(String code) {
  for (final lookup in dtcTextLookups) {
    final t = lookup(code);
    if (t != null && t.isNotEmpty) return t;
  }
  final known = _common[code];
  if (known != null) return known;
  if (RegExp(r'^\d{5}$').hasMatch(code)) return 'VW-group fault code (a data pack can add its text)';
  final misfire = RegExp(r'^P030([1-9])$|^P031([0-2])$').firstMatch(code);
  if (misfire != null) {
    final cyl = int.parse(code.substring(3));
    return 'Cylinder $cyl misfire detected';
  }
  final inj = RegExp(r'^P020([1-9])$').firstMatch(code);
  if (inj != null) return 'Injector circuit — cylinder ${code.substring(4)}';
  final coil = RegExp(r'^P035([1-9])$').firstMatch(code);
  if (coil != null) return 'Ignition coil ${String.fromCharCode(64 + int.parse(code.substring(4)))} primary/secondary circuit';
  if (code[0] == 'P' && code[1] != '0' && code[1] != '2') {
    return 'Manufacturer-specific powertrain code';
  }
  if (code[0] == 'P') {
    return switch (code[2]) {
      '0' => 'Fuel/air metering & auxiliary emission controls',
      '1' || '2' => 'Fuel and air metering',
      '3' => 'Ignition system or misfire',
      '4' => 'Auxiliary emission controls',
      '5' => 'Vehicle speed, idle control & auxiliary inputs',
      '6' => 'Computer & output circuits',
      '7' || '8' || '9' => 'Transmission',
      'A' || 'B' || 'C' => 'Hybrid propulsion',
      _ => 'Powertrain',
    };
  }
  return '${dtcSystem(code)} fault (see manufacturer information)';
}

const _common = <String, String>{
  'P0010': 'Camshaft position actuator circuit — Bank 1',
  'P0011': 'Camshaft timing over-advanced — Bank 1',
  'P0012': 'Camshaft timing over-retarded — Bank 1',
  'P0016': 'Crankshaft/camshaft position correlation — Bank 1 sensor A',
  'P0030': 'O2 sensor heater control circuit — B1S1',
  'P0036': 'O2 sensor heater control circuit — B1S2',
  'P0068': 'MAP/MAF vs throttle position correlation',
  'P0087': 'Fuel rail/system pressure too low',
  'P0088': 'Fuel rail/system pressure too high',
  'P0100': 'Mass air flow circuit malfunction',
  'P0101': 'Mass air flow circuit range/performance',
  'P0102': 'Mass air flow circuit low input',
  'P0103': 'Mass air flow circuit high input',
  'P0106': 'MAP/barometric pressure circuit range/performance',
  'P0107': 'MAP/barometric pressure circuit low input',
  'P0108': 'MAP/barometric pressure circuit high input',
  'P0110': 'Intake air temperature circuit malfunction',
  'P0112': 'Intake air temperature circuit low input',
  'P0113': 'Intake air temperature circuit high input',
  'P0115': 'Engine coolant temperature circuit malfunction',
  'P0116': 'Engine coolant temperature circuit range/performance',
  'P0117': 'Engine coolant temperature circuit low input',
  'P0118': 'Engine coolant temperature circuit high input',
  'P0120': 'Throttle/pedal position sensor A circuit',
  'P0121': 'Throttle/pedal position sensor A range/performance',
  'P0122': 'Throttle/pedal position sensor A low input',
  'P0123': 'Throttle/pedal position sensor A high input',
  'P0125': 'Insufficient coolant temperature for closed-loop fuel control',
  'P0128': 'Coolant thermostat (coolant temp below regulating temperature)',
  'P0130': 'O2 sensor circuit — B1S1',
  'P0131': 'O2 sensor circuit low voltage — B1S1',
  'P0132': 'O2 sensor circuit high voltage — B1S1',
  'P0133': 'O2 sensor circuit slow response — B1S1',
  'P0134': 'O2 sensor circuit no activity — B1S1',
  'P0135': 'O2 sensor heater circuit — B1S1',
  'P0136': 'O2 sensor circuit — B1S2',
  'P0137': 'O2 sensor circuit low voltage — B1S2',
  'P0138': 'O2 sensor circuit high voltage — B1S2',
  'P0141': 'O2 sensor heater circuit — B1S2',
  'P0171': 'System too lean — Bank 1',
  'P0172': 'System too rich — Bank 1',
  'P0174': 'System too lean — Bank 2',
  'P0175': 'System too rich — Bank 2',
  'P0191': 'Fuel rail pressure sensor range/performance',
  'P0200': 'Injector circuit malfunction',
  'P0218': 'Transmission fluid over temperature',
  'P0219': 'Engine overspeed condition',
  'P0220': 'Throttle/pedal position sensor B circuit',
  'P0234': 'Turbo/supercharger overboost condition',
  'P0299': 'Turbo/supercharger underboost',
  'P0300': 'Random/multiple cylinder misfire detected',
  'P0320': 'Ignition/distributor engine speed input circuit',
  'P0325': 'Knock sensor 1 circuit — Bank 1',
  'P0327': 'Knock sensor 1 circuit low input — Bank 1',
  'P0328': 'Knock sensor 1 circuit high input — Bank 1',
  'P0335': 'Crankshaft position sensor A circuit',
  'P0336': 'Crankshaft position sensor A range/performance',
  'P0340': 'Camshaft position sensor A circuit — Bank 1',
  'P0341': 'Camshaft position sensor A range/performance — Bank 1',
  'P0400': 'Exhaust gas recirculation flow',
  'P0401': 'Exhaust gas recirculation flow insufficient',
  'P0402': 'Exhaust gas recirculation flow excessive',
  'P0411': 'Secondary air injection incorrect flow',
  'P0420': 'Catalyst system efficiency below threshold — Bank 1',
  'P0430': 'Catalyst system efficiency below threshold — Bank 2',
  'P0440': 'Evaporative emission system malfunction',
  'P0441': 'Evaporative emission system incorrect purge flow',
  'P0442': 'Evaporative emission system leak detected (small)',
  'P0443': 'Evaporative emission purge control valve circuit',
  'P0446': 'Evaporative emission vent control circuit',
  'P0455': 'Evaporative emission system leak detected (large)',
  'P0456': 'Evaporative emission system leak detected (very small)',
  'P0461': 'Fuel level sensor circuit range/performance',
  'P0500': 'Vehicle speed sensor A',
  'P0505': 'Idle air control system',
  'P0506': 'Idle control system RPM lower than expected',
  'P0507': 'Idle control system RPM higher than expected',
  'P0520': 'Engine oil pressure sensor/switch circuit',
  'P0562': 'System voltage low',
  'P0563': 'System voltage high',
  'P0571': 'Brake switch A circuit',
  'P0600': 'Serial communication link',
  'P0601': 'Internal control module memory checksum error',
  'P0603': 'Internal control module keep-alive memory error',
  'P0606': 'Control module processor fault',
  'P0700': 'Transmission control system (MIL request)',
  'P0705': 'Transmission range sensor circuit',
  'P0715': 'Input/turbine speed sensor A circuit',
  'P0720': 'Output speed sensor circuit',
  'P0730': 'Incorrect gear ratio',
  'P0741': 'Torque converter clutch circuit performance / stuck off',
  'P2002': 'Diesel particulate filter efficiency below threshold — Bank 1',
  'P2096': 'Post-catalyst fuel trim system too lean — Bank 1',
  'P2097': 'Post-catalyst fuel trim system too rich — Bank 1',
  'P2135': 'Throttle/pedal position sensor A/B voltage correlation',
  'P2181': 'Cooling system performance',
  'P2187': 'System too lean at idle — Bank 1',
  'P2188': 'System too rich at idle — Bank 1',
  'P2279': 'Intake air system leak',
  'P2293': 'Fuel pressure regulator 2 performance',
  'U0001': 'High speed CAN communication bus',
  'U0100': 'Lost communication with ECM/PCM A',
  'U0101': 'Lost communication with TCM',
  'U0121': 'Lost communication with ABS control module',
  'U0140': 'Lost communication with body control module',
  'U0155': 'Lost communication with instrument panel cluster',
};
