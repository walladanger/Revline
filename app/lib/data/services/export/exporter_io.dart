import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;
import 'package:revline/data/services/export/exporter_types.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:revline/version.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = RevLog.of('storage');

/// Writes export zips into the `exports` folder. Files are streamed from disk
/// into the zip; no log or drive file is held in memory.
class Exporter {
  Exporter({
    required this._folder,
    required DebugLog log,
    required this._prefs,
    DateTime Function()? now,
  }) : _debug = log,
       _now = now ?? DateTime.now;

  static const keepZips = keepExportZips;

  final DataFolder _folder;
  final DebugLog _debug;
  final SharedPreferences _prefs;
  final DateTime Function() _now;

  /// The chosen log files plus a README. Every line of every file goes through
  /// one redaction pass (in the order given). Each file is cut at the size it
  /// has after a flush, and a last line without its newline is left out, so
  /// the zip never holds half a line while the live log keeps growing.
  Future<ExportResult> exportDebugLogs(
    List<String> logPaths,
    Set<RedactKind> redact, {
    ExportCancel? cancel,
    void Function(double)? progress,
  }) => _run('debug', progress, cancel, (zip, step) async {
    await _debug.flush();
    final tmp = Directory(
      p.join(await _folder.ensure(DataKind.exports), '.tmp'),
    );
    await tmp.create(recursive: true);
    try {
      final pass = _debug.redactor.pass(redact);
      var i = 0;
      for (final path in logPaths) {
        _checkCancel(cancel);
        final name = p.basename(path);
        final out = File(p.join(tmp.path, '${i++}-$name'));
        await _redactTo(File(path), out, pass);
        await zip.addFile(out, name);
        await out.delete();
        step();
      }
      final kinds = RedactKind.values.where(redact.contains);
      zip.addArchiveFile(
        ArchiveFile.string(
          'README.txt',
          [
            'Revline debug logs',
            'App version: $appVersion',
            'Exported: ${_now().toIso8601String()}',
            'Files:',
            for (final path in logPaths) '  ${p.basename(path)}',
            kinds.isEmpty
                ? 'Redacted: nothing (the Link code is always removed)'
                : 'Redacted: ${kinds.map((k) => k.label).join(', ')} '
                      '(the Link code is always removed)',
            '',
          ].join('\n'),
        ),
      );
    } finally {
      await _rmDir(tmp);
    }
    return logPaths.length + 1;
  }, total: logPaths.length);

  /// The chosen folders as they are, `backup.json` and a README. Debug logs
  /// are not redacted.
  Future<ExportResult> exportAll({
    required Set<DataKind> include,
    ExportCancel? cancel,
    void Function(double)? progress,
  }) async {
    const kinds = [
      DataKind.drives,
      DataKind.csv,
      DataKind.debug,
      DataKind.packs,
      DataKind.terminal,
    ];
    final chosen = kinds.where(include.contains).toList();
    if (chosen.contains(DataKind.debug)) await _debug.flush();
    final entries = <(String entry, File file)>[];
    for (final k in chosen) {
      final dir = Directory(_folder.dir(k));
      if (!await dir.exists()) continue;
      final found = <File>[];
      await for (final e in dir.list(followLinks: false)) {
        if (e is File && !p.basename(e.path).startsWith('.')) found.add(e);
      }
      found.sort((a, b) => a.path.compareTo(b.path));
      for (final f in found) {
        entries.add(('${k.folder}/${p.basename(f.path)}', f));
      }
    }
    return _run('all', progress, cancel, (zip, step) async {
      for (final (entry, file) in entries) {
        _checkCancel(cancel);
        await zip.addFile(file, entry);
        step();
      }
      zip.addArchiveFile(
        ArchiveFile.string(
          'backup.json',
          const JsonEncoder.withIndent('  ').convert(backupJson()),
        ),
      );
      zip.addArchiveFile(
        ArchiveFile.string(
          'README.txt',
          [
            'Personal backup — not redacted.',
            'App version: $appVersion',
            'Exported: ${_now().toIso8601String()}',
            'Folders: ${chosen.map((k) => k.folder).join(', ')}',
            'backup.json holds your settings (without tokens or secrets).',
            '',
          ].join('\n'),
        ),
      );
      return entries.length + 2;
    }, total: entries.length);
  }

  /// `backup.json` as a map: every preference except token and secret keys.
  Map<String, Object?> backupJson() => backupJsonFor(_prefs, _now());

  /// Keeps the newest [keepZips] `revline-*.zip` files; never throws.
  Future<void> prune() async {
    try {
      final dir = Directory(_folder.dir(DataKind.exports));
      if (!await dir.exists()) return;
      final zips = <(File, DateTime)>[];
      await for (final e in dir.list(followLinks: false)) {
        final n = p.basename(e.path);
        if (e is File && n.startsWith('revline-') && n.endsWith('.zip')) {
          zips.add((e, await e.lastModified()));
        }
      }
      zips.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (f, _) in zips.skip(keepZips)) {
        try {
          await f.delete();
        } catch (e) {
          _log.warning('could not delete old export ${p.basename(f.path)}: $e');
        }
      }
    } catch (e) {
      _log.warning('could not prune exports: $e');
    }
  }

  Future<ExportResult> _run(
    String kind,
    void Function(double)? progress,
    ExportCancel? cancel,
    Future<int> Function(ZipFileEncoder zip, void Function() step) body, {
    required int total,
  }) async {
    final dir = await _folder.ensure(DataKind.exports);
    final path = _zipPath(dir, kind);
    final zip = ZipFileEncoder();
    var started = false;
    try {
      _checkCancel(cancel);
      progress?.call(0);
      zip.create(path);
      started = true;
      var done = 0;
      final files = await body(zip, () {
        done++;
        progress?.call(total == 0 ? 1 : done / total);
      });
      await zip.close();
      started = false;
      progress?.call(1);
      final bytes = await File(path).length();
      _log.info('exported ${p.basename(path)}: $files files, $bytes bytes');
      await prune();
      return ExportResult(path: path, bytes: bytes, files: files);
    } catch (e) {
      if (started) {
        try {
          await zip.close();
        } catch (_) {}
      }
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      await _rmDir(Directory(p.join(dir, '.tmp')));
      if (e is! StateError || e.message != 'cancelled') {
        _log.warning('export failed ($kind): $e');
      }
      rethrow;
    }
  }

  void _checkCancel(ExportCancel? c) {
    if (c != null && c.cancelled) throw StateError('cancelled');
  }

  String _zipPath(String dir, String kind) {
    final t = _now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${t.year.toString().padLeft(4, '0')}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}';
    var path = p.join(dir, 'revline-$kind-$stamp.zip');
    for (var n = 2; File(path).existsSync(); n++) {
      path = p.join(dir, 'revline-$kind-$stamp-$n.zip');
    }
    return path;
  }

  Future<void> _rmDir(Directory d) async {
    try {
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }

  /// Writes [src] up to its current size to [out], each line through [pass].
  Future<void> _redactTo(File src, File out, RedactPass pass) async {
    final size = (await src.stat()).size;
    final sink = out.openWrite();
    try {
      if (size > 0) {
        var last = 0;
        String? held; // the newest line; written once another follows
        final lines = src
            .openRead(0, size)
            .map((c) {
              if (c.isNotEmpty) last = c.last;
              return c;
            })
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter());
        await for (final l in lines) {
          if (held != null) sink.write('${pass.line(held)}\n');
          held = l;
        }
        if (held != null && last == 10) sink.write('${pass.line(held)}\n');
      }
    } finally {
      await sink.close();
    }
  }
}
