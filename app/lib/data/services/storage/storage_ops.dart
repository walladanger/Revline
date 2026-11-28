/// File operations behind `DataFolder`. dart:io on mobile and desktop; the web
/// preview gets no-ops (it has no folder).
library;

export 'storage_ops_stub.dart' if (dart.library.io) 'storage_ops_io.dart';

/// What `DataFolder` needs from the file system, so tests can inject faults.
/// Implementations never block the caller for long and log each file moved,
/// created or deleted at FINE (`storage`).
abstract class StorageOps {
  /// Creates [dir] if needed, then writes and deletes `.revline-write-test`.
  /// False on any error, or when it takes longer than [timeout].
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  });

  /// Renames [from] to [to]; across volumes copies, checks the size, then
  /// deletes the original. Throws if [to] exists or the move fails, leaving
  /// [from] where it was.
  Future<void> move(String from, String to);

  /// Copies [from] to [to] and checks the size. Throws if [to] exists or the
  /// copy fails; a partial copy is removed.
  Future<void> copy(String from, String to);

  /// Deletes the file at [path]. Throws when that fails.
  Future<void> delete(String path);

  /// Files directly inside [dir], sorted. A missing or unlistable folder
  /// counts as empty.
  Future<List<String>> files(String dir);

  /// Total bytes and number of files directly inside [dir]; (0, 0) when it
  /// can't be read.
  Future<(int bytes, int files)> usage(String dir);

  /// Creates [dir] and its parents.
  Future<void> ensureDir(String dir);

  /// Whether [dir] exists, without creating anything. False on any error.
  Future<bool> dirExists(String dir);

  /// Size of the file at [path]; null when there is no such file.
  Future<int?> length(String path);

  /// Deletes [dir] if it exists and is empty. Never throws.
  Future<void> removeIfEmpty(String dir);
}
