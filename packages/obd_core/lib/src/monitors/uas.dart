/// SAE J1979 Appendix E — Unit and Scaling IDs (UASID) for service $06.
///
/// J1979 APR2002 Appendix E: `$01–$7F` are unsigned scaling identifiers,
/// `$80–$FE` signed, `$00` and `$FF` are reserved. This table carries only the
/// identifiers whose scaling could be checked against the standard's own
/// minimum/maximum columns (scale × 65535 must equal the printed maximum):
///
/// | ID | scaling per bit | max (standard) |
/// |----|-----------------|----------------|
/// | 01 | 1               | 65535          |
/// | 02 | 0.1             | 6553.5         |
/// | 03 | 0.01            | 655.35         |
/// | 04 | 0.001           | 65.535         |
/// | 05 | 0.0000305       | 1.999          |
/// | 06 | 0.000305        | 19.988         |
/// | 07 | 0.25 rpm        | 16384 rpm      |
/// | 08 | 0.01 km/h       | 655.35 km/h    |
/// | 09 | 1 km/h          | 65535 km/h     |
///
/// Everything else is reported as a raw count with its identifier, not as a
/// guessed physical value. Signed identifiers ($80–$FE) are left undecoded
/// until each one is transcribed and checked the same way.
library;

/// One Unit and Scaling identifier.
class Uas {
  const Uas(this.id, this.scale, this.unit, this.label, {this.decoded = true});

  /// Identifier byte, `$01–$FE`.
  final int id;

  /// Multiplier applied to the raw count.
  final double scale;

  /// Physical unit, empty for a dimensionless/raw value.
  final String unit;

  /// Short description for the UI.
  final String label;

  /// False when Revline only knows that the identifier exists.
  final bool decoded;

  String get hex => id.toRadixString(16).toUpperCase().padLeft(2, '0');

  /// Human-readable scaling, e.g. `0.25 rpm/bit`.
  String get scalingText {
    if (!decoded) return 'UAS $hex (scaling not in Revline’s table)';
    if (scale == 1) return unit.isEmpty ? 'raw count' : '1 $unit/bit';
    final s = scale.toStringAsFixed(scale < 0.0001 ? 7 : 6).replaceFirst(RegExp(r'0+$'), '');
    return unit.isEmpty ? '$s per bit' : '$s $unit/bit';
  }

  /// The standard's identifiers; unknowns come back as a raw count.
  static Uas lookup(int id) =>
      _known[id] ?? Uas(id, 1, '', id >= 0x80 ? 'Signed UAS ${_hex(id)} (not decoded)' : 'UAS ${_hex(id)} (not decoded)', decoded: false);

  static String _hex(int id) => id.toRadixString(16).toUpperCase().padLeft(2, '0');

  /// True when [id] is a signed identifier range (`$80–$FE`).
  static bool isSignedRange(int id) => id >= 0x80 && id <= 0xFE;

  static const _known = <int, Uas>{
    0x01: Uas(0x01, 1, '', 'Raw value'),
    0x02: Uas(0x02, 0.1, '', 'Raw value ×0.1'),
    0x03: Uas(0x03, 0.01, '', 'Raw value ×0.01'),
    0x04: Uas(0x04, 0.001, '', 'Raw value ×0.001'),
    0x05: Uas(0x05, 0.0000305, '', 'Ratio (0–1.999)'),
    0x06: Uas(0x06, 0.000305, '', 'Ratio (0–19.988)'),
    0x07: Uas(0x07, 0.25, 'rpm', 'Rotational frequency'),
    0x08: Uas(0x08, 0.01, 'km/h', 'Speed'),
    0x09: Uas(0x09, 1, 'km/h', 'Speed'),
  };
}
