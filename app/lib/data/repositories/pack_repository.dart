import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/log/debug_log.dart';
import '../services/packs/pack_io.dart';

final _log = RevLog.of('packs');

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
  /// [dir] is where packs are listed and installed (the data folder's packs/);
  /// null = the old `<app support>/packs`.
  PackRepository(this._prefs, {Future<String> Function()? dir}) : _dirFn = dir;

  final SharedPreferences _prefs;
  final Future<String> Function()? _dirFn;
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

  /// The installed pack covering [vin] (any garage car, not only the loaded one).
  InstalledPack? packFor(String? vin) {
    if (vin == null) return null;
    for (final p in installed.values) {
      if (p.meta.coversVin(vin)) return p;
    }
    return null;
  }

  /// The pack's model name for [vin], e.g. "A5 / S5 (8T)"; null if no pack knows it.
  String? modelFor(String? vin) {
    final m = packFor(vin)?.data.modelsForVin(vin) ?? const <String>[];
    return m.isEmpty ? null : m.first;
  }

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

  /// The last VIN seen (kept across disconnects), for car-specific pack data.
  String? get lastVin => _vin ?? _prefs.getString('lastVin');

  void setVin(String? vin) {
    if (vin == _vin) return;
    _vin = vin;
    if (vin != null) _prefs.setString('lastVin', vin);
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
      for (final path in await listPackFiles(await _dirFn?.call())) {
        try {
          final bytes = await readFileBytes(path);
          final pack = await _parse(bytes);
          installed[pack.meta.id] = InstalledPack(pack.meta, path, bytes.length, pack);
        } catch (e) {
          lastError = 'Skipped a damaged pack file: $e';
          _log.warning('skipped a damaged pack file $path: $e');
        }
      }
      _registerLookups();
      _log.info('${installed.length} packs installed'
          '${installed.isEmpty ? '' : ' (${installed.values.map((p) => '${p.meta.id} ${p.meta.version}').join(', ')})'}');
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
        _log.warning('verify: checksum mismatch (${bytes.length} bytes)');
        throw PackFormatException('Checksum mismatch — the download is corrupt or was changed.');
      }
      _log.fine('verify: checksum ok');
    }
    final DataPack pack;
    try {
      pack = await _parse(bytes);
    } on PackFormatException {
      rethrow;
    } catch (_) {
      throw PackFormatException('This file is not a Revline data pack.');
    }
    final dir = await (_dirFn?.call() ?? packsDir());
    final path = '$dir/revline-${pack.meta.id}.pack';
    await writeFileBytes(path, bytes);
    final old = installed[pack.meta.id];
    installed[pack.meta.id] = InstalledPack(pack.meta, path, bytes.length, pack);
    _log.info(old == null
        ? 'install ${pack.meta.id} ${pack.meta.version} (${bytes.length} bytes)'
        : 'update ${pack.meta.id} ${old.meta.version} → ${pack.meta.version}');
    _registerLookups();
    notifyListeners();
    return pack.meta;
  }

  Future<PackMeta> installFile(String path) async => installBytes(await readFileBytes(path));

  /// Turn a share link into a direct download: Google Drive, Dropbox and
  /// GitHub "blob" pages; anything else is used as-is.
  static Uri directPackUrl(String raw) {
    var u = raw.trim();
    if (!u.contains('://')) u = 'https://$u';
    final uri = Uri.parse(u);
    final host = uri.host.toLowerCase();
    if (host == 'drive.google.com') {
      final m = RegExp(r'/file/d/([^/]+)').firstMatch(uri.path);
      final id = m?.group(1) ?? uri.queryParameters['id'];
      if (id != null) return Uri.https('drive.google.com', '/uc', {'export': 'download', 'id': id});
    }
    if (host.endsWith('dropbox.com')) {
      return uri.replace(queryParameters: {...uri.queryParameters, 'dl': '1'});
    }
    if (host == 'github.com') {
      final seg = uri.pathSegments;
      if (seg.length > 4 && seg[2] == 'blob') {
        return Uri.https('raw.githubusercontent.com', '/${seg[0]}/${seg[1]}/${seg.sublist(3).join('/')}');
      }
    }
    return uri;
  }

  /// True when [raw] looks like a single pack file rather than a source folder.
  static bool looksLikePackLink(String raw) {
    final l = raw.trim().toLowerCase();
    final path = l.split('?').first;
    return path.endsWith('.pack') ||
        l.contains('drive.google.com/') ||
        l.contains('dropbox.com/') ||
        (l.contains('github.com/') && l.contains('/blob/'));
  }

  /// Progress of an "Install from link" download (null = unknown size).
  double? linkProgress;
  bool linkBusy = false;

  /// Download one `.pack` from any URL (web server, NAS, Drive, Dropbox …),
  /// check it really is a Revline pack, and install it.
  Future<PackMeta> installFromLink(String raw) async {
    if (!supported) throw PackFormatException('Data packs are not available on this platform.');
    linkBusy = true;
    linkProgress = null;
    lastError = null;
    notifyListeners();
    final url = directPackUrl(raw);
    DebugLog.instance.redactor.note(RedactKind.network, url.host);
    _log.fine('download from link: ${url.host}');
    try {
      final bytes = await httpGetBytes(url, onProgress: (got, total) {
        linkProgress = total == null || total == 0 ? null : (got / total).clamp(0.0, 1.0);
        notifyListeners();
      });
      if (bytes.length > 2 && bytes[0] == 0x3C) {
        // '<' — an HTML page (sign-in, sharing or virus-scan notice), not the file.
        throw PackFormatException('That link opened a web page, not the pack file. Make the file link-shareable, or download it and use Install from file.');
      }
      return await installBytes(bytes);
    } catch (e) {
      lastError = e is PackFormatException ? e.message : 'Download failed: $e';
      _log.warning('install from link failed: $lastError');
      rethrow;
    } finally {
      linkBusy = false;
      notifyListeners();
    }
  }

  Future<void> remove(String id) async {
    final p = installed.remove(id);
    if (p != null) await deleteFile(p.path);
    if (p != null) _log.info('remove ${p.meta.id} ${p.meta.version}');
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
    final host = Uri.parse(s.url).host;
    DebugLog.instance.redactor.note(RedactKind.network, host);
    try {
      final bytes = await httpGetBytes(Uri.parse(s.url));
      final idx = PackIndex.parse(utf8.decode(bytes));
      s
        ..name = idx.name
        ..packs = idx.packs
        ..error = null
        ..checked = DateTime.now();
      _log.fine('source $host: ${idx.packs.length} packs listed');
    } catch (e) {
      _log.info('source $host unreachable: $e');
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
    _log.fine('download ${p.id} ${p.version} from ${Uri.parse(s.url).host}');
    try {
      final bytes = await httpGetBytes(s.resolve(p), onProgress: (got, total) {
        final t = total ?? p.size;
        progress[p.id] = t == null || t == 0 ? null : (got / t).clamp(0.0, 1.0);
        notifyListeners();
      });
      return await installBytes(bytes, expectedSha256: p.sha256);
    } catch (e) {
      lastError = '${p.title}: ${e is PackFormatException ? e.message : e}';
      _log.warning('download ${p.id} failed: $e');
      rethrow;
    } finally {
      progress.remove(p.id);
      notifyListeners();
    }
  }
}

DataPack _decodePack(List<int> gz) => DataPack.parse(gunzipToString(gz));
