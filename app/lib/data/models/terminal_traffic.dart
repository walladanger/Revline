import 'package:obd_core/obd_core.dart';

/// Revline's own live-data requests: Mode 01 PIDs (one, or up to six batched
/// on CAN) and the battery voltage every few seconds.
final _pollRe = RegExp(r'^01[0-9A-F]{2,12}$|^ATRV$');

/// True for a command the live poll sends (not one typed at the terminal).
bool isPollCommand(String cmd) => _pollRe.hasMatch(cmd.toUpperCase().replaceAll(' ', ''));

/// What the console shows. With [showPolling] off, Revline's poll requests are
/// hidden together with their replies and time-outs, so typed commands stand
/// out; typed traffic ([TrafficEntry.manual]) is never hidden, even a typed
/// `010C`. Everything else (bring-up, codes, VIN, info lines, link errors)
/// stays.
List<TrafficEntry> visibleTraffic(Iterable<TrafficEntry> all, {required bool showPolling}) {
  if (showPolling) return all.toList();
  final out = <TrafficEntry>[];
  // Commands are sent one at a time, so a reply follows its own request. A
  // reply at the front of the buffer whose request was already trimmed away
  // counts as polling: with live data running, that's what it almost always is.
  var inPoll = true;
  for (final e in all) {
    // A typed exchange sits between two of Revline's, never inside one, so it
    // leaves [inPoll] alone.
    if (e.manual) {
      out.add(e);
      continue;
    }
    switch (e.dir) {
      case TrafficDir.tx:
        inPoll = isPollCommand(e.text);
        if (!inPoll) out.add(e);
      case TrafficDir.rx:
        if (!inPoll) out.add(e);
      case TrafficDir.error:
        // A poll's time-out is chatter; a dead link is not.
        if (!(inPoll && e.text.startsWith('timeout: '))) out.add(e);
      case TrafficDir.info:
        out.add(e);
    }
  }
  return out;
}

const _elmErrors = [
  'NO DATA',
  'UNABLE TO CONNECT',
  'CAN ERROR',
  'BUS INIT',
  'BUS ERROR',
  'BUS BUSY',
  'STOPPED',
  'BUFFER FULL',
  'FB ERROR',
  'DATA ERROR',
  'ACT ALERT',
  'LV RESET',
  'LP ALERT',
];

/// A short, log-safe description of a terminal reply for the Basic debug log.
///
/// OBD requests never have their bytes written here (a `0902` answer is the
/// VIN, split over frames where redaction can't follow it): only the line
/// count or the adapter's error word. Adapter (AT) replies are shown, cut to
/// 40 characters, except the device strings (`AT@…`), which can hold serials.
/// The full reply is in the log at Verbose, where redaction handles it.
String terminalReplySummary(String cmd, String reply) {
  final body = reply.trim();
  if (body.isEmpty) return 'no reply';
  if (body == '(timeout)') return 'timeout';
  final up = body.toUpperCase();
  final lines = body.split(RegExp(r'[\r\n]+')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.length == 1 && lines.first == '?') return '? (not understood)';
  for (final w in _elmErrors) {
    if (up.contains(w)) return w;
  }
  final c = cmd.toUpperCase().replaceAll(' ', '');
  if (c.startsWith('AT') && !c.startsWith('AT@')) {
    final first = lines.first;
    final text = first.length > 40 ? '${first.substring(0, 40)}…' : first;
    return lines.length == 1 ? text : '$text (+${lines.length - 1} lines)';
  }
  return lines.length == 1 ? '1 line' : '${lines.length} lines';
}

/// Keeps the traffic buffer bounded without losing what was typed: when
/// [list] grows past [max], it is cut back to [keep] entries by dropping the
/// oldest of Revline's own entries first. Typed entries are dropped only when
/// there are more than [keepManual] of them (oldest first).
void trimTraffic(List<TrafficEntry> list, {int max = 600, int keep = 500, int keepManual = 300}) {
  if (list.length <= max) return;
  var drop = list.length - keep;
  final manual = list.where((e) => e.manual).length;
  var manualDrop = manual > keepManual ? manual - keepManual : 0;
  final out = <TrafficEntry>[];
  for (final e in list) {
    if (drop > 0 && (!e.manual || manualDrop > 0)) {
      drop--;
      if (e.manual) manualDrop--;
      continue;
    }
    out.add(e);
  }
  list
    ..clear()
    ..addAll(out);
}
