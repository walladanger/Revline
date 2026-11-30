import 'drive_io_api.dart';

/// Web preview: no files. Recording keeps the session in memory only.
bool get drivesSupported => false;

bool get isDesktopPlatform => false;

String get pathSeparator => '/';

Future<String> defaultDrivesDir() async => '(memory)';

Future<bool> dirExists(String path) async => false;

Future<void> ensureDir(String path) async {}

Future<List<DriveFile>> listDriveFiles(String dir) async => const [];

Future<String> readText(String path) async => throw UnsupportedError('Files need the installed app.');

Future<void> writeText(String path, String text) async => throw UnsupportedError('Files need the installed app.');

Future<String> importIntoDir(String source, String dir) async => throw UnsupportedError('Files need the installed app.');

Future<String> writeTemp(String name, String text) async => throw UnsupportedError('Files need the installed app.');

Future<void> revealInFolder(String path) async {}

Future<void> openFolder(String dir) async {}

class _MemLineSink implements LineSink {
  final lines = <String>[];
  @override
  Future<String> open(String path) async {
    lines.clear();
    return '(memory) $path';
  }

  @override
  void line(String text) => lines.add(text);

  @override
  Future<String?> close() async => null;
}

LineSink createLineSink() => _MemLineSink();

Future<void> copyFileTo(String from, String to) async => throw UnsupportedError('Files need the installed app.');

Future<List<String>> readTailLines(String path, int maxLines) async => const [];

