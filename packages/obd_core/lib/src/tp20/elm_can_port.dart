import '../demo/tp20_sim.dart';
import '../elm/elm_session.dart';
import '../log/rev_log.dart';
import 'can_port.dart';
import 'tp20_channel.dart';

final _log = RevLog.of('modules');

/// Raw CAN through an ELM327 / STN adapter, for VW TP2.0.
///
/// `ATCAF0` turns ISO-TP formatting off, so each command line is one CAN
/// frame with exactly those data bytes, sent with the id from `ATSH`; with
/// headers on (`ATH1`) every frame received on the `ATCRA` / `ATCF`+`ATCM`
/// filter comes back as one line, `300 A1 0F 8A FF 4A FF` (or
/// `300A10F8AFF4AFF` with spaces off), until the adapter's timeout (`ATST`)
/// passes with nothing new. Three more settings matter for TP2.0 (ELM327
/// data sheet and application note AN07):
/// * `ATV1`: send the frame's real length. On the ISO 15765 protocols the
///   chip otherwise pads every frame to 8 bytes, and TP2.0 control frames
///   have fixed lengths (setup 7, parameters 6, channel test / ACK 1).
/// * `ATCFC0`: no automatic ISO-TP flow control. The chip sends one after any
///   received frame that looks like an ISO-TP first frame (first nibble 1),
///   whatever `CAF` says, and every TP2.0 "last frame, ACK please" (`1x`)
///   does.
/// * `ATAT0` + a short `ATST`: the chip only hands over the frames once the
///   bus has been quiet for the timeout, and only then can we ACK. The
///   modules wait about 100 ms for that ACK (`A1 0F 8A …`: T1 = 100 ms) and
///   then repeat the frame, which restarts the chip's timer; with a timeout
///   near 100 ms it may never return. Adaptive timing would shorten the wait
///   below a slow module's answer time instead.
///
/// [release] puts formatting, flow control, padding, timing and the filters
/// back for ISO-TP (the module scan's UDS part and live data).
class ElmCanPort implements CanPort {
  ElmCanPort(this.session, {this.timeoutHex = '0C', this.restoreTimeoutHex = '64'});

  final ElmSession session;

  /// `ATST` while in raw mode, in units of 4.096 ms: 0x0C = 49 ms. Longer
  /// than the slowest answer in the owner's traces (43.6 ms), short enough
  /// that our ACK reaches the module inside its 100 ms over USB or a fast
  /// Bluetooth link. A slower answer is fetched with a channel test.
  final String timeoutHex;

  /// `ATST` value to put back (Revline's bring-up sends ATST64).
  final String restoreTimeoutHex;

  /// Commands the adapter refused (`?`) in raw mode, for the scan's notes
  /// and the debug log.
  final rejected = <String>{};

  bool _raw = false;
  String? _header;
  String? _filter;

  Future<bool> _at(String c) async {
    final lines = await session.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
    final ok = !lines.any((l) => l.trim() == '?');
    if (!ok) {
      rejected.add(c);
      _log.warning('adapter refused $c (TP2.0 raw CAN)');
    }
    return ok;
  }

  Future<void> _enterRaw() async {
    if (_raw) return;
    _raw = true;
    _header = null;
    _filter = null;
    if (!await _at('ATCAF0')) {
      throw Tp20Exception(Tp20Error.adapter, 'the adapter has no raw CAN mode (it refused ATCAF0)');
    }
    await _at('ATCFC0');
    await _at('ATV1');
    await _at('ATH1');
    await _at('ATAT0');
    await _at('ATST$timeoutHex');
  }

  static String _hex3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    if (frame.data.isEmpty || frame.data.length > 8) throw ArgumentError('a CAN frame carries 1–8 bytes');
    await _enterRaw();
    final h = _hex3(frame.id);
    if (h != _header) {
      if (!await _at('ATSH$h')) throw Tp20Exception(Tp20Error.adapter, 'the adapter refused ATSH$h');
      _header = h;
    }
    final f = listenAny2xx ? '2XX' : _hex3(listenId);
    if (f != _filter) {
      if (listenAny2xx) {
        // 0x200–0x2FF: every channel-setup answer (works on chips without "X" in ATCRA)
        final ok = await _at('ATCF200') && await _at('ATCM700');
        if (!ok) throw Tp20Exception(Tp20Error.adapter, 'the adapter has no CAN receive filter (ATCF / ATCM)');
      } else {
        if (!await _at('ATCRA$f')) throw Tp20Exception(Tp20Error.adapter, 'the adapter refused ATCRA$f');
      }
      _filter = f;
    }
    final lines = await session.send(tp20Hex(frame.data).replaceAll(' ', ''), checkErrors: false, timeout: const Duration(seconds: 3));
    return parseRawCanLines(lines);
  }

  @override
  Future<void> release() async {
    if (!_raw) return;
    _raw = false;
    _header = null;
    _filter = null;
    await _at('ATCAF1');
    await _at('ATCFC1');
    await _at('ATV0');
    await _at('ATAT1');
    await _at('ATST$restoreTimeoutHex');
    await _at('ATAR');
  }
}

/// Frames from raw-mode ELM327 lines: `ID DATA…` with or without spaces,
/// 11-bit ids. Status words (`NO DATA`, `CAN ERROR`, `OK`, `?` …) are skipped.
List<CanFrame> parseRawCanLines(List<String> lines) {
  final out = <CanFrame>[];
  for (final line in lines) {
    final s = line.replaceAll(' ', '').toUpperCase();
    if (s.length < 5 || (s.length - 3).isOdd || !RegExp(r'^[0-9A-F]+$').hasMatch(s)) continue;
    final id = int.parse(s.substring(0, 3), radix: 16);
    final data = [for (var i = 3; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
    if (data.isEmpty || data.length > 8) continue;
    out.add(CanFrame(id, data));
  }
  return out;
}
