// A fake ELM327 on a 29-bit CAN car (ISO 15765-4, protocol 7) whose modules
// speak UDS on normal-fixed addresses: requests to 18 DA <ecu> F1, answers
// from 18 DA F1 <ecu>, functional broadcast on 18 DB 33 F1. That is how a
// CAN-era Honda is addressed (ISO 15765-4; addresses from commaai/opendbc).
// Test-only.
//
// What it does like a real ELM327:
// - `ATCP hh` sets the priority byte, `ATSH xxyyzz` the other three. A
//   4-byte `ATSH wwxxyyzz` answers `?` when [genuineV1] is true, the way the
//   genuine v1.x chip does (HondaDiagnosticSuite field note); v2.x/STN take it.
// - `ATCRA` with no argument clears the receive filter, `ATCRA hhhhhhhh`
//   passes only that id.
// - Headers on print `18 DA F1 xx <PCI> <data>`; multi-frame answers come as
//   ISO-TP first + consecutive frames (the adapter sends flow control itself).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';

/// One UDS module on the fake car.
class Uds29Module {
  Uds29Module(this.ecu, {this.dids = const {}, this.dtcs = const [], this.obd = false, this.functional = true});

  /// Module byte in 18DA<ecu>F1.
  final int ecu;

  /// DID → ASCII value.
  final Map<int, String> dids;

  /// `19 02` records, each [DTC_H, DTC_M, FTB, status].
  final List<List<int>> dtcs;

  /// Answers SAE J1979 Mode 01 (the engine does).
  final bool obd;

  /// Answers functional tester-present on 18DB33F1.
  final bool functional;
}

class Uds29Elm implements ObdTransport {
  Uds29Elm(this.modules, {this.genuineV1 = true});

  final List<Uds29Module> modules;
  final bool genuineV1;

  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  bool _connected = false;
  String _buf = '';

  bool echo = true, spaces = true, headers = false, searched = false;
  int priority = 0x18;
  int header = 0xDB33F1; // lower 24 bits; 11-bit headers keep priority unused
  bool header11 = false;
  int? filter;

  /// Every command received, in order.
  final log = <String>[];

