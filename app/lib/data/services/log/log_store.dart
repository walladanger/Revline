/// Files for the debug log. dart:io on mobile/desktop; the web preview gets a
/// memory-only stub (the live ring is the whole log there).
library;

export 'log_store_stub.dart' if (dart.library.io) 'log_store_io.dart';

/// Where [DebugLog] writes. Paths are absolute.
abstract class LogStore {
  /// Opens [path] for appending (parent folders are created). Closes any file
  /// that is open.
  Future<void> open(String path);

  /// Size of the open file in bytes (0 when none is open).
  int get length;

  /// Appends [text] to the open file. Synchronous; throws on an IO error.
  void append(String text);

  Future<void> close();

  /// Every file directly inside [dir] (empty when [dir] doesn't exist).
  Future<List<(String path, int bytes, DateTime modified)>> list(String dir);

  /// The last [bytes] bytes of [path] as text (malformed UTF-8 replaced).
  Future<String> tail(String path, int bytes);

  Future<void> delete(String path);

  /// Renames [from] to [to], else copies and deletes (another volume).
  Future<void> move(String from, String to);
}
