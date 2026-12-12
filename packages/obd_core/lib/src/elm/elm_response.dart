import 'dart:typed_data';

import '../log/rev_log.dart';
import 'protocols.dart';

final _log = RevLog.of('elm');

/// Status/error strings an ELM327 (or STN11xx/clone) can return instead of data.
/// Order matters: longer phrases first so `contains` matches the most specific.
const _elmErrors = <String, ElmErrorKind>{
  'UNABLE TO CONNECT': ElmErrorKind.unableToConnect,
  'BUS INIT: ...ERROR': ElmErrorKind.busInit,
  'BUS INIT:ERROR': ElmErrorKind.busInit,
  'BUS INIT: ERROR': ElmErrorKind.busInit,
  'NO DATA': ElmErrorKind.noData,
  'CAN ERROR': ElmErrorKind.canError,
  'BUS ERROR': ElmErrorKind.busError,
  'BUS BUSY': ElmErrorKind.busBusy,
  'BUFFER FULL': ElmErrorKind.bufferFull,
  'DATA ERROR': ElmErrorKind.dataError,
  'FB ERROR': ElmErrorKind.feedbackError,
  '<RX ERROR': ElmErrorKind.rxError,
  'RX ERROR': ElmErrorKind.rxError,
  'STOPPED': ElmErrorKind.stopped,
  'LV RESET': ElmErrorKind.lowVoltageReset,
  'ACT ALERT': ElmErrorKind.activityAlert,
  'ERR': ElmErrorKind.internal,
};

enum ElmErrorKind {
  noData,
  unableToConnect,
  busInit,
  canError,
  busError,
  busBusy,
  bufferFull,
  dataError,
  feedbackError,
  rxError,
  stopped,
  lowVoltageReset,
  activityAlert,
  unknownCommand,
  internal,
  timeout,
}

class ElmException implements Exception {
  ElmException(this.kind, this.command, [this.raw = '']);
  final ElmErrorKind kind;
  final String command;
  final String raw;

  /// "NO DATA" just means the ECU didn't answer this request (usually an
  /// unsupported PID). It's routine, not a link failure.
  bool get isBenign => kind == ElmErrorKind.noData;

  @override
  String toString() => 'ElmException(${kind.name}, "$command"${raw.isEmpty ? '' : ', "$raw"'})';
}

/// Split raw adapter text into meaningful lines, dropping the echo,
/// "SEARCHING..." banners, "OK"-less noise and NUL bytes some clones emit.
List<String> cleanLines(String raw, {String? echo}) {
  final out = <String>[];
  for (var line in raw.split(RegExp(r'[\r\n]+'))) {
    line = line.replaceAll('\u0000', '').trim();
    if (line.isEmpty) continue;
    final up = line.toUpperCase();
    final compact = up.replaceAll(' ', '');
    if (compact.startsWith('SEARCHING')) continue;
    if (compact == 'BUSINIT:...OK' || compact == 'BUSINIT:OK') continue;
    if (echo != null && compact == echo.toUpperCase().replaceAll(' ', '')) {
      continue;
    }
    out.add(line);
  }
  return out;
}

/// Throws [ElmException] if the lines are an error response. Matches with
/// and without spaces, since some clones squeeze status text after ATS0
/// ("NODATA", "UNABLETOCONNECT").
void throwIfError(List<String> lines, String command) {
  if (lines.isEmpty) return;
  for (final line in lines) {
    final up = line.toUpperCase();
    final compact = up.replaceAll(' ', '');
    if (compact == '?') throw ElmException(ElmErrorKind.unknownCommand, command, line);
    for (final e in _elmErrors.entries) {
      if (up.contains(e.key) || compact.contains(e.key.replaceAll(' ', ''))) {
        // "ERR" alone would match hex like "ERR94"; only treat when it's not hex data.
        if (e.value == ElmErrorKind.internal && _isHex(up.replaceAll(' ', ''))) continue;
        throw ElmException(e.value, command, line);
      }
    }
  }
}

bool _isHex(String s) => s.isNotEmpty && RegExp(r'^[0-9A-F]+$').hasMatch(s);

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String bytesToHex(List<int> bytes, {String sep = ' '}) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(sep);

/// One frame as printed by the adapter (one line).
class ObdFrame {
  ObdFrame(this.ecu, this.data);

  /// Responding module id: "7E8" (CAN 11), "18DAF110" (CAN 29), "10" (K-line / J1850 source).
  final String ecu;

  /// Bytes after the header. For CAN this still includes the ISO-TP PCI byte.
  final Uint8List data;

  @override
  String toString() => 'ObdFrame($ecu: ${bytesToHex(data)})';
}

/// A complete, reassembled diagnostic message from one ECU.
class ObdMessage {
  ObdMessage(this.ecu, this.data);
  final String ecu;
  final Uint8List data;

  @override
  String toString() => 'ObdMessage($ecu: ${bytesToHex(data)})';
}

/// Parse adapter lines into complete messages.
///
/// Handles headers on/off, spaces on/off, ISO-TP multi-frame (CAN) and the
/// ELM's own CAN auto-format multi-frame layout ("014" / "0: .." / "1: ..")
/// used when headers are off.
List<ObdMessage> parseMessages(List<String> lines,
    {required ObdProtocol protocol, required bool headers}) {
  if (!headers) return _parseHeaderless(lines, protocol);

  final frames = <ObdFrame>[];
  for (final line in lines) {
    final hex = line.toUpperCase().replaceAll(RegExp(r'\s+'), '');
    if (!_isHex(hex)) continue;
    final f = _parseHeaderedFrame(hex, protocol);
    if (f != null) frames.add(f);
  }
  return protocol.isCan || protocol == ObdProtocol.auto
      ? _reassembleIsoTp(frames)
      : frames.map((f) => ObdMessage(f.ecu, f.data)).toList();
}

