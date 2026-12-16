/// The UDS layer of a brand pack: which request/response pairs to probe,
/// which fault-memory requests to try, which identification DIDs to read and
/// (optionally) manufacturer live-data DIDs with their scaling.
///
/// This lives in the pack, not in code, so adding a make is a data change.
/// Nothing here is a security-access or coding definition: packs carry reads.
library;

import 'generic_scan.dart';
import 'module_scan.dart';

/// Integers in packs are numbers, or strings read as hex (CAN ids and DIDs are
/// conventionally written hex: `"7E0"`, `"F190"`).
int? _asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) {
    final s = v.trim().replaceFirst('0x', '').replaceFirst('0X', '');
    return int.tryParse(s, radix: 16);
  }
  return null;
}

/// One manufacturer live value, read with `22 <did>`.
///
/// Two row shapes decode the payload (the bytes after the `62 DID` echo):
///
/// * byte rows: `bytes` big-endian bytes from the start, `raw * scale + offset`
///   (the original pack shape);
/// * bit rows, the open OBDb signal format: `bix` (bit offset, counted
///   MSB-first from the first data byte), `len` (bits), optional `signed`,
///   `lsbFirst` (little-endian bytes), `mul`, `div`, `add`, `min`/`max` (the
///   scaled value is clamped when both are given) and `map` (raw value →
///   text, for states).
///
/// A row may name its own control module (`tx`/`rx`), the diagnostic session
/// it needs (`session`, e.g. `03` extended), a display `group`, a stable `id`
/// and the model `years` it applies to. All of these are optional, so packs
/// written before them still parse and decode the same.
class BrandLivePid {
  const BrandLivePid({
    required this.did,
    required this.name,
    this.unit = '',
    this.bytes = 1,
    this.scale = 1,
    this.offset = 0,
    this.id,
    this.tx,
    int? rx,
    this.session,
    this.group,
    this.bitOffset,
    this.bitLength,
    this.signed = false,
    this.lsbFirst = false,
    this.min,
    this.max,
    this.enumTexts = const {},
    this.fromYear,
    this.toYear,
    this.wmi = const [],
    this.models = const [],
    this.notModels = const [],
    this.yearGap = false,
    this.yearList = const [],
  }) : _rx = rx;

  final int did;
  final String name;
  final String unit;

  /// Width of the payload, big-endian, starting at the first data byte
  /// (byte rows; ignored when [bitLength] is set).
  final int bytes;

  /// `raw * scale + offset`. Bit rows store `mul / div` and `add` here.
  final double scale;
  final double offset;

  /// Stable identifier (OBDb signal id), unique within a pack.
  final String? id;

  /// Physical request id of the control module; null = the caller's default.
  final int? tx;
  final int? _rx;

  /// Response id; defaults to `tx + 8` like the rest of the pack format.
  int? get rx => _rx ?? (tx == null ? null : tx! + 8);

  /// UDS session sub-function the module must be in (`0x03` = extended);
  /// null = the default session.
  final int? session;
  final String? group;

  /// Bit-level layout (null = byte row).
  final int? bitOffset;
  final int? bitLength;
  final bool signed;
  final bool lsbFirst;
  final double? min;
  final double? max;

  /// Raw value → text, for state signals.
  final Map<int, String> enumTexts;
  final int? fromYear;
  final int? toYear;

  /// VIN prefixes (WMI, e.g. `WAU`) this row is for; empty means every car the
  /// pack covers. Lets one pack hold rows for several models.
  final List<String> wmi;

  /// VIN model codes (characters 7–8, e.g. `8T` for an A5, `AN` for the
  /// US-market CC) this row is for; empty means every model. Lets one pack
  /// cover a whole make without a platform-specific signal leaking onto
  /// other cars.
  final List<String> models;

  /// Strict model check: a row scoped to models needs a known VIN.
  bool appliesToVin(String? vin) =>
      models.isEmpty || (vin != null && vin.length >= 8 && models.contains(vin.substring(6, 8).toUpperCase()));

  /// VIN model codes this row is NOT for: a make-wide fallback row (OBDb's
  /// make repo) is hidden on models that have rows of their own.
  final List<String> notModels;

  /// OBDb's "outside the gap" filter: with [yearGap], the row applies to
  /// years ≥ [fromYear] or ≤ [toYear] instead of between them.
  final bool yearGap;

