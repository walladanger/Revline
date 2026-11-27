/// Web: no folder, no free-space figure.
Future<int?> desktopFreeBytes(String path) async => null;

/// Parses the Available column of `df -Pk` output, in KiB.
int? parseDfAvailableKb(String output) {
  final lines = output.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 2) return null;
  final cols = lines[1].trim().split(RegExp(r'\s+'));
  if (cols.length < 4) return null;
  return int.tryParse(cols[3]);
}

/// No OS version on web.
String osVersionString() => '';

/// Web has no OS details beyond the name.
String desktopDetail(String osName) => osName;
