import 'dart:io';

/// Deletes [dir]. Windows refuses to delete a file that is still open, and
/// closing a log or exporter file finishes on the event loop after dispose(),
/// so this retries for a short while before giving up.
Future<void> removeTree(Directory dir) async {
  for (var attempt = 0; attempt < 50; attempt++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
  dir.deleteSync(recursive: true);
}
