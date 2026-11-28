import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';

import 'log_store.dart';

/// One record in the live ring.
class LogLine {
  const LogLine({
    required this.time,
    required this.level,
    required this.area,
    required this.text,
  });

  final DateTime time;
  final Level level;
  final String area;

  /// The record as written to the file; continuation lines start with two
  /// spaces.
  final String text;
}

/// A `revline-*.log` file in the debug folder.
class LogFileInfo {
  const LogFileInfo({
    required this.path,
    required this.name,
    required this.bytes,
    required this.modified,
    required this.closedCleanly,
    required this.current,
    required this.run,
  });

  final String path, name;
  final int bytes;
  final DateTime modified;

  /// The file's last line is [DebugLog.endMarker].
  final bool closedCleanly;

  /// The file being written now.
  final bool current;

  /// The launch stamp `yyyyMMdd-HHmmss`, plus `a`, `b`… after a same-second
  /// launch. Parts of one run share it.
  final String run;
}

/// The app's debug log: listens to `Logger.root`, keeps the last [ringSize]
/// records for the live viewer and writes one file per launch in the debug
/// folder, rolling over at [rolloverBytes] and keeping the folder under the
/// size cap. Nothing here throws into the code that logs.
class DebugLog extends ChangeNotifier {
  DebugLog({
    DateTime Function()? now,
    LogStore? store,
    this.rolloverBytes = 20 * 1024 * 1024,
  }) : _now = now ?? DateTime.now,
       _store = store ?? createLogStore();

  static final DebugLog instance = DebugLog();

  static const ringSize = 5000, flushLines = 200;
  static const flushEvery = Duration(milliseconds: 250);
  static const capChoicesMb = [25, 50, 100, 250];
  static const endMarker = '— session end —';

  static const int _tailBytes = 64 * 1024;
  static final RegExp _fileName = RegExp(
    r'^revline-(\d{8}-\d{6}[a-z]*)(?:-(\d{1,9}))?\.log$',
  );
  static final RegExp _pausedLine = RegExp(
    r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.\d{3}  [EWIDV]  app {6}paused$',
  );
  static final Logger _app = RevLog.of('app');
  static final Logger _storage = RevLog.of('storage');

  final int rolloverBytes;
  final Redactor redactor = Redactor();
  final DateTime Function() _now;
  final LogStore _store;

  final ListQueue<LogLine> _ring = ListQueue<LogLine>();
  final ListQueue<String> _early = ListQueue<String>(); // before attach
  final StringBuffer _pending = StringBuffer();
  int _pendingLines = 0;

  DebugLevel _level = DebugLevel.basic;
  StreamSubscription<LogRecord>? _sub;
  Timer? _timer;
  Future<void> _ops = Future<void>.value(); // attach, rollover, move, clear
  bool _attached = false, _open = false, _dirty = false, _disposed = false;
  Object? _writeError;
  int _capBytes = 100 * 1024 * 1024;
  String? _dir, _run, _previousRun, _currentPath;
  int _part = 1;
  bool? _previousRunClean;

  /// Where to go on when a log file can't be opened (attach, rollover,
  /// moveTo): the fallback debug folder, or null to stop writing. Called
  /// with the open error.
  Future<String?> Function(Object error)? fallbackDir;

  DebugLevel get level => _level;
  List<LogLine> get recent => List.unmodifiable(_ring);
  String? get currentPath => _currentPath;

  /// null before [attach] and when there was no previous run.
  bool? get previousRunClean => _previousRunClean;

  /// Set when the file can't be written; file writes stop (the ring keeps
  /// every record) until [attach] or [moveTo] succeeds.
  Object? get writeError => _writeError;

  /// Starts listening. Records are kept in memory until [attach].
  void start({DebugLevel level = DebugLevel.basic}) {
    _level = level;
    RevLog.setLevel(level);
    _sub ??= Logger.root.onRecord.listen(_onRecord);
  }

  /// Opens a new file for this launch in [debugDir]: the [header] lines, the
  /// previous-run line, then everything logged since [start].
  Future<void> attach(
    String debugDir, {
    required List<String> header,
    int capBytes = 100 * 1024 * 1024,
  }) => _enqueue(() async {
    _capBytes = capBytes;
    _timer ??= Timer.periodic(flushEvery, (_) => _tick());
    _drain(); // a second attach: the rest goes to the old file
    _open = false;
    var dir = debugDir;
    Object? movedFor;
    (String, String, _LogFile?, bool?)? opened;
    try {
      opened = await _openRun(dir, header);
    } catch (e) {
      final fb = await _askFallback(e);
      if (fb != null) {
        try {
          opened = await _openRun(fb, header);
          dir = fb;
          movedFor = e;
        } catch (_) {}
      }
      if (opened == null) {
        _fail(e); // records stay in the pre-attach buffer for a later attach
        return;
      }
    }
    final (run, path, prev, clean) = opened;
    _early.clear();
    _dir = dir;
    _run = run;
    _part = 1;
    _currentPath = path;
    _previousRun = prev?.run;
    _previousRunClean = clean;
    _attached = _open = true;
    _writeError = null;
    if (movedFor != null) _movedWarning(dir, movedFor);
    if (clean == false) {
      _app.warning(
        'previous run ended without closing '
        '(crash, or the system closed the app)',
      );
    }
    await _enforceCap();
    _drain();
    _notify();
  });

