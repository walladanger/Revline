import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'log_store.dart';

LogStore createLogStore() => _FileLogStore();

String get logPathSeparator => Platform.pathSeparator;

/// Calls [onError] for errors that reach this isolate's top level.
void listenIsolateErrors(void Function(Object error, StackTrace? st) onError) {
  final port = RawReceivePort((Object? message) {
    // The VM sends [error.toString(), stackTrace.toString()].
    if (message is! List || message.length != 2) return;
    final st = message[1];
    onError(
      message[0] ?? 'unknown isolate error',
      st is String ? StackTrace.fromString(st) : null,
    );
  })..keepIsolateAlive = false;
  Isolate.current.addErrorListener(port.sendPort);
}

/// Appends with synchronous writes, like `LineFile`: no IOSink flush races,
/// and a line is with the OS as soon as [append] returns.
class _FileLogStore implements LogStore {
  RandomAccessFile? _raf;
  int _length = 0;

  @override
  Future<void> open(String path) async {
    await close();
    final f = File(path);
    await f.parent.create(recursive: true);
    final raf = await f.open(mode: FileMode.append);
    _length = await raf.length();
    _raf = raf;
  }

  @override
  int get length => _raf == null ? 0 : _length;

  @override
  void append(String text) {
    final raf = _raf;
    if (raf == null) throw const FileSystemException('No debug log is open');
    final bytes = utf8.encode(text);
    raf.writeFromSync(bytes);
    _length += bytes.length;
  }

  @override
  Future<void> close() async {
    final raf = _raf;
    _raf = null;
    if (raf == null) return;
    try {
      await raf.flush();
    } finally {
      await raf.close();
    }
  }

  @override
  Future<List<(String, int, DateTime)>> list(String dir) async {
    final d = Directory(dir);
    if (!await d.exists()) return const [];
    final out = <(String, int, DateTime)>[];
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      try {
        final st = await e.stat();
        out.add((e.path, st.size, st.modified));
      } catch (_) {
        // Deleted between list and stat.
      }
    }
    return out;
  }

  @override
  Future<String> tail(String path, int bytes) async {
    final raf = await File(path).open();
    try {
      final len = await raf.length();
      final start = len > bytes ? len - bytes : 0;
      await raf.setPosition(start);
      final data = await raf.read(len - start);
      return utf8.decode(data, allowMalformed: true);
    } finally {
      await raf.close();
    }
  }

  @override
  Future<void> delete(String path) => File(path).delete();

  @override
  Future<void> move(String from, String to) async {
    final src = File(from);
    await File(to).parent.create(recursive: true);
    try {
      await src.rename(to);
      return;
    } on FileSystemException {
      // Another volume: copy, check, delete.
    }
    final copy = await src.copy(to);
    if (await copy.length() != await src.length()) {
      await copy.delete();
      throw FileSystemException('Copy is incomplete', to);
    }
    await src.delete();
  }
}
