/// Revline data packs: per-make databases (fault-code texts, models, adaptation
/// and output-test names, coding names, formulas) that the user installs from a
/// pack source or a file. Packs are data only — never code — and are kept out of
/// the app build and the repository.
library;

import 'dart:convert';

import '../care/service_schedule.dart';
import '../uds/brand_pack.dart';
import '../uds/service_function.dart';
import 'pack_screen.dart';

const packFormat = 'revline-pack';
const packIndexFormat = 'revline-pack-index';
const packSchema = 1;

class PackFormatException implements Exception {
  PackFormatException(this.message);
  final String message;
  @override
  String toString() => 'PackFormatException: $message';
}

/// Header of a pack; also what a source index advertises before download.
class PackMeta {
  PackMeta({
    required this.id,
    required this.make,
    required this.title,
    required this.version,
    this.brands = const [],
    this.wmi = const [],
    this.counts = const {},
    this.built,
    this.notice = '',
    this.size,
    this.sha256,
    this.url,
  });

  final String id;
  final String make;
  final String title;

  /// Sortable version string (we use the build date, e.g. 2026.11.25).
  final String version;
  final List<String> brands;

  /// VIN world-manufacturer identifiers (first 3 VIN characters) this pack covers.
  final List<String> wmi;
  final Map<String, int> counts;
  final DateTime? built;
  final String notice;

  /// Download details (index entries only).
  final int? size;
  final String? sha256;
  final String? url;

  bool coversVin(String? vin) => vin != null && vin.length >= 3 && wmi.contains(vin.substring(0, 3).toUpperCase());

  /// True when [other] (e.g. from a source index) is newer than this one.
  bool olderThan(PackMeta other) => other.id == id && other.version.compareTo(version) > 0;