  @override
  TransportKind get kind => TransportKind.usb;
  @override
  String get name => 'Fake ELM327 (CAN 29/500, UDS)';
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> connect() async => _connected = true;
  @override
  Future<void> disconnect() async {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> write(Uint8List data) async {
    _buf += ascii.decode(data);
    while (_buf.contains('\r')) {
      final i = _buf.indexOf('\r');
      final cmd = _buf.substring(0, i).trim();
      _buf = _buf.substring(i + 1);
      if (cmd.isEmpty) continue;
      log.add(cmd);
      final reply = _handle(cmd.toUpperCase().replaceAll(' ', ''));
      final text = '${echo ? '$cmd\r' : ''}$reply\r\r>';
      scheduleMicrotask(() => _in.add(Uint8List.fromList(ascii.encode(text))));
    }
  }

  int get fullHeader => header11 ? header : (priority << 24) | header;

  String _handle(String c) {
    if (c.startsWith('AT')) return _at(c.substring(2));
    if (c.length.isOdd || !RegExp(r'^[0-9A-F]+$').hasMatch(c)) return '?';
    return _request([for (var i = 0; i < c.length; i += 2) int.parse(c.substring(i, i + 2), radix: 16)]);
  }

  String _at(String a) {
    if (a == 'Z' || a == 'WS' || a == 'D') {
      echo = true;
      headers = false;
      spaces = true;
      priority = 0x18;
      header = 0xDB33F1;
      header11 = false;
      filter = null;
      return a == 'D' ? 'OK' : '\rELM327 v1.5';
    }
    if (a == 'E0' || a == 'E1') {
      echo = a == 'E1';
      return 'OK';
    }
    if (a == 'S0' || a == 'S1') {
      spaces = a == 'S1';
      return 'OK';
    }
    if (a == 'H0' || a == 'H1') {
      headers = a == 'H1';
      return 'OK';
    }
    if (a == 'I') return 'ELM327 v1.5';
    if (a == '@1') return '?';
    if (a == 'RV') return '12.4V';
    if (a == 'DPN') return searched ? 'A7' : '0';
    if (a == 'DP') return searched ? 'AUTO, ISO 15765-4 (CAN 29/500)' : 'AUTO';
    if (a.startsWith('CP')) {
      final v = int.tryParse(a.substring(2), radix: 16);
      if (a.length != 4 || v == null) return '?';
      priority = v;
      return 'OK';
    }
    if (a.startsWith('SH')) {
      final arg = a.substring(2);
      final v = int.tryParse(arg, radix: 16);
      if (v == null) return '?';
      switch (arg.length) {
        case 3:
          header = v;
          header11 = true;
        case 6:
          header = v;
          header11 = false;
        case 8:
          if (genuineV1) return '?';
          priority = v >> 24;
          header = v & 0xFFFFFF;
          header11 = false;
        default:
          return '?';
      }
      return 'OK';
    }
    if (a.startsWith('CRA')) {
      final arg = a.substring(3);
      if (arg.isEmpty) {
        filter = null;
        return 'OK';
      }
      final v = int.tryParse(arg, radix: 16);
      if (v == null || (arg.length != 3 && arg.length != 8)) return '?';
      filter = v;
      return 'OK';
    }
    if (a.startsWith('ST')) return '?'; // not an STN chip
    return 'OK'; // L0, AT1, CAF1, FCSH, FCSD, FCSM, AR, SP …
  }

  String _request(List<int> req) {
    final pre = <String>[];
    if (!searched) {
      pre.add('SEARCHING...');
      searched = true;
    }
    if (header11) return [...pre, 'NO DATA'].join('\r'); // 11-bit header on a 29-bit bus: nobody listens
    final h = fullHeader;
    final targets = h == 0x18DB33F1
        ? modules
        : [for (final m in modules) if (h == 0x18DA00F1 | (m.ecu << 8)) m];
    final lines = <String>[];
    for (final m in targets) {
      final id = 0x18DAF100 | m.ecu;
      if (filter != null && filter != id) continue;
      final payload = _answer(m, req, functional: h == 0x18DB33F1);
      if (payload != null) lines.addAll(_frames(id, payload));
    }
    if (lines.isEmpty) return [...pre, 'NO DATA'].join('\r');
    return [...pre, ...lines].join('\r');
  }

  List<int>? _answer(Uds29Module m, List<int> req, {required bool functional}) {
    switch (req[0]) {
      case 0x01:
        if (!m.obd || req.length < 2) return null;
        return switch (req[1]) {
          0x00 => [0x41, 0x00, 0x98, 0x18, 0x00, 0x01],
          0x0C => [0x41, 0x0C, 0x0C, 0x80],
          _ => null,
        };
      case 0x3E:
        if (functional && !m.functional) return null;
        return [0x7E, 0x00];
      case 0x22:
        if (functional || req.length < 3) return null;
        final v = m.dids[(req[1] << 8) | req[2]];
        if (v == null) return [0x7F, 0x22, 0x31];
        return [0x62, req[1], req[2], ...ascii.encode(v)];
      case 0x19:
        if (functional) return null;
        if (req.length < 3 || req[1] != 0x02) return [0x7F, 0x19, 0x12];
        return [0x59, 0x02, 0xFF, for (final d in m.dtcs) ...d];
      default:
        return functional ? null : [0x7F, req[0], 0x11];
    }
  }

  List<String> _frames(int id, List<int> p) {
    final raw = <List<int>>[];
    if (p.length <= 7) {
      raw.add([p.length, ...p]);
    } else {
      raw.add([0x10 | (p.length >> 8), p.length & 0xFF, ...p.take(6)]);
      var seq = 1;
      for (var i = 6; i < p.length; i += 7) {
        raw.add([0x20 | (seq & 0x0F), ...p.sublist(i, i + 7 > p.length ? p.length : i + 7)]);
        seq++;
      }
    }
    final hdr = [id >> 24, (id >> 16) & 0xFF, (id >> 8) & 0xFF, id & 0xFF];
    return [
      for (final f in raw)
        [
          if (headers) ...hdr,
          ...f,
          for (var i = f.length; i < 8; i++) 0x00,
        ].map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(spaces ? ' ' : ''),
    ];
  }
}
