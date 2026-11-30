import 'dart:io';

/// Appends lines to a file during a recording without async flush races.
///
/// IOSink.flush() can't be overlapped with writes ("StreamSink is bound to a
/// stream"), so lines are buffered and written synchronously every 25 lines or
/// every second. A crash or a flat battery loses at most that much.
class LineFile {
  RandomAccessFile? _raf;
  final _buf = StringBuffer();
  int _pending = 0;
  final _since = Stopwatch();
  String? path;

  bool get isOpen => _raf != null;

  Future<String> open(String filePath) async {
    final f = File(filePath);
    await f.parent.create(recursive: true);
    _raf = await f.open(mode: FileMode.write);
    path = f.path;
    _since
      ..reset()
      ..start();
    return f.path;
  }

  void add(String line) {
    if (_raf == null) return;
    _buf.writeln(line);
    if (++_pending >= 25 || _since.elapsedMilliseconds >= 1000) _drain();
  }

  void _drain() {
    final raf = _raf;
    if (raf == null || _buf.isEmpty) return;
    try {
      raf.writeStringSync(_buf.toString());
    } catch (_) {
      // Disk full / card removed: keep recording in memory-less mode rather than
      // throwing into the poll loop.
    }
    _buf.clear();
    _pending = 0;
    _since
      ..reset()
      ..start();
  }

  Future<String?> close() async {
    _drain();
    final raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        await raf.flush();
      } finally {
        await raf.close();
      }
    }
    return path;
  }
}
