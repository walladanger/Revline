import 'package:logging/logging.dart';

/// How much the debug log records. Basic is the default; there is no Off.
enum DebugLevel { basic, detailed, verbose }

extension DebugLevelX on DebugLevel {
  /// The `package:logging` threshold this level maps to.
  Level get level => switch (this) {
    DebugLevel.basic => Level.INFO,
    DebugLevel.detailed => Level.FINE,
    DebugLevel.verbose => Level.ALL,
  };

  String get label => switch (this) {
    DebugLevel.basic => 'Basic',
    DebugLevel.detailed => 'Detailed',
    DebugLevel.verbose => 'Verbose',
  };
}

/// Area loggers and the one-line-per-record text format of the debug log.
///
/// Pure Dart: the file writer and UI live in the app and build on this.
abstract final class RevLog {
  static const List<String> areas = [
    'app',
    'storage',
    'settings',
    'ui',
    'connect',
    'elm',
    'ble',
    'classic',
    'wifi',
    'usb',
    'serial',
    'link',
    'packs',
    'drives',
    'record',
    'care',
    'alarms',
    'service',
    'codes',
    'modules',
    'terminal',
  ];

  /// Length of `yyyy-MM-dd HH:mm:ss.SSS  L  area     ` before the message.
  static const int prefixLength = 37;

  /// Longest message (all lines combined) kept in one record.
  static const int maxMessage = 4000;

  static const String _root = 'revline.';
  static const int _areaWidth = 8;

  static Logger of(String area) {
    assert(areas.contains(area), 'Unknown log area: $area');
    return Logger('$_root$area');
  }

  static void setLevel(DebugLevel l) => Logger.root.level = l.level;

  /// The logger name after `revline.` (the full name for foreign loggers).
  static String areaOf(LogRecord r) => r.loggerName.startsWith(_root)
      ? r.loggerName.substring(_root.length)
      : r.loggerName;

  static String letter(Level l) {
    final v = l.value;
    if (v >= Level.SEVERE.value) return 'E';
    if (v >= Level.WARNING.value) return 'W';
    if (v >= Level.CONFIG.value) return 'I';
    if (v >= Level.FINE.value) return 'D';
    return 'V';
  }

  static final RegExp _control = RegExp(r'[\x00-\x08\x0B-\x1F\x7F]');

  static String _escape(String s) => s.replaceAllMapped(
    _control,
    (m) =>
        '\\x${m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(2, '0')}',
  );

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _stamp(DateTime t) {
    final d = t.toLocal();
    return '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)} '
        '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}.'
        '${d.millisecond.toString().padLeft(3, '0')}';
  }

  /// The full record, possibly several lines joined by `\n`. Continuation,
  /// error and stack lines are indented two spaces; every record stays
  /// self-contained however hostile the message bytes are.
  static String format(LogRecord r) {
    var msg = r.message;
    if (msg.length > maxMessage) {
      msg =
          '${msg.substring(0, maxMessage)}… (+${msg.length - maxMessage} chars)';
    }
    final parts = _escape(
      msg.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
    ).split('\n');
    final prefix =
        '${_stamp(r.time)}  ${letter(r.level)}  '
        '${areaOf(r).padRight(_areaWidth)} ';
    final out = StringBuffer(prefix)..write(parts.first);
    for (final p in parts.skip(1)) {
      out
        ..write('\n  ')
        ..write(p);
    }
    if (r.error != null) {
      out
        ..write('\n  ')
        ..write(_escape('error: ${r.error}').replaceAll('\n', '\n  '));
    }
    if (r.stackTrace != null) {
      for (final s in r.stackTrace.toString().split('\n')) {
        if (s.isEmpty) continue;
        out
          ..write('\n  ')
          ..write(_escape(s));
      }
    }
    return out.toString();
  }
}

/// Raw bytes for a FINEST log line: `41 54 5A 0D |ATZ.|`, at most [max] bytes
/// (then `… +N`). Non-printing bytes show as `.` in the ASCII part.
String hexAscii(List<int> bytes, {int max = 64}) {
  final n = bytes.length < max ? bytes.length : max;
  final hex = StringBuffer();
  final text = StringBuffer();
  for (var i = 0; i < n; i++) {
    final b = bytes[i] & 0xFF;
    if (i > 0) hex.write(' ');
    hex.write(b.toRadixString(16).padLeft(2, '0').toUpperCase());
    text.writeCharCode(b >= 0x20 && b < 0x7F ? b : 0x2E);
  }
  final more = bytes.length > n ? ' … +${bytes.length - n}' : '';
  return '$hex |$text|$more';
}
