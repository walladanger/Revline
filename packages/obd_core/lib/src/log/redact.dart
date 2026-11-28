import 'rev_log.dart';

/// What a redacted export hides.
enum RedactKind { vin, adapterId, network, paths }

extension RedactKindX on RedactKind {
  String get label => switch (this) {
    RedactKind.vin => 'VIN',
    RedactKind.adapterId => 'Adapter IDs',
    RedactKind.network => 'Network',
    RedactKind.paths => 'Folder paths',
  };

  String get _defaultTag => switch (this) {
    RedactKind.vin => 'VIN',
    RedactKind.adapterId => 'DEV',
    RedactKind.network => 'IP',
    RedactKind.paths => '',
  };
}

/// Collects the values to hide (VIN, adapter IDs, SSIDs, home folder, pairing
/// code) and hands out [RedactPass]es that scrub log text line by line.
/// Pure Dart.
class Redactor {
  static const int _minLength = 4;

  final List<_Note> _notes = [];
  final List<String> _secrets = [];
  final List<String> _homes = [];
  String? _user;

  /// Notes [value] to hide when [kind] is in the pass. [tag] is the token
  /// stem (defaults: VIN, DEV, IP; callers pass MAC, SERIAL or SSID).
  /// Values under 4 characters are ignored.
  void note(RedactKind kind, String value, {String tag = ''}) {
    if (value.length < _minLength) return;
    _notes.add(_Note(kind, value, tag.isEmpty ? kind._defaultTag : tag));
  }

  /// A value that is always replaced with `<SECRET>`, whatever kinds are chosen.
  void noteSecret(String value) {
    if (value.length >= _minLength) _secrets.add(value);
  }

  /// The home folder becomes `<HOME>` and [user] becomes `<USER>` (paths kind).
  void noteHome(String homeDir, {String? user}) {
    if (homeDir.length >= _minLength) {
      _homes
        ..add(homeDir)
        ..add(homeDir.replaceAll('\\', '/'))
        ..add(homeDir.replaceAll('/', '\\'));
    }
    if (user != null && user.length >= 3) _user = user;
  }

  RedactPass pass(Set<RedactKind> kinds) =>
      RedactPass._(kinds, _notes, _secrets, _homes, _user);
}

class _Note {
  _Note(this.kind, this.value, this.stem);
  final RedactKind kind;
  final String value;
  final String stem;
}

class _Rule {
  _Rule(this.re, this.stem, this.key, this.length);
  final RegExp re;
  final String stem;
  final String key;
  final int length;
}

enum _Cont { none, hidden, rx, plain }

/// One redaction run. Keeps state across lines (token numbers, the VIN
/// block), so feed it lines in file order.
class RedactPass {
  RedactPass._(
    this._kinds,
    List<_Note> notes,
    List<String> secrets,
    List<String> homes,
    String? user,
  ) {
    final seen = <String>{};
    for (final n in notes) {
      if (!_kinds.contains(n.kind)) continue;
      final mac = n.stem == 'MAC' ? _macKey(n.value) : null;
      final key =
          mac ??
          (n.stem == 'VIN' ? n.value.toUpperCase() : n.value.toLowerCase());
      if (!seen.add(key)) continue;
      if (mac != null) {
        final b = [for (var i = 0; i < 12; i += 2) mac.substring(i ~/ 2 * 3, i ~/ 2 * 3 + 2)];
        _rules
          ..add(_rule(b.join(':'), n.stem, key, 17))
          ..add(_rule(b.join('-'), n.stem, key, 17))
          ..add(_rule(b.join(), n.stem, key, 12));
        continue;
      }
      _rules.add(_rule(RegExp.escape(n.value), n.stem, key, n.value.length));
      if (n.kind == RedactKind.vin && n.value.length == 17) {
        final bytes = n.value.codeUnits
            .map((c) => c.toRadixString(16).padLeft(2, '0'))
            .toList();
        _rules
          ..add(_rule(bytes.join(' '), n.stem, key, 3 * bytes.length - 1))
          ..add(_rule(bytes.join(), n.stem, key, 2 * bytes.length));
      }
    }
    _rules.sort((a, b) => b.length.compareTo(a.length));
    if (_rules.isNotEmpty) {
      // One alternation, longest first: leftmost match wins, so tokens are
      // numbered in order of first appearance.
      _noted = RegExp(
        _rules.map((r) => '(${r.re.pattern})').join('|'),
        caseSensitive: false,
      );
    }
    _secrets.addAll(
      {for (final s in secrets) s.toLowerCase(): s}.values.toList()
        ..sort((a, b) => b.length.compareTo(a.length)),
    );
    if (_kinds.contains(RedactKind.paths)) {
      final h = {for (final x in homes) x.toLowerCase(): x}.values.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      for (final x in h) {
        _homeRes.add(RegExp(RegExp.escape(x), caseSensitive: false));
      }
      if (user != null) {
        _userRe = RegExp(
          '(?<![A-Za-z0-9_])${RegExp.escape(user)}(?![A-Za-z0-9_])',
          caseSensitive: false,
        );
      }
    }
  }

  /// `AA:BB:CC:DD:EE:FF` for a MAC written with `:`, `-` or no separator.
  static String? _macKey(String v) {
    final m = RegExp(r'^([0-9A-Fa-f]{2})(?:[:-]?([0-9A-Fa-f]{2})){5}$').hasMatch(v)
        ? v.replaceAll(RegExp(r'[:-]'), '').toUpperCase()
        : null;
    if (m == null) return null;
    return [for (var i = 0; i < 12; i += 2) m.substring(i, i + 2)].join(':');
  }

  static String _maskHex(Match m) {
    final n = m[0]!.length;
    return '**' * (n ~/ 2) + (n.isOdd ? '*' : '');
  }

