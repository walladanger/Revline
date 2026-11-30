import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../platform/line_file_io.dart';
import 'drive_io_api.dart';

bool get drivesSupported => true;

/// Windows, macOS and Linux: the drive library sits beside the viewer.
bool get isDesktopPlatform => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

String get pathSeparator => Platform.pathSeparator;

/// `<Documents>/Revline/drives` — on the phone this is Revline's own documents
/// folder; on a PC it is the user's Documents folder.
Future<String> defaultDrivesDir() async {
  final base = await getApplicationDocumentsDirectory();
  final sep = Platform.pathSeparator;
  return '${base.path}${sep}Revline${sep}drives';
}

Future<bool> dirExists(String path) => Directory(path).exists();

Future<void> ensureDir(String path) => Directory(path).create(recursive: true);

/// `.revline` and `.csv` files directly inside [dir], newest first.
Future<List<DriveFile>> listDriveFiles(String dir) async {
  final d = Directory(dir);
  if (!await d.exists()) return const [];
  final out = <DriveFile>[];
  await for (final e in d.list(followLinks: false)) {
    if (e is! File) continue;
    final name = _baseName(e.path);
    final lower = name.toLowerCase();
    if (!lower.endsWith('.revline') && !lower.endsWith('.csv')) continue;
    try {
      final st = await e.stat();
      out.add(DriveFile(e.path, name, st.size, st.modified));
    } catch (_) {
      // File vanished between list and stat.
    }
  }
  out.sort((a, b) => b.modified.compareTo(a.modified));
  return out;
}

String _baseName(String path) {
  final i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? path : path.substring(i + 1);
}

/// UTF-8, replacing bad bytes (a file cut off mid-character still opens).
Future<String> readText(String path) async =>
    const Utf8Decoder(allowMalformed: true).convert(await File(path).readAsBytes());

Future<void> writeText(String path, String text) async {
  final f = File(path);
  await f.parent.create(recursive: true);
  await f.writeAsString(text, flush: true);
}

/// Copy [source] into [dir] and return where it landed. Already in [dir], or an
/// identical file with that name is there → nothing is copied. A different file
/// with the same name gets "-2", "-3" … added.
Future<String> importIntoDir(String source, String dir) async {
  await ensureDir(dir);
  final src = File(source);
  final name = _baseName(source);
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  final bytes = await src.readAsBytes();
  for (var n = 1;; n++) {
    final candidate = File('$dir${Platform.pathSeparator}${n == 1 ? name : '$stem-$n$ext'}');
    if (_samePath(candidate.absolute.path, src.absolute.path)) return candidate.path;
    if (!await candidate.exists()) {
      await candidate.writeAsBytes(bytes, flush: true);
      return candidate.path;
    }
    if (await candidate.length() == bytes.length && _sameBytes(await candidate.readAsBytes(), bytes)) {
      return candidate.path;
    }
  }
}

bool _samePath(String a, String b) =>
    Platform.isWindows || Platform.isMacOS ? a.toLowerCase() == b.toLowerCase() : a == b;

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A scratch file for sharing (e.g. a CSV made from a drive). Returns its path.
Future<String> writeTemp(String name, String text) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsString(text, flush: true);
  return f.path;
}

/// Open a folder in Explorer / Finder / the Linux file manager.
Future<void> openFolder(String dir) async {
  try {
    if (Platform.isWindows) {
      await Process.run('explorer', [dir]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [dir]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [dir]);
    }
  } catch (_) {}
}

/// Show the file in Explorer / Finder / the Linux file manager.
Future<void> revealInFolder(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {}
}

class _IoLineSink implements LineSink {
  final _file = LineFile();

  @override
  Future<String> open(String path) => _file.open(path);

  @override
  void line(String text) => _file.add(text);

  @override
  Future<String?> close() => _file.close();
}

LineSink createLineSink() => _IoLineSink();

/// Copies [from] to [to] (an export zip to where the user chose to save it).
Future<void> copyFileTo(String from, String to) async {
  await File(from).copy(to);
}

/// Reads up to the last [maxLines] lines of a text file (log viewer).
Future<List<String>> readTailLines(String path, int maxLines) async {
  final f = File(path);
  final len = await f.length();
  const chunk = 2 << 20;
  final start = len > chunk ? len - chunk : 0;
  final bytes = await f.openRead(start).fold<List<int>>(<int>[], (a, b) => a..addAll(b));
  final lines = const LineSplitter().convert(utf8.decode(bytes, allowMalformed: true));
  if (start > 0 && lines.isNotEmpty) lines.removeAt(0); // likely a cut line
  return lines.length > maxLines ? lines.sublist(lines.length - maxLines) : lines;
}

