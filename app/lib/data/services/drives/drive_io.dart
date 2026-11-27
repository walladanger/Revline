/// Files for recorded drives (`.revline` sessions and 0.1.x CSV logs).
/// dart:io on mobile/desktop; the web preview gets an in-memory stub.
library;

export 'drive_io_api.dart';
export 'drive_io_stub.dart' if (dart.library.io) 'drive_io_io.dart';