  /// Extra model years the row applies to regardless of the range.
  final List<int> yearList;

  bool get isEnum => enumTexts.isNotEmpty;

  /// Whether this row applies to a car of [modelYear] and [vin] (unknown
  /// year or VIN: yes).
  bool appliesTo(int? modelYear, {String? vin}) {
    if (wmi.isNotEmpty && vin != null && vin.length >= 3) {
      final w = vin.substring(0, 3).toUpperCase();
      if (!wmi.any((x) => x.toUpperCase() == w)) return false;
    }
    if (models.isNotEmpty && vin != null && vin.length >= 8) {
      final m = vin.substring(6, 8).toUpperCase();
      if (!models.any((x) => x.toUpperCase() == m)) return false;
    }
    if (notModels.isNotEmpty && vin != null && vin.length >= 8) {
      final m = vin.substring(6, 8).toUpperCase();
      if (notModels.any((x) => x.toUpperCase() == m)) return false;
    }
    if (modelYear == null) return true;
    if (yearList.contains(modelYear)) return true;
    final lo = fromYear, hi = toYear;
    if (lo == null && hi == null) return yearList.isEmpty;
    if (yearGap && lo != null && hi != null) return modelYear >= lo || modelYear <= hi;
    if (lo != null && modelYear < lo) return false;
    if (hi != null && modelYear > hi) return false;
    return true;
  }

  int? _raw(List<int> payload) {
    final len = bitLength;
    if (len == null) {
      if (payload.length < bytes || bytes <= 0) return null;
      var raw = 0;
      for (var i = 0; i < bytes; i++) {
        raw = (raw << 8) | payload[i];
      }
      return raw;
    }
    final start = bitOffset ?? 0;
    if (len <= 0 || len > 52 || start < 0 || start + len > payload.length * 8) return null;
    var data = payload;
    if (lsbFirst && len > 8) {
      final first = start ~/ 8;
      final count = (len + 7) ~/ 8;
      data = [...payload];
      data.setRange(first, first + count, payload.sublist(first, first + count).reversed);
    }
    var raw = 0;
    for (var i = start; i < start + len; i++) {
      final bit = (data[i ~/ 8] >> (7 - i % 8)) & 1;
      raw = (raw << 1) | bit;
    }
    if (signed && raw & (1 << (len - 1)) != 0) raw -= 1 << len;
    return raw;
  }

  /// The scaled value, or null when the payload is too short.
  double? decode(List<int> payload) {
    final raw = _raw(payload);
    if (raw == null) return null;
    var v = raw * scale + offset;
    final lo = min, hi = max;
    if (lo != null && hi != null && hi > lo) v = v.clamp(lo, hi).toDouble();
    return v;
  }

  /// The state text of an enumeration row (null: not an enum, too short, or
  /// a raw value the pack does not name).
  String? decodeText(List<int> payload) {
    if (!isEnum) return null;
    final raw = _raw(payload);
    return raw == null ? null : enumTexts[raw];
  }

  static BrandLivePid? parse(Object? row) {
    if (row is Map) {
      final did = _asInt(row['did']);
      final name = row['name']?.toString();
      if (did == null || name == null) return null;
      double? num_(String k) => (row[k] as num?)?.toDouble();
      final mul = num_('mul');
      final div = num_('div');
      final bitLength = (row['len'] as num?)?.toInt();
      final years = row['years'];
      final map = row['map'];
      return BrandLivePid(
        did: did,
        name: name,
        unit: row['unit']?.toString() ?? '',
        bytes: (row['bytes'] as num?)?.toInt() ?? 1,
        scale: num_('scale') ?? (mul ?? 1) / (div == null || div == 0 ? 1 : div),
        offset: num_('offset') ?? num_('add') ?? 0,
        id: row['id']?.toString(),
        tx: _asInt(row['tx']),
        rx: _asInt(row['rx']),
        session: _asInt(row['session']),
        group: row['group']?.toString(),
        bitOffset: (row['bix'] as num?)?.toInt(),
        bitLength: bitLength,
        signed: row['signed'] == true,
        lsbFirst: row['lsbFirst'] == true,
        min: num_('min'),
        max: num_('max'),
        enumTexts: {
          if (map is Map)
            for (final e in map.entries)
              if (int.tryParse('${e.key}') case final k?) k: '${e.value}',
        },
        fromYear: years is List && years.isNotEmpty ? (years[0] as num?)?.toInt() : null,
        toYear: years is List && years.length > 1 ? (years[1] as num?)?.toInt() : null,
        wmi: [
          if (row['wmi'] case final List w)
            for (final x in w) '$x',
        ],
        models: [
          if (row['models'] case final List m)
            for (final x in m) '$x'.toUpperCase(),
        ],
        notModels: [
          if (row['notModels'] case final List m)
            for (final x in m) '$x',
        ],
        yearGap: row['yearGap'] == true,
        yearList: [
          if (row['yearList'] case final List y)
            for (final x in y)
              if (x is num) x.toInt(),
        ],
      );
    }
    if (row is List && row.length >= 2) {
      final did = _asInt(row[0]);
      if (did == null) return null;
      return BrandLivePid(
        did: did,
        name: '${row[1]}',
        unit: row.length > 2 ? '${row[2]}' : '',
        bytes: row.length > 3 ? (row[3] as num).toInt() : 1,
        scale: row.length > 4 ? (row[4] as num).toDouble() : 1,
        offset: row.length > 5 ? (row[5] as num).toDouble() : 0,
      );
    }
    return null;
  }

