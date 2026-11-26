import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/packs/pack_io.dart';

/// An installed pack: its header, file and (once loaded) its data.
class InstalledPack {
  InstalledPack(this.meta, this.path, this.bytes, this.data);
  final PackMeta meta;
  final String path;
  final int bytes;
  final DataPack data;
}

/// A place packs can be downloaded from: any URL serving a Revline `index.json`
/// (your desktop, a NAS, a private web server). Local-first: no account, no cloud.
class PackSource {
  PackSource(this.url, {this.name = '', this.packs = const [], this.error, this.checked});
  final String url;
  String name;
  List<PackMeta> packs;
  String? error;
  DateTime? checked;

  Uri resolve(PackMeta p) => Uri.parse(url).resolve(p.url ?? 'revline-${p.id}.pack');
}

/// Pack store: install from a source or a file, update, remove, and pick the
/// right pack for the connected car by its VIN.
class PackRepository extends ChangeNotifier {
  PackRepository(this._prefs);

  final SharedPreferences _prefs;
  final installed = <String, InstalledPack>{};
  final sources = <PackSource>[];

  /// Pack id → download progress 0..1 (or null while sizing up).
  final progress = <String, double?>{};
  String? lastError;
  bool loading = false;
  String? _vin;

  bool get supported => packsSupported;

  /// The pack used for this car: VIN match first, else the only installed pack.
  InstalledPack? get active {
    for (final p in installed.values) {
      if (p.meta.coversVin(_vin)) return p;
    }
    return installed.length == 1 ? installed.values.first : null;
  }

  bool get activeMatchesVin => active != null && active!.meta.coversVin(_vin);

  /// A pack a source offers for this car that isn't installed yet.
  (PackSource, PackMeta)? get suggestion {
    if (_vin == null || installed.values.any((p) => p.meta.coversVin(_vin))) return null;
    for (final s in sources) {
      for (final p in s.packs) {
        if (p.coversVin(_vin)) return (s, p);
      }
    }
    return null;
  }

  PackMeta? updateFor(String id) {
    final mine = installed[id]?.meta;
    if (mine == null) return null;
    for (final s in sources) {
      for (final p in s.packs) {
        if (mine.olderThan(p)) return p;
      }
    }
    return null;
  }

  PackSource? sourceOf(PackMeta p) {
    for (final s in sources) {
      if (s.packs.any((x) => identical(x, p))) return s;
    }
    return null;
  }

  void setVin(String? vin) {
    if (vin == _vin) return;
    _vin = vin;
    _registerLookups();
    notifyListeners();
  }

  /// Fault-code wording: the car's make pack first, then any pack's generic table.
  void _registerLookups() {
    dtcTextLookups
      ..clear()
      ..add((code) => active?.data.makeText(code))
      ..add((code) {
        for (final p in installed.values) {
          final t = p.data.genericText(code);
          if (t != null) return t;
        }
        return null;
      });
  }

  Future<void> init() async {
    for (final u in _prefs.getStringList('packSources') ?? const <String>[]) {
      sources.add(PackSource(u));
    }
    if (!supported) return;
    loading = true;
    notifyListeners();
    try {
      for (final path in await listPackFiles()) {
        try {
          final bytes = await readFileBytes(path);
          final pack = await _parse(bytes);
          installed[pack.meta.id] = InstalledPack(pack.meta, path, bytes.length, pack);
        } catch (e) {
          lastError = 'Skipped a damaged pack file: $e';
        }
      }
      _registerLookups();
    } finally {
      loading = false;
      notifyListeners();
    }
    // Quietly refresh catalogues so updates and suggestions show up.
    for (final s in sources) {
      await _fetchIndex(s);
    }
    notifyListeners();
  }

  /// Gunzip + parse off the UI thread (a pack is a few MB of JSON).
  static Future<DataPack> _parse(List<int> gz) => compute(_decodePack, gz);

  /// Install pack bytes from any origin. Verifies the checksum when known and
  /// that the file really is a Revline pack before replacing anything.
  Future<PackMeta> installBytes(List<int> bytes, {String? expectedSha256}) async {
    if (expectedSha256 != null && expectedSha256.isNotEmpty) {
      final got = sha256Hex(bytes);
      if (got.toLowerCase() != expectedSha256.toLowerCase()) {
        throw PackFormatException('Checksum mismatch — the download is corrupt or was changed.');
      }
    }
    final DataPack pack;
    try {
      pack = await _parse(bytes);
    } on PackFormatException {
      rethrow;
    } catch (_) {
      throw PackFormatException('This file is not a Revline data pack.');
    }
    final dir = await packsDir();
    final path = '$dir/revline-${pack.meta.id}.pack';
    await writeFileBytes(path, bytes);
    installed[pack.meta.id] = InstalledPack(pack.meta, path, bytes.length, pack);
    _registerLookups();
    notifyListeners();
    return pack.meta;
  }

  Future<PackMeta> installFile(String path) async => installBytes(await readFileBytes(path));

  Future<void> remove(String id) async {
    final p = installed.remove(id);
    if (p != null) await deleteFile(p.path);
    _registerLookups();
    notifyListeners();
  }

  static String normaliseSourceUrl(String raw) {
    var u = raw.trim();
    if (!u.contains('://')) u = 'http://$u';
    if (!u.toLowerCase().endsWith('.json')) u = '${u.endsWith('/') ? u : '$u/'}index.json';
    return u;
  }

  Future<PackSource> addSource(String raw) async {
    final url = normaliseSourceUrl(raw);
    final existing = sources.where((s) => s.url == url);
    final s = existing.isNotEmpty ? existing.first : (PackSource(url)..name = '');
    if (existing.isEmpty) sources.add(s);
    await _fetchIndex(s);
    if (s.error != null && existing.isEmpty) {
      sources.remove(s);
      notifyListeners();
      throw PackFormatException(s.error!);
    }
    _saveSources();
    notifyListeners();
    return s;
  }

  void removeSource(PackSource s) {
    sources.remove(s);
    _saveSources();
    notifyListeners();
  }

  Future<void> refreshSources() async {
    for (final s in sources) {
      await _fetchIndex(s);
    }
    notifyListeners();
  }

  void _saveSources() => _prefs.setStringList('packSources', [for (final s in sources) s.url]);

  Future<void> _fetchIndex(PackSource s) async {
    if (!supported) return;
    try {
      final bytes = await httpGetBytes(Uri.parse(s.url));
      final idx = PackIndex.parse(utf8.decode(bytes));
      s
        ..name = idx.name
        ..packs = idx.packs
        ..error = null
        ..checked = DateTime.now();
    } catch (e) {
      s
        ..error = e is PackFormatException ? e.message : 'Could not reach ${Uri.parse(s.url).host}: $e'
        ..checked = DateTime.now();
    }
  }

  /// Download, verify and install [p] from [s], reporting progress.
  Future<PackMeta> download(PackSource s, PackMeta p) async {
    progress[p.id] = null;
    lastError = null;
    notifyListeners();
    try {
      final bytes = await httpGetBytes(s.resolve(p), onProgress: (got, total) {
        final t = total ?? p.size;
        progress[p.id] = t == null || t == 0 ? null : (got / t).clamp(0.0, 1.0);
        notifyListeners();
      });
      return await installBytes(bytes, expectedSha256: p.sha256);
    } catch (e) {
      lastError = '${p.title}: ${e is PackFormatException ? e.message : e}';
      rethrow;
    } finally {
      progress.remove(p.id);
      notifyListeners();
    }
  }
}

DataPack _decodePack(List<int> gz) => DataPack.parse(gunzipToString(gz));
