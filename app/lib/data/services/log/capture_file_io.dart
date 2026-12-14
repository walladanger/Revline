import 'dart:io';

import 'capture_file.dart';

/// Writes [text] to [path], creating the folder.
Future<void> writeCaptureFile(String path, String text) async {
  final f = File(path);
  await f.parent.create(recursive: true);
  await f.writeAsString(text, flush: true);
}

/// Files in [dir] named `<prefix>…<suffix>`, newest first (scan captures:
/// `tp20-scan-` / `.log`; terminal transcripts: `terminal-` / `.txt`).
Future<List<CaptureFile>> listCaptureFiles(String dir, {String prefix = 'tp20-scan-', String suffix = '.log'}) async {
  final d = Directory(dir);
  if (!await d.exists()) return const [];
  final out = <CaptureFile>[];
  await for (final e in d.list(followLinks: false)) {
    if (e is! File) continue;
    final name = e.uri.pathSegments.last;
    if (!name.startsWith(prefix) || !name.endsWith(suffix)) continue;
    final s = await e.stat();
    out.add(CaptureFile(e.path, s.size, s.modified));
  }
  out.sort((a, b) => b.modified.compareTo(a.modified));
  return out;
}

/// Deletes [path] if it exists.
Future<void> deleteCaptureFile(String path) async {
  final f = File(path);
  if (await f.exists()) await f.delete();
}
