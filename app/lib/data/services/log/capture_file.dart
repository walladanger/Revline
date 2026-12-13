/// Writing and listing scan capture files; a no-op on the web build.
library;

export 'capture_file_stub.dart' if (dart.library.io) 'capture_file_io.dart';

/// One capture file on disk.
class CaptureFile {
  const CaptureFile(this.path, this.bytes, this.modified);
  final String path;
  final int bytes;
  final DateTime modified;

  String get name => path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
}
