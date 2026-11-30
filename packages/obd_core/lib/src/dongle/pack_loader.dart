import 'dart:convert';

import 'data_object.dart';

/// A raw byte-blob identifier (serial numbers, long ASCII strings, etc.).
///
/// Wider than a 32-bit scalar, so it is read as raw bytes via
/// `DongleVag.readDataObject` instead of being decoded as a number.
class BlobEntry {
  const BlobEntry({
    required this.module,
    required this.did,
    required this.name,
    this.byteLength,
  });

  final String module;
  final int did;
  final String name;
  final int? byteLength;

  String get didHex =>
      '0x${did.toRadixString(16).toUpperCase().padLeft(4, '0')}';
}

/// Parse the Revline pack JSON (as emitted by `emit_pack.py` /
/// `expand_options.py`) into a flat list of [AdaptationEntry] channels.
///
/// The pack has two record shapes:
///   * numeric — `{did, module, name, bitOffset, bitLength, factor, offset,
///     signed}` (one channel each);
///   * coding/bitmask — `{did, module, name, fields: [{bitOffset, bitLength,
///     factor, offset, signed, valueTexts}]}` (one channel per field).
///
/// Both decode into [AdaptationEntry]. Numeric channels keep their scaling;
/// bit-field channels carry their option titles as [DataObjectSpec.valueTexts].
List<AdaptationEntry> adaptationEntriesFromJson(String json) {
  final data = jsonDecode(json) as List<dynamic>;
  final out = <AdaptationEntry>[];
  for (final raw in data) {
    final r = raw as Map<String, dynamic>;
    final did = (r['did'] as num?)?.toInt() ?? 0;
    final module = (r['module'] as String?) ?? '';
    final name = (r['name'] as String?) ?? '';

    final fields = r['fields'] as List<dynamic>?;
    final list = fields ?? [r];
    for (final f in list) {
      final spec = _specFromMap(name, f as Map<String, dynamic>);
      out.add(AdaptationEntry(module: module, did: did, spec: spec));
    }
  }
  return out;
}

/// Parse the pack's blob records (serial numbers etc.) into [BlobEntry].
List<BlobEntry> blobEntriesFromJson(String json) {
  final data = jsonDecode(json) as List<dynamic>;
  final out = <BlobEntry>[];
  for (final raw in data) {
    final r = raw as Map<String, dynamic>;
    out.add(BlobEntry(
      module: (r['module'] as String?) ?? '',
      did: (r['did'] as num?)?.toInt() ?? 0,
      name: (r['name'] as String?) ?? '',
      byteLength: (r['byteLength'] as num?)?.toInt(),
    ));
  }
  return out;
}

DataObjectSpec _specFromMap(String name, Map<String, dynamic> f) {
  final valueTexts = <int, String>{};
  for (final e in (f['valueTexts'] as Map<String, dynamic>? ?? {}).entries) {
    valueTexts[int.parse(e.key)] = '${e.value}';
  }
  return DataObjectSpec(
    name: name,
    bitOffset: (f['bitOffset'] as num?)?.toInt() ?? 0,
    bitLength: (f['bitLength'] as num?)?.toInt() ?? 0,
    signed: (f['signed'] as bool?) ?? false,
    factor: (f['factor'] as num?) ?? 1,
    offset: (f['offset'] as num?) ?? 0,
    unit: f['unit'],
    valueTexts: valueTexts,
  );
}
