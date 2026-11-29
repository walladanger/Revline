/// Decoding and encoding of data objects inside a `22 <did>` payload.
///
/// A control module exposes its long coding, adaptation channels and measuring
/// values as *data objects*: named bit fields inside the byte block returned by
/// ReadDataByIdentifier (`22`) and written back with WriteDataByIdentifier
/// (`2E`). The wire protocol only carries the bytes; the field layout — bit
/// position, width, signedness, scaling and value texts — is metadata supplied
/// by the module's diagnostic description, so it is modelled here in a compact
/// form that a data pack can carry.
///
/// Bit numbering follows ISO 14229 / ODX: big-endian, bit 0 is the most
/// significant bit of the first payload byte.
library;

/// A named, scaled bit field inside a data-by-identifier payload.
class DataObjectSpec {
  const DataObjectSpec({
    required this.name,
    required this.bitLength,
    this.bitOffset = 0,
    this.signed = false,
    this.factor = 1,
    this.offset = 0,
    this.unit,
    this.min,
    this.max,
    this.valueTexts = const {},
    this.readOnly = false,
  })  : assert(bitLength > 0 && bitLength <= 32),
        assert(bitOffset >= 0),
        assert(factor != 0);

  /// Human readable name, e.g. "Coming-home delay".
  final String name;

  /// Index of the field's most significant bit, counted from the MSB of the
  /// first payload byte.
  final int bitOffset;

  /// Field width in bits (1..32).
  final int bitLength;

  /// Whether the raw field is two's complement.
  final bool signed;

  /// Physical value = raw * [factor] + [offset].
  final num factor;
  final num offset;

  final String? unit;

  /// Advertised physical limits, when the description gives them. Used for
  /// validation hints only; [rawFor] enforces the raw bit range.
  final num? min;
  final num? max;

  /// Optional texts keyed by raw value, for enumerated fields.
  final Map<int, String> valueTexts;

  /// True when the module accepts reads but not writes for this field.
  final bool readOnly;

  int get lastBit => bitOffset + bitLength - 1;

  /// Number of bytes needed to hold this field.
  int get byteLength => (lastBit ~/ 8) + 1;

  /// Whether a payload of [byteLength] bytes is long enough to contain it.
  bool fitsIn(int byteLength) => lastBit < byteLength * 8;

  /// Extract the raw field from [bytes] without scaling.
  int rawFrom(List<int> bytes) {
    if (!fitsIn(bytes.length)) {
      throw RangeError(
        '$name needs ${byteLength} bytes, payload has ${bytes.length}',
      );
    }
    var raw = 0;
    for (var i = 0; i < bitLength; i++) {
      final pos = bitOffset + i;
      final bit = 7 - (pos & 7);
      raw = (raw << 1) | ((bytes[pos >> 3] >> bit) & 1);
    }
    return raw;
  }

  /// Apply signedness and scaling to a raw field.
  num physicalOf(int raw) {
    final signedRaw = signed && (raw & (1 << (bitLength - 1))) != 0
        ? raw - (1 << bitLength)
        : raw;
    if (factor == 1 && offset == 0) return signedRaw;
    return signedRaw * factor + offset;
  }

  /// Convert a physical value to the raw bit pattern, checking the range.
  int rawFor(num value) {
    if (factor == 0) throw StateError('$name has a zero scale factor');
    final raw = ((value - offset) / factor).round();
    final lo = signed ? -(1 << (bitLength - 1)) : 0;
    final hi = signed ? (1 << (bitLength - 1)) - 1 : (1 << bitLength) - 1;
    if (raw < lo || raw > hi) {
      throw RangeError('$name: $value is outside $lo..$hi');
    }
    return raw & ((1 << bitLength) - 1);
  }

  /// Decode the field from a full payload.
  DataObjectValue decode(List<int> bytes) {
    final raw = rawFrom(bytes);
    final value = physicalOf(raw);
    return DataObjectValue(
      spec: this,
      raw: raw,
      value: value,
      text: valueTexts[raw],
    );
  }

  /// Set the field in [bytes] in place, leaving every other bit untouched.
  void writeInto(List<int> bytes, num value) {
    if (!fitsIn(bytes.length)) {
      throw RangeError(
        '$name needs ${byteLength} bytes, payload has ${bytes.length}',
      );
    }
    final raw = rawFor(value);
    for (var i = 0; i < bitLength; i++) {
      final pos = bitOffset + i;
      final byteIndex = pos >> 3;
      final bit = 7 - (pos & 7);
      final set = (raw >> (bitLength - 1 - i)) & 1;
      bytes[byteIndex] = set == 1
          ? bytes[byteIndex] | (1 << bit)
          : bytes[byteIndex] & ~(1 << bit) & 0xFF;
    }
  }

  /// Encode [value] into a fresh payload of [byteLength] bytes.
  List<int> encode(num value, int byteLength) {
    final out = List<int>.filled(byteLength, 0);
    writeInto(out, value);
    return out;
  }
}

/// A decoded field: the raw bits, the physical value and any value text.
class DataObjectValue {
  const DataObjectValue({
    required this.spec,
    required this.raw,
    required this.value,
    this.text,
  });

  final DataObjectSpec spec;
  final int raw;
  final num value;
  final String? text;

  @override
  String toString() {
    final t = text;
    if (t != null) return t;
    final unit = spec.unit;
    final v = _formatNumber(value);
    return unit == null ? v : '$v $unit';
  }
}

/// Drop the fractional part of whole doubles so scaled values read naturally
/// (`-20 °C`, not `-20.0 °C`).
String _formatNumber(num value) {
  if (value is double && value == value.roundToDouble() && value.abs() < 1e15) {
    return value.toInt().toString();
  }
  return '$value';
}

/// One adaptation channel: a [spec] field inside the payload of [did] on the
/// module at [module] (the two-character diagnostic address, e.g. `09`).
class AdaptationEntry {
  const AdaptationEntry({
    required this.module,
    required this.did,
    required this.spec,
  });

  final String module;
  final int did;
  final DataObjectSpec spec;

  String get didHex => '0x${did.toRadixString(16).toUpperCase().padLeft(4, '0')}';
}

/// A channel read back from the module, with the payload it was decoded from.
class AdaptationValue {
  const AdaptationValue(this.entry, this.payload, this.value);

  final AdaptationEntry entry;
  final List<int> payload;
  final DataObjectValue value;

  String get name => entry.spec.name;
  String get didHex => entry.didHex;

  @override
  String toString() => '$name: $value';
}
