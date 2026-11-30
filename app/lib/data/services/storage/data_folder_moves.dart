import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';
import 'package:path/path.dart' as p;

import 'storage_ops.dart';

/// What a move of files did.
class MigrationReport {
  const MigrationReport({
    this.moved = 0,
    this.skipped = 0,
    this.failed = const [],
  });

  final int moved, skipped;

  /// Files that stayed where they were.
  final List<String> failed;

  @override
  String toString() =>
      '$moved moved, $skipped skipped, ${failed.length} failed';
}

/// Whether [a] and [b] are the same path (ignoring case on Windows and macOS).
bool samePath(String a, String b) => _key(a) == _key(b);

/// Whether [path] is [parent] or inside it.
bool isInside(String parent, String path) =>
    samePath(parent, path) || p.isWithin(_key(parent), _key(path));

String _key(String path) {
  final n = p.normalize(path);
  return defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS
      ? n.toLowerCase()
      : n;
}

/// The file moves behind `DataFolder`: the 0.1.9 move, taking files back
/// from the fallback, and the two phases of a root change. A job is
/// (file, folder it goes into). Nothing here throws.
class FolderMoves {
  FolderMoves(this._ops);

  final StorageOps _ops;
  static final _log = RevLog.of('storage');

  /// Moves every job; a file that fails stays put and is listed.
  Future<MigrationReport> moveAll(Iterable<(String, String)> jobs) async {
    var moved = 0, skipped = 0;
    final failed = <String>[];
    for (final (from, dir) in jobs) {
      try {
        final to = await target(from, dir);
        if (to == null) {
          skipped++;
        } else {
          await _ops.move(from, to);
          moved++;
        }
      } catch (e) {
        _log.warning("Couldn't move $from: $e");
        failed.add(from);
      }
    }
    return MigrationReport(moved: moved, skipped: skipped, failed: failed);
  }

  /// Copies every job, size-checked, with [onProgress] per file. On the
  /// first failure the copies made so far are deleted and [failed] names
  /// the file; [copied] is then empty.
  Future<({List<(String, String)> copied, int skipped, String? failed})>
  copyAll(
    List<(String, String)> jobs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final copied = <(String, String)>[];
    var skipped = 0;
    onProgress?.call(0, jobs.length);
    for (final (i, (from, dir)) in jobs.indexed) {
      try {
        final to = await target(from, dir);
        if (to == null) {
          skipped++;
        } else {
          await _ops.copy(from, to);
          copied.add((from, to));
        }
      } catch (e) {
        _log.warning("Couldn't copy $from: $e");
        await deleteAll([for (final (_, to) in copied) to]);
        return (
          copied: const <(String, String)>[],
          skipped: skipped,
          failed: from,
        );
      }
      onProgress?.call(i + 1, jobs.length);
    }
    return (copied: copied, skipped: skipped, failed: null);
  }

  /// Where [from] goes in [dir]: its own name, or with " (2)", " (3)" …
  /// added when a different file has it. Null when a file of the same name
  /// and size is already there (taken as already moved).
  Future<String?> target(String from, String dir) async {
    final size = await _ops.length(from);
    final name = p.basename(from);
    for (var n = 1; ; n++) {
      final to = p.join(
        dir,
        n == 1 ? name : '${p.withoutExtension(name)} ($n)${p.extension(name)}',
      );
      final there = await _ops.length(to);
      if (there == null) return to;
      if (there == size) return null;
    }
  }

  /// Deletes each file; one that can't be is left with a warning.
  Future<void> deleteAll(Iterable<String> paths) async {
    for (final path in paths) {
      try {
        await _ops.delete(path);
      } catch (e) {
        _log.warning("Couldn't delete $path: $e");
      }
    }
  }

  /// Removes the empty [subfolders] of [root], then [root] if empty.
  Future<void> removeEmpty(String root, Iterable<String> subfolders) async {
    for (final s in subfolders) {
      await _ops.removeIfEmpty(p.join(root, s));
    }
    await _ops.removeIfEmpty(root);
  }
}
