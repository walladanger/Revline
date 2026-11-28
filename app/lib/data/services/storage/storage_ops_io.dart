import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show protected;
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;

import 'storage_ops.dart';

StorageOps createStorageOps() => IoStorageOps();

/// [StorageOps] on dart:io. Uses only async calls, so a dead network share
/// can stall a future (which callers time out) but never the isolate.
class IoStorageOps implements StorageOps {
  static final _log = RevLog.of('storage');

  @override
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    try {
      return await _probe(dir).timeout(timeout, onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _probe(String dir) async {
    await ensureDir(dir);
    final f = File(p.join(dir, '.revline-write-test'));
    await f.writeAsString('ok', flush: true);
    await f.delete();
    return true;
  }

  @override
  Future<void> move(String from, String to) async {
    final src = File(from);
    final dest = File(to);
    if (await dest.exists()) {
      throw FileSystemException('There is already a file there', to);
    }
    await dest.parent.create(recursive: true);
    try {
      await renameFile(src, to);
      _log.fine(() => 'moved $from → $to');
      return;
    } on FileSystemException {
      // Another volume (EXDEV): copy, check, then delete the original.
    }
    await _copy(src, dest);
    await src.delete();
    _log.fine(() => 'copied $from → $to, deleted the original');
  }

  @override
  Future<void> copy(String from, String to) async {
    final dest = File(to);
    if (await dest.exists()) {
      throw FileSystemException('There is already a file there', to);
    }
    await dest.parent.create(recursive: true);
    await _copy(File(from), dest);
    _log.fine(() => 'copied $from → $to');
  }

  /// Renames [file] to [to]; a hook so tests can act out another volume.
  @protected
  Future<void> renameFile(File file, String to) => file.rename(to);

  /// Copies [file] to [to]; a hook so tests can act out a short copy.
  @protected
  Future<void> copyFile(File file, String to) => file.copy(to);

  Future<void> _copy(File src, File dest) async {
    final size = await src.length();
    try {
      await copyFile(src, dest.path);
      final got = await dest.length();
      if (got != size) {
        throw FileSystemException('Copied $got of $size bytes', dest.path);
      }
    } catch (_) {
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> delete(String path) async {
    await File(path).delete();
    _log.fine(() => 'deleted $path');
  }

  @override
  Future<List<String>> files(String dir) async {
    try {
      final d = Directory(dir);
      if (!await d.exists()) return const [];
      final out = <String>[];
      await for (final e in d.list(followLinks: false)) {
        if (e is File) out.add(e.path);
      }
      return out..sort();
    } catch (e) {
      // Android 11+ may hide files made before a reinstall.
      _log.fine(() => 'could not list $dir: $e');
      return const [];
    }
  }

  @override
  Future<(int bytes, int files)> usage(String dir) async {
    var bytes = 0, count = 0;
    for (final f in await files(dir)) {
      final n = await length(f);
      if (n == null) continue;
      bytes += n;
      count++;
    }
    return (bytes, count);
  }

  @override
  Future<void> ensureDir(String dir) async {
    final d = Directory(dir);
    if (await d.exists()) return;
    await d.create(recursive: true);
    _log.fine(() => 'created $dir');
  }

  @override
  Future<bool> dirExists(String dir) async {
    try {
      return await Directory(dir).exists();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<int?> length(String path) async {
    try {
      final f = File(path);
      return await f.exists() ? await f.length() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> removeIfEmpty(String dir) async {
    try {
      final d = Directory(dir);
      if (!await d.exists() || !await d.list().isEmpty) return;
      await d.delete();
      _log.fine(() => 'removed empty folder $dir');
    } catch (_) {}
  }
}