  /// The row as pack JSON; [parse] reads it back.
  Map<String, Object?> toJson() {
    String h(int v, int w) => v.toRadixString(16).toUpperCase().padLeft(w, '0');
    return {
      if (id != null) 'id': id,
      'did': h(did, 4),
      'name': name,
      'unit': unit,
      if (tx != null) 'tx': h(tx!, 3),
      if (_rx != null) 'rx': h(_rx, 3),
      if (session != null) 'session': h(session!, 2),
      if (group != null) 'group': group,
      if (bitLength == null) 'bytes': bytes,
      if (bitOffset != null) 'bix': bitOffset,
      if (bitLength != null) 'len': bitLength,
      if (signed) 'signed': true,
      if (lsbFirst) 'lsbFirst': true,
      'scale': scale,
      'offset': offset,
      if (min != null) 'min': min,
      if (max != null) 'max': max,
      if (enumTexts.isNotEmpty) 'map': {for (final e in enumTexts.entries) '${e.key}': e.value},
      if (fromYear != null || toYear != null) 'years': [fromYear, toYear],
      if (wmi.isNotEmpty) 'wmi': wmi,
      if (models.isNotEmpty) 'models': models,
      if (notModels.isNotEmpty) 'notModels': notModels,
      if (yearGap) 'yearGap': true,
      if (yearList.isNotEmpty) 'yearList': yearList,
    };
  }
}

/// A pack's UDS read profile.
class UdsProfile {
  const UdsProfile({
    this.targets = const [],
    this.dtcChain = const [],
    this.identDids = const [],
    this.livePids = const [],
  });

  /// Empty lists mean "use the standard generic defaults".
  final List<GenericUdsTarget> targets;
  final List<String> dtcChain;
  final List<int> identDids;
  final List<BrandLivePid> livePids;

  bool get isEmpty => targets.isEmpty && dtcChain.isEmpty && identDids.isEmpty && livePids.isEmpty;

  /// Live PIDs that apply to this VIN's model code, e.g. CC-only identifiers
  /// stay off every other VW-group car sharing the same brand pack.
  List<BrandLivePid> livePidsFor(String? vin) => [for (final p in livePids) if (p.appliesToVin(vin)) p];

  /// Options for [scanGenericUdsModules], with pack values taking precedence
  /// over the standard defaults only where the pack actually says something.
  GenericScanOptions scanOptions({
    Duration presenceTimeout = const Duration(milliseconds: 800),
    Duration identTimeout = const Duration(milliseconds: 900),
    Duration dtcTimeout = const Duration(milliseconds: 1500),
    bool broadcastProbe = true,
    bool restore = true,
  }) {
    const defaults = GenericScanOptions();
    return GenericScanOptions(
      targets: targets.isEmpty ? defaults.targets : targets,
      dtcChain: dtcChain.isEmpty ? defaults.dtcChain : dtcChain,
      identDids: identDids.isEmpty ? defaults.identDids : identDids,
      presenceTimeout: presenceTimeout,
      identTimeout: identTimeout,
      dtcTimeout: dtcTimeout,
      broadcastProbe: broadcastProbe,
      restore: restore,
    );
  }

