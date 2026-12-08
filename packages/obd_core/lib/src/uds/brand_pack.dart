/// The UDS layer of a brand pack: which request/response pairs to probe,
/// which fault-memory requests to try, which identification DIDs to read and
/// (optionally) manufacturer live-data DIDs with their scaling.
///
/// This lives in the pack, not in code, so adding a make is a data change.
/// Nothing here is a security-access or coding definition: packs carry reads.
library;

import 'generic_scan.dart';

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
class BrandLivePid {
  const BrandLivePid({
    required this.did,
    required this.name,
    this.unit = '',
    this.bytes = 1,
    this.scale = 1,
    this.offset = 0,
  });

  final int did;
  final String name;
  final String unit;

  /// Width of the payload, big-endian, starting at the first data byte.
  final int bytes;
  final double scale;
  final double offset;

  double? decode(List<int> payload) {
    if (payload.length < bytes || bytes <= 0) return null;
    var raw = 0;
    for (var i = 0; i < bytes; i++) {
      raw = (raw << 8) | payload[i];
    }
    return raw * scale + offset;
  }

  static BrandLivePid? parse(Object? row) {
    if (row is Map) {
      final did = _asInt(row['did']);
      final name = row['name']?.toString();
      if (did == null || name == null) return null;
      return BrandLivePid(
        did: did,
        name: name,
        unit: row['unit']?.toString() ?? '',
        bytes: (row['bytes'] as num?)?.toInt() ?? 1,
        scale: (row['scale'] as num?)?.toDouble() ?? 1,
        offset: (row['offset'] as num?)?.toDouble() ?? 0,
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

  static String _id3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');
}