  factory PackMeta.fromJson(Map<String, dynamic> j) {
    final built = j['built'] is String ? DateTime.tryParse(j['built'] as String) : null;
    return PackMeta(
      id: (j['id'] ?? '') as String,
      make: (j['make'] ?? '') as String,
      title: (j['title'] ?? j['make'] ?? 'Data pack') as String,
      version: (j['version'] as String?) ??
          (built == null
              ? '0'
              : '${built.year}.${built.month.toString().padLeft(2, '0')}.${built.day.toString().padLeft(2, '0')}'),
      brands: [for (final b in (j['brands'] as List? ?? const [])) '$b'],
      wmi: [for (final w in (j['wmi'] as List? ?? const [])) '$w'.toUpperCase()],
      counts: {for (final e in ((j['counts'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
      built: built,
      notice: (j['notice'] ?? '') as String,
      size: (j['size'] as num?)?.toInt(),
      sha256: j['sha256'] as String?,
      url: j['url'] as String?,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'make': make,
        'title': title,
        'version': version,
        'brands': brands,
        'wmi': wmi,
        'counts': counts,
        if (built != null) 'built': built!.toUtc().toIso8601String(),
        'notice': notice,
        if (size != null) 'size': size,
        if (sha256 != null) 'sha256': sha256,
        if (url != null) 'url': url,
      };
}

/// A pack source's catalogue (`index.json`).
class PackIndex {
  PackIndex(this.name, this.packs);
  final String name;
  final List<PackMeta> packs;

  factory PackIndex.parse(String jsonText) {
    final j = jsonDecode(jsonText);
    if (j is! Map<String, dynamic> || j['format'] != packIndexFormat) {
      throw PackFormatException('Not a Revline pack index');
    }
    if ((j['schema'] as num? ?? 0) > packSchema) {
      throw PackFormatException('Index needs a newer Revline (schema ${j['schema']})');
    }
    return PackIndex((j['name'] ?? 'Pack source') as String,
        [for (final p in (j['packs'] as List? ?? const [])) PackMeta.fromJson(p as Map<String, dynamic>)]);
  }
}

enum RefKind { codes, adaptations, outputTests, coding, models, formulas, specs }

extension RefKindX on RefKind {
  String get label => switch (this) {
        RefKind.codes => 'Fault codes',
        RefKind.adaptations => 'Adaptations',
        RefKind.outputTests => 'Output tests',
        RefKind.coding => 'Coding',
        RefKind.models => 'Models',
        RefKind.formulas => 'Formulas',
        RefKind.specs => 'Specs',
      };

  /// Shown in the reference browser. Specs stay in the pack (and in [DataPack.search]) but
  /// Revline is not a workshop manual, so they are not listed (Warwick, 2026-11-27).
  bool get browsable => this != RefKind.specs;
}

class RefHit {
  RefHit(this.title, this.detail);
  final String title;
  final String detail;
}

/// A loaded pack, indexed for fast lookups.
class DataPack {
  DataPack._(this.meta, Map<String, dynamic> j)
      : _dtc = _codeMap(j['dtc']),
        _obd = _codeMap(j['obd_dtc']),
        _models = _modelMap(j['models']),
        _adaptation = [for (final r in (j['adaptation'] as List? ?? const [])) r as List],
        _actuator = [for (final r in (j['actuator'] as List? ?? const [])) r as List],
        _coding = [for (final r in (j['coding'] as List? ?? const [])) r as List],
        _formulas = [for (final r in (j['formulas'] as List? ?? const [])) r as List],
        _specs = [for (final r in (j['specs'] as List? ?? const [])) r as List],
        modules = [for (final r in (j['modules'] as List? ?? const [])) r as List],
        uds = UdsProfile.parse(j['uds'] ?? j, modules: j['modules']),
        basicSettings = [for (final r in (j['basic_settings'] as List? ?? const [])) r as List],
        screens = _screenMap(j['screens']),
        services = [
          for (final r in (j['service'] as List? ?? const []))
            if (r is Map<String, dynamic>) ServiceFunction.fromJson(r)
        ],
        guides = [
          for (final r in (j['guides'] as List? ?? const []))
            if (r is Map<String, dynamic>) ServiceGuide.fromJson(r)
        ],
        maintenance = [
          for (final r in (j['maintenance'] as List? ?? const []))
            if (r is Map<String, dynamic>) PackMaintenanceItem.fromJson(r)
        ];

  static Map<String, PackScreen> _screenMap(Object? rows) {
    final out = <String, PackScreen>{};
    for (final r in (rows as List? ?? const [])) {
      final s = PackScreen.fromJson(r as Map<String, dynamic>);
      out[s.id] = s;
    }
    return out;
  }

  static Map<String, List<List>> _modelMap(Object? rows) {
    final out = <String, List<List>>{};
    for (final r in (rows as List? ?? const [])) {
      out.putIfAbsent('${(r as List)[0]}', () => []).add(r);
    }
    return out;
  }

  final PackMeta meta;
  final Map<String, String> _dtc;
  final Map<String, String> _obd;
  final Map<String, List<List>> _models;
  final List<List> _adaptation, _actuator, _coding, _formulas;

  /// Manual-derived specifications: [topic, item, value, source].
  final List<List> _specs;

  /// Control-module rows `[jxxx, name, diagAddress, canTx, canRx, confidence]`.
  final List<List> modules;

  /// UDS read profile: probe targets, fault-memory chain, identification DIDs
  /// and manufacturer live DIDs, when the pack declares them.
  final UdsProfile? uds;

  /// Basic-setting routine rows `[uNameId, displayName]`.
  final List<List> basicSettings;

  /// Pack-defined screens by id.
  final Map<String, PackScreen> screens;

  /// Scripted service functions (EPB, service reset, battery …).
  final List<ServiceFunction> services;

  /// Workshop-manual instructions keyed to a service slot or topic.
  final List<ServiceGuide> guides;

  /// Verified procedures for [slot] that apply to [vin].
  List<ServiceFunction> servicesFor(String slot, String? vin) =>
      [for (final f in services) if (f.slot == slot && f.appliesToVin(vin)) f];

  /// Manual notes for [slot] written for this car's model ([vin] chars 7–8); none without a VIN
  /// when the note is model-specific.
  List<ServiceGuide> guidesFor(String slot, String? vin) =>
      [for (final g in guides) if (g.slot == slot && g.appliesToVin(vin)) g];

  /// Manufacturer maintenance schedule entries (from the owner's manuals).
  final List<PackMaintenanceItem> maintenance;

  List<PackMaintenanceItem> maintenanceFor(String? vin) => [for (final m in maintenance) if (m.appliesToVin(vin)) m];

  static Map<String, String> _codeMap(Object? rows) {
    final out = <String, String>{};
    for (final r in (rows as List? ?? const [])) {
      final l = r as List;
      out.putIfAbsent('${l[0]}', () => '${l[1]}'); // first text wins
    }
    return out;
  }

  /// Parse the (already gunzipped) JSON of a `.pack` file.
  factory DataPack.parse(String jsonText) {
    final j = jsonDecode(jsonText);
    if (j is! Map<String, dynamic>) throw PackFormatException('Not a JSON object');
    final m = j['meta'];
    if (m is! Map<String, dynamic> || m['format'] != packFormat) {
      throw PackFormatException('Not a Revline data pack');
    }
    if ((m['schema'] as num? ?? 0) > packSchema) {
      throw PackFormatException('Pack needs a newer Revline (schema ${m['schema']})');
    }
    return DataPack._(PackMeta.fromJson(m), j);
  }

  /// Make-specific text, e.g. VW's wording for P0171.
  String? makeText(String code) => _dtc[code];

  /// Generic SAE text shipped in the pack (used for any make).
  String? genericText(String code) => _obd[code];

  /// VW-group VINs carry the model code in characters 7–8. Rows are
  /// `[code, name, year_from|null, brand?]`; the brand is informational.
  List<String> modelsForVin(String? vin) {
    if (vin == null || vin.length < 8 || !meta.coversVin(vin)) return const [];
    final rows = _models[vin.substring(6, 8).toUpperCase()] ?? const [];
    return [for (final r in rows) r[2] == null ? '${r[1]}' : '${r[1]} (${r[2]} >)'];
  }

  int count(RefKind k) => switch (k) {
        RefKind.codes => _dtc.length,
        RefKind.adaptations => _adaptation.length,
        RefKind.outputTests => _actuator.length,
        RefKind.coding => _coding.length,
        RefKind.models => _models.values.fold(0, (a, b) => a + b.length),
        RefKind.formulas => _formulas.length,
        RefKind.specs => _specs.length,
      };

  /// Case-insensitive search; every word in [query] must appear.
  List<RefHit> search(RefKind kind, String query, {int limit = 200}) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool ok(String s) {
      final l = s.toLowerCase();
      return words.every(l.contains);
    }

    final out = <RefHit>[];
    void add(String title, String detail) {
      if (out.length < limit && ok('$title $detail')) out.add(RefHit(title, detail));
    }

    switch (kind) {
      case RefKind.codes:
        for (final e in _dtc.entries) {
          add(e.key, e.value);
          if (out.length >= limit) break;
        }
      case RefKind.adaptations:
        for (final r in _adaptation) {
          add('${r[1]}', 'Channel ${r[0]} · used by ${r[2]} control-unit variants');
          if (out.length >= limit) break;
        }
      case RefKind.outputTests:
        for (final r in _actuator) {
          add('${r[1]}', 'Test ${r[0]} · used by ${r[2]} control-unit variants');
          if (out.length >= limit) break;
        }
      case RefKind.coding:
        for (final r in _coding) {
          add('${r[1]}', '${r[0]}');
          if (out.length >= limit) break;
        }
      case RefKind.models:
        for (final e in _models.entries) {
          for (final r in e.value) {
            final brand = r.length > 3 && r[3] != null ? ' · ${r[3]}' : '';
            add('${r[1]}', 'Model code ${e.key}${r[2] == null ? '' : ' · from ${r[2]}'}$brand');
          }
          if (out.length >= limit) break;
        }
      case RefKind.formulas:
        for (final r in _formulas) {
          add('${r[1]}', 'Formula ${r[0]}');
          if (out.length >= limit) break;
        }
      case RefKind.specs:
        for (final r in _specs) {
          final src = r.length > 3 && r[3] != null ? ' · ${r[3]}' : '';
          add('${r[1]}: ${r[2]}', '${r[0]}$src');
          if (out.length >= limit) break;
        }
    }
    return out;
  }
}

/// One line of a manufacturer maintenance schedule, as printed in the manual.
class PackMaintenanceItem {
  const PackMaintenanceItem({
    required this.id,
    required this.name,
    this.everyKm,
    this.everyMonths,
    this.note = '',
    this.schedule = '',
    this.source = '',
    this.models = const [],
  });

  /// Matches Revline's Care ids where the item is the same (oil, air, cabin …),
  /// so applying a schedule keeps the owner's service history.
  final String id;
  final String name;
  final double? everyKm;
  final int? everyMonths;
  final String note;

  /// Which schedule this belongs to, e.g. "MY 2014 USA".
  final String schedule;
  final String source;
  final List<String> models;

  bool appliesToVin(String? vin) =>
      models.isEmpty || (vin != null && vin.length >= 8 && models.contains(vin.substring(6, 8).toUpperCase()));

  ServiceItem toServiceItem() => ServiceItem(
        id: id,
        name: name,
        intervalKm: everyKm,
        intervalMonths: everyMonths,
        notes: [note, if (source.isNotEmpty) 'Source: $source'].where((x) => x.isNotEmpty).join('\n'),
      );

  factory PackMaintenanceItem.fromJson(Map<String, dynamic> j) {
    final mi = (j['every_mi'] as num?)?.toDouble();
    final km = (j['every_km'] as num?)?.toDouble();
    return PackMaintenanceItem(
      id: (j['id'] ?? '') as String,
      name: (j['name'] ?? '') as String,
      everyKm: km ?? (mi == null ? null : mi * kmPerMile),
      everyMonths: (j['every_months'] as num?)?.toInt(),
      note: (j['note'] ?? '') as String,
      schedule: (j['schedule'] ?? '') as String,
      source: (j['source'] ?? '') as String,
      models: [for (final x in (j['models'] as List? ?? const [])) '$x'.toUpperCase()],
    );
  }
}
