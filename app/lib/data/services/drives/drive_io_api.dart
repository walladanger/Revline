/// Platform-neutral types for drive files.
library;

/// Writes a text file line by line while a drive is recorded.
abstract class LineSink {
  /// Opens [path] for writing (parent folders are created) and returns the path.
  Future<String> open(String path);
  void line(String text);
  Future<String?> close();
}

/// A file in the drives folder.
class DriveFile {
  const DriveFile(this.path, this.name, this.size, this.modified);
  final String path;
  final String name;
  final int size;
  final DateTime modified;

  bool get isSession => name.toLowerCase().endsWith('.revline');
  bool get isCsv => name.toLowerCase().endsWith('.csv');

  /// Changes when the file is rewritten (used to cache summaries).
  String get stamp => '$size:${modified.millisecondsSinceEpoch}';
}
