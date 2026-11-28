/// Export zips (debug logs, all data). dart:io on mobile and desktop; the web
/// preview has no folder, so its stub refuses to export.
library;

export 'exporter_types.dart';
export 'exporter_stub.dart' if (dart.library.io) 'exporter_io.dart';