  /// Moves the current file into [newDebugDir] and goes on writing there.
  /// The rest of the folder is moved by the caller.
  Future<void> moveTo(String newDebugDir) => _enqueue(() async {
    final from = _currentPath;
    if (from == null) return;
    final to = _join(newDebugDir, _baseName(from));
    _drain();
    _open = false;
    var at = from, moved = false;
    try {
      try {
        await _store.close();
      } catch (_) {}
      if (to != from) await _store.move(from, to);
      at = to;
      await _store.open(to);
      moved = true;
    } catch (e) {
      // Go on in whichever place the file is now, else in the fallback.
      final where = await _reopen(at, e);
      if (where == null) return;
      if (where == at) {
        _storage.warning('debug log could not move to $newDebugDir', e);
      }
      at = where;
    }
    if (at == to) _dir = newDebugDir;
    _currentPath = at;
    _open = true;
    if (moved && _writeError != null) {
      _writeError = null;
      _notify();
    }
    _drain();
  });

  void setLevel(DebugLevel l) {
    _level = l;
    RevLog.setLevel(l);
    _app.info('log level → ${l.label}');
    _notify();
  }

  /// Takes effect at the next launch or rollover.
  void setCap(int bytes) => _capBytes = bytes;

  /// Writes what is buffered and waits for a rollover or move in progress.
  Future<void> flush() async {
    _drain();
    await _ops;
    _drain();
  }

