import 'package:material_ui/material_ui.dart';

import '../../core/tokens.dart';

/// Monospace text for log lines.
TextStyle logTextStyle(RevTokens t, {Color? color}) => TextStyle(
  fontFamily: 'monospace',
  fontSize: 12,
  height: 1.35,
  color: color ?? t.text,
);

/// The colour of a log line by its level letter (E W I D V).
Color logLetterColor(RevTokens t, String letter) => switch (letter) {
  'E' => t.danger,
  'W' => t.warn,
  'I' => t.text,
  'D' => t.muted,
  _ => t.muted.withValues(alpha: 0.75),
};

/// The level letter in a written line: `yyyy-MM-dd HH:mm:ss.SSS  L  area …`.
String letterOfLine(String line) =>
    line.length > 25 && line[23] == ' ' && line[24] == ' ' ? line[25] : 'I';