  static _Rule _rule(String source, String stem, String key, int length) =>
      _Rule(RegExp(source, caseSensitive: false), stem, key, length);

  static final RegExp _recordStart = RegExp(
    r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  ',
  );
  static final RegExp _vinOpen = RegExp(r'^TX 09 ?02');
  static const _transports = {'ble', 'classic', 'wifi', 'usb', 'serial'};
  static final RegExp _hexRun = RegExp(
    r'(?<![0-9A-Za-z])[0-9A-Fa-f]{2,}(?![0-9A-Za-z])',
  );
  static final RegExp _vinPattern = RegExp(r'\b[A-HJ-NPR-Z0-9]{17}\b');
  static final RegExp _macPattern = RegExp(
    r'(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f]|[:-][0-9A-Fa-f])',
  );
  static final RegExp _ipv4 = RegExp(
    r'(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(?!\d)',
  );
  static final RegExp _ipv6 = RegExp(
    r'(?<![0-9A-Za-z_:])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?![0-9A-Za-z_:])',
  );
  static final List<RegExp> _otherHomes = [
    RegExp(r'[A-Za-z]:[\\/]Users[\\/][^\\/\s]+', caseSensitive: false),
    RegExp(r'/Users/[^/\\\s]+', caseSensitive: false),
    RegExp(r'/home/[^/\\\s]+'),
  ];

  final Set<RedactKind> _kinds;
  final List<_Rule> _rules = [];
  final List<String> _secrets = [];
  final List<RegExp> _homeRes = [];
  RegExp? _userRe;
  RegExp? _noted;

  final Map<String, Map<String, int>> _tokens = {};
  bool _inVinBlock = false;
  _Cont _cont = _Cont.plain;

  /// Token stem to the number of distinct values replaced so far.
  Map<String, int> get counts => {
    for (final e in _tokens.entries)
      if (e.value.isNotEmpty) e.key: e.value.length,
  };

  /// Redacts [s], which may hold several lines, in order.
  String text(String s) => s.split('\n').map(line).join('\n');

  /// Redacts one line. Call in file order: the VIN block is stateful.
  String line(String line) {
    if (!_recordStart.hasMatch(line) || line.length < RevLog.prefixLength) {
      if (_recordStart.hasMatch(line)) return line; // prefix only
      return _continuation(line);
    }
    final prefix = line.substring(0, RevLog.prefixLength);
    final message = line.substring(RevLog.prefixLength);
    final area = line.substring(28, 36).trim();
    _cont = _Cont.plain;
    if (_kinds.contains(RedactKind.vin)) {
      if (area == 'elm' && message.startsWith('TX ')) {
        _inVinBlock = _vinOpen.hasMatch(message);
      } else if (_inVinBlock && _transports.contains(area)) {
        _cont = _Cont.hidden;
        return '$prefix<hidden: VIN reply>';
      } else if (_inVinBlock && area == 'elm' && message.startsWith('RX')) {
        _cont = _Cont.rx;
      }
    }
    return prefix + _body(message, maskHex: false);
  }

  String _continuation(String line) {
    if (!line.startsWith('  ')) {
      _cont = _Cont.plain;
      return _body(line, maskHex: false);
    }
    return switch (_cont) {
      _Cont.hidden => '  <hidden>',
      _Cont.rx => _body(line, maskHex: true),
      _Cont.none || _Cont.plain => _body(line, maskHex: false),
    };
  }

  String _body(String s, {required bool maskHex}) {
    for (final secret in _secrets) {
      s = s.replaceAll(
        RegExp(RegExp.escape(secret), caseSensitive: false),
        '<SECRET>',
      );
    }
    if (maskHex) s = s.replaceAllMapped(_hexRun, _maskHex);
    final noted = _noted;
    if (noted != null) {
      s = s.replaceAllMapped(noted, (m) {
        for (var i = 0; i < _rules.length; i++) {
          if (m.group(i + 1) != null)
            return _token(_rules[i].stem, _rules[i].key);
        }
        return m[0]!;
      });
    }
    if (_kinds.contains(RedactKind.vin)) {
      s = s.replaceAllMapped(_vinPattern, (m) {
        final v = m[0]!;
        final digits = v.codeUnits.where((c) => c >= 48 && c <= 57).length;
        final hasLetter = RegExp(r'[G-HJ-NPR-Z]').hasMatch(v);
        return digits >= 2 && hasLetter ? _token('VIN', v) : v;
      });
    }
    if (_kinds.contains(RedactKind.adapterId)) {
      s = s.replaceAllMapped(
        _macPattern,
        (m) => _token('MAC', m[0]!.toUpperCase().replaceAll('-', ':')),
      );
    }
    if (_kinds.contains(RedactKind.network)) {
      s = s.replaceAllMapped(_ipv4, (m) => _token('IP', m[0]!));
      s = s.replaceAllMapped(_ipv6, (m) {
        final v = m[0]!;
        final colons = ':'.allMatches(v).length;
        final ok =
            RegExp(r'[0-9A-Fa-f]').hasMatch(v) &&
            (v.contains('::') || colons == 7);
        return ok ? _token('IP', v.toLowerCase()) : v;
      });
    }
    if (_kinds.contains(RedactKind.paths)) {
      for (final re in _homeRes) {
        s = s.replaceAll(re, '<HOME>');
      }
      for (final re in _otherHomes) {
        s = s.replaceAll(re, '<HOME>');
      }
      if (_userRe != null) s = s.replaceAll(_userRe!, '<USER>');
    }
    return s;
  }

  String _token(String stem, String key) {
    final m = _tokens.putIfAbsent(stem, () => {});
    return '<$stem-${m.putIfAbsent(key, () => m.length + 1)}>';
  }
}