  /// The log files in the debug folder, newest first.
  Future<List<LogFileInfo>> files() async {
    await flush();
    final dir = _dir;
    if (dir == null) return const [];
    try {
      return [
        for (final f in (await _list(dir)).reversed)
          LogFileInfo(
            path: f.path,
            name: f.name,
            bytes: _sizeOf(f),
            modified: f.modified,
            closedCleanly: await _closedCleanly(f.path),
            current: f.name == _currentName,
            run: f.run,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Deletes every log file except the current one.
  Future<void> clear() => _enqueue(() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      var n = 0;
      for (final f in await _list(dir)) {
        if (f.name != _currentName && await _delete(f)) n++;
      }
      _storage.fine('cleared $n debug log files');
    } catch (_) {}
  });

  /// Writes [endMarker] at once (on detach / exit) so the next launch knows
  /// this run closed cleanly.
  Future<void> markEnded() async {
    if (!_open && _writeError == null) await _ops; // a part is opening
    _drain();
    if (!_open || _writeError != null) return;
    try {
      _store.append('$endMarker\n');
    } catch (e) {
      _fail(e);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sub?.cancel();
    _sub = null;
    _timer?.cancel();
    _timer = null;
    _drain();
    _ops = _ops
        .then((_) => _store.close())
        .then((_) {}, onError: (Object _) {});
    super.dispose();
  }

  // ── records ──

  void _onRecord(LogRecord r) {
    try {
      final line = _line(r);
      _remember(line);
      if (!_attached) {
        _early.add(line.text);
        if (_early.length > ringSize) _early.removeFirst();
        return;
      }
      _pending.write('${line.text}\n');
      if (++_pendingLines >= flushLines || r.level >= Level.WARNING) _drain();
    } catch (_) {
      // Never throw into the code that logged.
    }
  }

  void _remember(LogLine line) {
    _ring.add(line);
    if (_ring.length > ringSize) _ring.removeFirst();
    _dirty = true;
  }

  void _tick() {
    _drain();
    if (_dirty) {
      _dirty = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Hands what is pending to the store, holds it while a part or folder is
  /// opening, drops it after a write error.
  void _drain() {
    if (_pendingLines == 0 || (!_open && _writeError == null)) return;
    final text = _pending.toString();
    _pending.clear();
    _pendingLines = 0;
    if (_writeError != null) return;
    try {
      _store.append(text);
    } catch (e) {
      _fail(e);
      return;
    }
    if (_store.length >= rolloverBytes) {
      _open = false;
      _enqueue(_rollover);
    }
  }

  /// The first failure: one WARNING to the ring only, then drop file writes.
  void _fail(Object e) {
    if (_writeError != null) return;
    _writeError = e;
    _pending.clear();
    _pendingLines = 0;
    _remember(
      _line(
        LogRecord(
          Level.WARNING,
          'debug log write failed: ${_safe(e)}',
          'revline.storage',
        ),
      ),
    );
    // Not inline: this can run inside Logger's synchronous dispatch, where a
    // listener that logs would throw.
    scheduleMicrotask(_notify);
  }

  static LogLine _line(LogRecord r) {
    try {
      return LogLine(
        time: r.time,
        level: r.level,
        area: RevLog.areaOf(r),
        text: RevLog.format(_capped(r)),
      );
    } catch (e) {
      final why = _cap(_safe(e).replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' '));
      return LogLine(
        time: r.time,
        level: Level.SEVERE,
        area: 'app',
        text: '${_clock(r.time)}  E  app      (unformattable record: $why)',
      );
    }
  }

  /// [RevLog.format] caps only the message; error text and stack get the
  /// same cap here.
  static LogRecord _capped(LogRecord r) {
    final e = r.error, st = r.stackTrace;
    if (e == null && st == null) return r;
    return _CappedRecord(
      r,
      e == null ? null : _cap('$e'),
      st == null ? null : StackTrace.fromString(_cap('$st')),
    );
  }

  static String _cap(String s) => s.length <= RevLog.maxMessage
      ? s
      : '${s.substring(0, RevLog.maxMessage)}'
            '… (+${s.length - RevLog.maxMessage} chars)';

  static String _safe(Object? o) {
    try {
      return '$o';
    } catch (_) {
      return 'a ${o.runtimeType}';
    }
  }

  // ── files ──

  Future<T> _enqueue<T>(Future<T> Function() op) {
    final done = _ops.then((_) => op());
    _ops = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  /// Names this launch, reads how the previous run ended, opens the file
  /// and writes the header and the pre-attach buffer.
  Future<(String, String, _LogFile?, bool?)> _openRun(
    String dir,
    List<String> header,
  ) async {
    await _store.close();
    final files = await _list(dir);
    final run = _freeRun(_stamp(_now()), {for (final f in files) f.run});
    final prev = _previousOf(files, run);
    final end = prev == null ? null : await _readEnd(prev);
    final path = _join(dir, _name(run, 1));
    await _store.open(path);
    final out = StringBuffer();
    for (final h in header) {
      out.write('# ${h.replaceAll('\n', ' ')}\n');
    }
    out.write('# previous run: ${_previousLine(end)}\n');
    for (final t in _early) {
      out.write('$t\n');
    }
    _store.append(out.toString());
    return (run, path, prev, end?.$1);
  }

  Future<void> _rollover() async {
    final dir = _dir, run = _run;
    if (dir == null || run == null) return;
    var path = _join(dir, _name(run, _part + 1));
    try {
      await _store.close();
    } catch (_) {}
    try {
      await _store.open(path);
    } catch (e) {
      final moved = await _openInFallback(_name(run, _part + 1), e);
      if (moved == null) {
        _fail(e);
        return;
      }
      path = moved;
    }
    _part++;
    _currentPath = path;
    _open = true;
    _storage.fine('debug log continues in ${_baseName(path)}');
    await _enforceCap();
    _drain();
  }

  /// After a failed move: back to [path] if it opens, else on in the
  /// fallback, else stop writing. Returns where the file is open.
  Future<String?> _reopen(String path, Object error) async {
    try {
      await _store.open(path);
      return path;
    } catch (_) {
      final moved = await _openInFallback(_baseName(path), error);
      if (moved == null) _fail(error);
      return moved;
    }
  }

  /// Opens [name] in the [fallbackDir] folder after [error] and makes that
  /// the debug folder; null when there is none or it won't open either.
  Future<String?> _openInFallback(String name, Object error) async {
    final dir = await _askFallback(error);
    if (dir == null) return null;
    final path = _join(dir, name);
    try {
      await _store.open(path);
    } catch (_) {
      return null;
    }
    _dir = dir;
    _movedWarning(dir, error);
    return path;
  }

  Future<String?> _askFallback(Object error) async {
    try {
      return await fallbackDir?.call(error);
    } catch (_) {
      return null;
    }
  }

  void _movedWarning(String dir, Object error) =>
      _storage.warning('debug log moved to fallback $dir: ${_safe(error)}');

  /// Oldest files first, never the current or previous run; then, if this
  /// run alone is still over the cap, its oldest parts except the active one.
  Future<void> _enforceCap() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      final files = await _list(dir);
      final current = _currentName;
      var total = files.fold<int>(0, (s, f) => s + _sizeOf(f));
      final victims = [
        ...files.where((f) => f.run != _run && f.run != _previousRun),
        ...files.where((f) => f.run == _run && f.name != current),
      ];
      for (final f in victims) {
        if (total <= _capBytes) break;
        if (await _delete(f)) total -= f.bytes;
      }
    } catch (_) {}
  }

  Future<bool> _delete(_LogFile f) async {
    try {
      await _store.delete(f.path);
      _storage.fine('deleted debug log ${f.name}');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// `revline-*.log` files in [dir], oldest first (by run, then part).
  Future<List<_LogFile>> _list(String dir) async {
    final out = <_LogFile>[];
    for (final (path, bytes, modified) in await _store.list(dir)) {
      final name = _baseName(path);
      final m = _fileName.firstMatch(name);
      if (m == null) continue;
      out.add(
        _LogFile(path, name, m[1]!, int.parse(m[2] ?? '1'), bytes, modified),
      );
    }
    return out..sort(_LogFile.compare);
  }

  /// The last part of the newest run older than [run].
  static _LogFile? _previousOf(List<_LogFile> oldestFirst, String run) =>
      oldestFirst.lastWhereOrNull((f) => f.run.compareTo(run) < 0);

  /// Whether [f] ended with the marker, and else the time of its last
  /// `app paused` record.
  Future<(bool, String?)> _readEnd(_LogFile f) async {
    final String text;
    try {
      text = await _store.tail(f.path, _tailBytes);
    } catch (_) {
      return (false, null);
    }
    if (_endsClean(text)) return (true, null);
    final lines = text.split('\n');
    if (f.bytes > _tailBytes) lines.removeAt(0); // cut mid-line
    for (final l in lines.reversed) {
      final m = _pausedLine.firstMatch(l.trimRight());
      if (m != null) return (false, m[1]);
    }
    return (false, null);
  }

  Future<bool> _closedCleanly(String path) async {
    try {
      return _endsClean(await _store.tail(path, 256));
    } catch (_) {
      return false;
    }
  }

  static bool _endsClean(String text) {
    final lines = text.split('\n').map((l) => l.trimRight());
    return lines.lastWhereOrNull((l) => l.isNotEmpty) == endMarker;
  }

  static String _previousLine((bool, String?)? end) => switch (end) {
    null => 'none',
    (true, _) => 'closed cleanly',
    (false, final String paused) =>
      'ended without closing (last paused $paused)',
    _ => 'ended without closing',
  };

  String? get _currentName =>
      _currentPath == null ? null : _baseName(_currentPath!);

  /// The open file's size comes from the store (the listing can lag).
  int _sizeOf(_LogFile f) =>
      _open && f.name == _currentName ? _store.length : f.bytes;

  /// [stamp], or with `a`, `b`… (then `za`…) when that run exists.
  static String _freeRun(String stamp, Set<String> taken) {
    var run = stamp;
    for (var n = 0; taken.contains(run); n++) {
      run = '$stamp${'z' * (n ~/ 26)}${String.fromCharCode(0x61 + n % 26)}';
    }
    return run;
  }

  static String _name(String run, int part) =>
      part == 1 ? 'revline-$run.log' : 'revline-$run-$part.log';

  static String _join(String dir, String name) => dir.endsWith(logPathSeparator)
      ? '$dir$name'
      : '$dir$logPathSeparator$name';

  static String _baseName(String path) =>
      path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _stamp(DateTime t) {
    final d = t.toLocal();
    return '${d.year.toString().padLeft(4, '0')}${_two(d.month)}${_two(d.day)}'
        '-${_two(d.hour)}${_two(d.minute)}${_two(d.second)}';
  }

  static String _clock(DateTime t) {
    final d = t.toLocal();
    return '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-'
        '${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}.'
        '${d.millisecond.toString().padLeft(3, '0')}';
  }
}

class _LogFile {
  _LogFile(
    this.path,
    this.name,
    this.run,
    this.part,
    this.bytes,
    this.modified,
  );

  final String path, name, run;
  final int part, bytes;
  final DateTime modified;

  static int compare(_LogFile a, _LogFile b) {
    final byRun = a.run.compareTo(b.run);
    return byRun != 0 ? byRun : a.part.compareTo(b.part);
  }
}

/// [r] with its error and stack trace replaced by capped text. Keeps the
/// original time.
class _CappedRecord extends LogRecord {
  _CappedRecord(this._of, String? error, StackTrace? stack)
    : super(
        _of.level,
        _of.message,
        _of.loggerName,
        error,
        stack,
        _of.zone,
        _of.object,
      );

  final LogRecord _of;

  @override
  DateTime get time => _of.time;

  @override
  int get sequenceNumber => _of.sequenceNumber;
}

extension<T> on Iterable<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    T? out;
    for (final e in this) {
      if (test(e)) out = e;
    }
    return out;
  }
}
