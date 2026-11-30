import '../demo/tp20_sim.dart';
import '../elm/elm_session.dart';
import 'can_port.dart';

/// Raw CAN through an ELM327 / STN adapter, for VW TP2.0.
///
/// `ATCAF0` turns ISO-TP formatting off, so each command line is one CAN
/// frame with exactly those data bytes (DLC = byte count), sent with the id
/// from `ATSH`; with headers on (`ATH1`, part of Revline's bring-up) every
/// frame received on the `ATCRA` / `ATCF`+`ATCM` filter comes back as one
/// line, `300 A1 0F 8A FF 4A FF` (or `300A10F8AFF4AFF` with spaces off),
/// until the adapter's timeout (`ATST`) passes with nothing new.
///
/// [release] puts formatting, the timeout and the filters back for ISO-TP
/// (the module scan's UDS part and live data).
class ElmCanPort implements CanPort {
  ElmCanPort(this.session, {this.timeoutHex = '19', this.restoreTimeoutHex = '64'});

  final ElmSession session;

  /// `ATST` while in raw mode, in units of 4 ms: 0x19 = 100 ms. Long enough
  /// for a module's first frame (the A5's modules took up to ~45 ms to say
  /// "not supported"), short enough to ACK the last frame in time.
  final String timeoutHex;

  /// `ATST` value to put back (Revline's bring-up sends ATST64).
  final String restoreTimeoutHex;

  bool _raw = false;
  String? _header;
  String? _filter;

  Future<void> _at(String c) async {
    await session.send(c, checkErrors: false, timeout: const Duration(seconds: 2));
  }

  Future<void> _enterRaw() async {
    if (_raw) return;
    await _at('ATCAF0');
    await _at('ATH1');
    await _at('ATST$timeoutHex');
    _raw = true;
    _header = null;
    _filter = null;
  }

  static String _hex3(int id) => id.toRadixString(16).toUpperCase().padLeft(3, '0');

  @override
  Future<List<CanFrame>> exchange(CanFrame frame, {required int listenId, bool listenAny2xx = false}) async {
    if (frame.data.isEmpty || frame.data.length > 8) throw ArgumentError('a CAN frame carries 1–8 bytes');
    await _enterRaw();
    final h = _hex3(frame.id);
    if (h != _header) {
      await _at('ATSH$h');
      _header = h;
    }
    final f = listenAny2xx ? '2XX' : _hex3(listenId);
    if (f != _filter) {
      if (listenAny2xx) {
        // 0x200–0x2FF: every channel-setup answer (works on chips without "X" in ATCRA)
        await _at('ATCF200');
        await _at('ATCM700');
      } else {
        await _at('ATCRA$f');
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