ObdFrame? _parseHeaderedFrame(String hex, ObdProtocol protocol) {
  var p = protocol;
  if (p == ObdProtocol.auto) {
    // Best effort guess: an odd-length line means a 3-char 11-bit CAN id.
    p = hex.length.isOdd ? ObdProtocol.can11_500 : ObdProtocol.can29_500;
  }
  if (p.isCan) {
    final headerChars = p.is29Bit ? 8 : 3;
    if (hex.length <= headerChars) return null;
    final body = hex.substring(headerChars);
    if (body.length.isOdd) return null;
    return ObdFrame(hex.substring(0, headerChars), _hexToBytes(body));
  }
  // J1850 / ISO 9141 / KWP: 3 header bytes (priority, target, source) + data + checksum.
  if (hex.length.isOdd) return null;
  final bytes = _hexToBytes(hex);
  if (bytes.length < 5) return null;
  final src = bytes[2].toRadixString(16).padLeft(2, '0').toUpperCase();
  return ObdFrame(src, Uint8List.sublistView(bytes, 3, bytes.length - 1));
}

List<ObdMessage> _reassembleIsoTp(List<ObdFrame> frames) {
  final out = <ObdMessage>[];
  final pending = <String, _IsoTpBuf>{};
  for (final f in frames) {
    if (f.data.isEmpty) continue;
    final pci = f.data[0] >> 4;
    switch (pci) {
      case 0: // single frame
        final len = f.data[0] & 0x0F;
        final end = (1 + len).clamp(1, f.data.length);
        out.add(ObdMessage(f.ecu, Uint8List.fromList(f.data.sublist(1, end))));
      case 1: // first frame
        if (f.data.length < 2) continue;
        final len = ((f.data[0] & 0x0F) << 8) | f.data[1];
        pending[f.ecu] = _IsoTpBuf(len)..bytes.addAll(f.data.sublist(2));
      case 2: // consecutive frame
        final buf = pending[f.ecu];
        if (buf == null) continue;
        // Sequence numbers run 1..F then wrap to 0. A gap, repeat or reorder
        // means a frame was lost; stitching the rest together would hand the
        // caller corrupt data, so the whole message from this ECU is dropped.
        final seq = f.data[0] & 0x0F;
        if (seq != buf.nextSeq) {
          _log.warning('ISO-TP from ${f.ecu}: expected sequence ${buf.nextSeq}, got $seq; '
              'dropping ${buf.length}-byte message');
          pending.remove(f.ecu);
          continue;
        }
        buf.nextSeq = (buf.nextSeq + 1) & 0x0F;
        buf.bytes.addAll(f.data.sublist(1));
        if (buf.bytes.length >= buf.length) {
          out.add(ObdMessage(f.ecu, Uint8List.fromList(buf.bytes.sublist(0, buf.length))));
          pending.remove(f.ecu);
        }
      default: // 3 = flow control, ignore
        break;
    }
  }
  // Emit truncated messages rather than silently dropping them.
  for (final e in pending.entries) {
    out.add(ObdMessage(e.key, Uint8List.fromList(e.value.bytes)));
  }
  return out;
}

class _IsoTpBuf {
  _IsoTpBuf(this.length);
  final int length;
  final bytes = <int>[];

  /// Sequence number the next consecutive frame must carry.
  int nextSeq = 1;
}

List<ObdMessage> _parseHeaderless(List<String> lines, ObdProtocol protocol) {
  final out = <ObdMessage>[];
  List<int>? multi;
  int? multiLen;
  var nextSeg = 0;
  var segBroken = false;
  for (final raw in lines) {
    final line = raw.toUpperCase().trim();
    final seg = RegExp(r'^([0-9A-F]):\s*(.*)$').firstMatch(line);
    if (seg != null) {
      final hex = seg.group(2)!.replaceAll(RegExp(r'\s+'), '');
      if (!_isHex(hex) || hex.length.isOdd) continue;
      // Segment indexes run 0..F and wrap. A gap or repeat means a frame was
      // lost, so the reassembled message would be corrupt: drop it.
      final index = int.parse(seg.group(1)!, radix: 16);
      if (index != nextSeg) {
        if (!segBroken) {
          _log.warning('multi-frame reply: expected segment $nextSeg, got $index; dropping message');
        }
        segBroken = true;
      }
      nextSeg = (index + 1) & 0x0F;
      (multi ??= <int>[]).addAll(_hexToBytes(hex));
      continue;
    }
    final hex = line.replaceAll(RegExp(r'\s+'), '');
    if (!_isHex(hex)) continue;
    if (hex.length == 3 && protocol != ObdProtocol.auto && protocol.isCan ||
        (hex.length == 3 && multi == null)) {
      // CAN auto-format length line, e.g. "014" = 20 bytes follow.
      multiLen = int.parse(hex, radix: 16);
      multi = <int>[];
      nextSeg = 0;
      segBroken = false;
      continue;
    }
    if (hex.length.isOdd) continue;
    out.add(ObdMessage('ECU', _hexToBytes(hex)));
  }
  if (multi != null && multi.isNotEmpty && !segBroken) {
    final data = multiLen != null && multi.length > multiLen ? multi.sublist(0, multiLen) : multi;
    out.add(ObdMessage('ECU', Uint8List.fromList(data)));
  }
  return out;
}
