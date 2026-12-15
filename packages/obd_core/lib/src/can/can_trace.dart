/// Offline analysis of classic CAN data frames in `candump -L` format.
/// This parser never opens a bus or transmits frames.
class CanTraceSummary {
  const CanTraceSummary(this.channels, this.accepted, this.skipped);
  final List<CanTraceChannel> channels;
  final int accepted, skipped;
}

class CanTraceChannel {
  const CanTraceChannel(this.interface, this.id, this.extended, this.count,
      this.changed, this.first, this.last, this.lastData);
  final String interface, id, lastData;
  final bool extended;
  final int count, changed;
  final double first, last;
  double? get meanIntervalMs => count < 2 || last <= first ? null : (last - first) * 1000 / (count - 1);
}

class _Channel {
  _Channel(this.interface, this.id, this.extended, this.first, this.lastData) : last = first;
  final String interface, id;
  final bool extended;
  final double first;
  double last;
  String lastData;
  int count = 1, changed = 0;
}

/// Accepts lines such as `(1700000000.123456) can0 123#112233`.
/// CAN FD, remote and error frames are skipped and counted as unsupported.
CanTraceSummary analyzeCanTrace(String text) {
  if (text.length > 8 * 1024 * 1024) throw const FormatException('Trace exceeds 8 MiB of text.');
  final linePattern = RegExp(r'^\s*\((\d+(?:\.\d+)?)\)\s+(\S+)\s+([0-9A-Fa-f]{3}|[0-9A-Fa-f]{8})#([0-9A-Fa-f]{0,16})\s*$');
  final channels = <String, _Channel>{};
  var accepted = 0, skipped = 0;
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) continue;
    final m = linePattern.firstMatch(line);
    if (m == null) { skipped++; continue; }
    final time = double.tryParse(m[1]!);
    final id = m[3]!.toUpperCase();
    final value = int.parse(id, radix: 16);
    final extended = id.length == 8;
    final data = m[4]!.toUpperCase();
    if (time == null || !time.isFinite || value > (extended ? 0x1FFFFFFF : 0x7FF) || data.length.isOdd) {
      skipped++;
      continue;
    }
    final iface = m[2]!;
    final key = '$iface/$id';
    final previous = channels[key];
    if (previous == null) {
      channels[key] = _Channel(iface, id, extended, time, data);
    } else {
      if (time < previous.last) { skipped++; continue; }
      if (data != previous.lastData) previous.changed++;
      previous.count++;
      previous.last = time;
      previous.lastData = data;
    }
    accepted++;
  }
  final result = [for (final c in channels.values)
    CanTraceChannel(c.interface, c.id, c.extended, c.count, c.changed, c.first, c.last, c.lastData)];
  result.sort((a, b) => b.count.compareTo(a.count));
  return CanTraceSummary(result, accepted, skipped);
}
