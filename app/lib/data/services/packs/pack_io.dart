/// File + network access for data packs. dart:io on mobile/desktop; the web
/// preview gets a stub (packs are not supported there).
library;

export 'pack_io_stub.dart' if (dart.library.io) 'pack_io_io.dart';