  /// Parse a pack's `uds` object plus its `modules` rows
  /// `[jxxx, name, diagAddress, canTx, canRx, confidence]`.
  static UdsProfile? parse(Object? uds, {Object? modules}) {
    final u = uds is Map ? uds : const {};
    final targets = <GenericUdsTarget>[];

    for (final row in (modules as List? ?? const [])) {
      if (row is! List || row.length < 3) continue;
      final tx = _asInt(row.length > 3 ? row[3] : null);
      final rx = _asInt(row.length > 4 ? row[4] : null) ?? (tx == null ? null : tx + 8);
      if (tx == null || rx == null) continue;
      final name = '${row[1]}'.trim();
      targets.add(GenericUdsTarget(tx, rx, name.isEmpty ? 'Control module ${_id3(tx)}' : name));
    }

    // A pack may also give a bare `uds_targets` list of [tx, rx, name].
    for (final row in (u['targets'] as List? ?? const [])) {
      if (row is! List || row.isEmpty) continue;
      final tx = _asInt(row[0]);
      final rx = _asInt(row.length > 1 ? row[1] : null) ?? (tx == null ? null : tx + 8);
      if (tx == null || rx == null) continue;
      targets.add(GenericUdsTarget(tx, rx, row.length > 2 ? '${row[2]}' : 'Control module ${_id3(tx)}'));
    }

    final dtcChain = [
      for (final x in (u['dtc_read_chain'] as List? ?? const []))
        if (x is String && x.isNotEmpty) x.toUpperCase().replaceAll(' ', ''),
    ];
    final identDids = <int>[
      for (final x in (u['ident_dids'] as List? ?? const []))
        if (_asInt(x) case final d?) d,
    ];
    final livePids = <BrandLivePid>[
      for (final row in (u['live'] as List? ?? const []))
        if (BrandLivePid.parse(row) case final p?) p,
    ];

    if (targets.isEmpty && dtcChain.isEmpty && identDids.isEmpty && livePids.isEmpty) return null;
    return UdsProfile(targets: targets, dtcChain: dtcChain, identDids: identDids, livePids: livePids);
  }

  /// Build a profile from a completed scan of a real car, so a pack can be
  /// produced from the owner's own measurement instead of a copied table.
  ///
  /// Only modules that answered are kept, and only CAN pairs: K-line results
  /// have `tx == 0` and belong to the K-line address list, not to UDS targets.
  /// The identification DIDs are exactly the ones that returned a value.
  static UdsProfile? fromScan(
    Iterable<ModuleResult> results, {
    List<String> dtcChain = const [],
    List<BrandLivePid> livePids = const [],
  }) {
    final targets = <GenericUdsTarget>[];
    final dids = <int>{};
    for (final r in results) {
      if (!r.present || r.module.tx == 0) continue;
      targets.add(GenericUdsTarget(r.module.tx, r.module.rx, r.module.name));
      if (r.vin != null) dids.add(0xF190);
      if (r.partNumber != null) dids.add(0xF187);
      if (r.softwareVersion != null) dids.add(0xF189);
      if (r.hardwareNumber != null) dids.add(0xF191);
      if (r.systemName != null) dids.add(0xF197);
      if (r.serialNumber != null) dids.add(0xF18C);
      if (r.supplierSoftware != null) dids.add(0xF194);
    }
    if (targets.isEmpty && dids.isEmpty && livePids.isEmpty) return null;
    return UdsProfile(
      targets: targets,
      dtcChain: dtcChain,
      identDids: dids.toList()..sort(),
      livePids: livePids,
    );
  }

  /// The `uds` object to write into a pack; [parse] reads it back.
  Map<String, Object?> toJson() => {
        if (dtcChain.isNotEmpty) 'dtc_read_chain': dtcChain,
        if (identDids.isNotEmpty)
          'ident_dids': [for (final d in identDids) d.toRadixString(16).toUpperCase().padLeft(4, '0')],
        if (livePids.isNotEmpty) 'live': [for (final p in livePids) p.toJson()],
        if (targets.isNotEmpty)
          'targets': [
            for (final t in targets) [t.txHex, t.rxHex, t.name],
          ],
      };

  static String _id3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');
}
