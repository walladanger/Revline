import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Known-answer vectors for the J1979 Mode 01 formulas and the UDS reference
/// tables. Values follow the public standard scalings (A·256+B forms).
void main() {
  group('Mode 01 PID formulas (J1979)', () {
    test('RPM: (A·256+B)/4', () {
      expect(pidById[0x0C]!.decode([0x1A, 0xF8]), closeTo(1726, 0.001));
    });
    test('Vehicle speed: A km/h', () {
      expect(pidById[0x0D]!.decode([0x50]), 80);
    });
    test('Coolant temp: A−40', () {
      expect(pidById[0x05]!.decode([0x75]), 77);
    });
    test('Timing advance: A/2−64', () {
      expect(pidById[0x0E]!.decode([0x80]), 0);
    });
    test('MAF: (A·256+B)/100', () {
      expect(pidById[0x10]!.decode([0x00, 0x64]), closeTo(1.0, 0.001));
    });
    test('O2 voltage B1S1: A/200', () {
      expect(pidById[0x14]!.decode([0xC0, 0x00]), closeTo(0.96, 0.001));
    });
    test('Lambda equivalence: (A·256+B)·2/65536', () {
      expect(pidById[0x24]!.decode([0x80, 0x00, 0, 0]), closeTo(1.0, 0.0001));
    });
    test('Fuel rail gauge pressure: (A·256+B)·10', () {
      expect(pidById[0x23]!.decode([0x0A, 0xC8]), closeTo(27600, 0.001));
    });
    test('Catalyst temp: (A·256+B)/10−40', () {
      expect(pidById[0x3C]!.decode([0x0F, 0xA0]), closeTo(360, 0.001));
    });
    test('Module voltage: (A·256+B)/1000', () {
      expect(pidById[0x42]!.decode([0x2C, 0xC0]), closeTo(11.456, 0.0001));
    });
    test('Fuel rate: (A·256+B)/20', () {
      expect(pidById[0x5E]!.decode([0x00, 0x64]), closeTo(5.0, 0.001));
    });
    test('Odometer: (A·2^24+B·2^16+C·2^8+D)/10', () {
      expect(pidById[0xA6]!.decode([0x00, 0x00, 0x64, 0x00]), closeTo(2560.0, 0.001));
    });
    test('Evap pressure (PID 32): signed (A·256+B)/4', () {
      expect(pidById[0x32]!.decode([0xFF, 0xFC]), closeTo(-1.0, 0.001));
    });
    test('Absolute evap pressure (PID 53): (A·256+B)/200', () {
      expect(pidById[0x53]!.decode([0x00, 0xC8]), closeTo(1.0, 0.001));
    });
    test('Gauge evap pressure (PID 54): (A·256+B−32767)/200', () {
      expect(pidById[0x54]!.decode([0x7F, 0xFF]), closeTo(0.0, 0.001));
    });
    test('New O2 voltage sensors resolve', () {
      expect(pidById[0x18]!.decode([0x64, 0x00]), closeTo(0.5, 0.001));
    });
  });

  group('splitMode01', () {
    test('splits multi-PID payload by byte width', () {
      final m = splitMode01([0x41, 0x05, 0x75, 0x0C, 0x1A, 0xF8, 0x0D, 0x50]);
      expect(m.keys.toSet(), {0x05, 0x0C, 0x0D});
      expect(pidById[0x05]!.decode(m[0x05]!), 77);
      expect(pidById[0x0C]!.decode(m[0x0C]!), closeTo(1726, 0.001));
      expect(pidById[0x0D]!.decode(m[0x0D]!), 80);
    });
  });

  group('enum text maps', () {
    test('OBD compliance 0x1C', () {
      expect(obdComplianceText(0x04), contains('EU petrol'));
    });
    test('fuel type 0x51', () {
      expect(fuelTypeText(0x02), 'Diesel');
    });
    test('secondary air 0x12', () {
      expect(secondaryAirText(0x01), 'upstream of catalyst');
    });
  });

  group('UDS reference tables', () {
    test('service lookup and positive sid', () {
      final s = udsService(0x22)!;
      expect(s.name, contains('Read data by identifier'));
      expect(s.positiveSid, 0x62);
    });
    test('NRC text', () {
      expect(udsNrcText(0x78), contains('progress'));
      expect(udsNrcText(0x11), contains('not supported'));
    });
    test('DID names', () {
      expect(udsDidName(0xF187), contains('Part number'));
      expect(udsDidName(0x0600), contains('long coding'));
      expect(udsDidName(0x1234), 'DID 0x1234');
    });
    test('session/reset types', () {
      expect(udsSessionTypes[0x03], contains('Extended'));
      expect(udsResetTypes[0x01], contains('Hard'));
    });
    test('security level parity text', () {
      expect(udsSecurityLevelText(0x01), contains('requestSeed'));
      expect(udsSecurityLevelText(0x02), contains('sendKey'));
    });
  });
}
