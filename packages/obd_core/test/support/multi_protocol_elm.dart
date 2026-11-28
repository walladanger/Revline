// A fake ELM327 v1.5 that answers in the wire format of every ELM protocol
// (1-9, A, B, C), so the parser, session and client can be tested on buses
// the demo car does not use. Test-only; the demo car stays CAN 11/500.
//
// What it does like a real ELM327 (ELM327 datasheet, SAE J1979):
// - Automatic search (ATSP0) covers protocols 1-9 only. J1939 (A) and the
//   user CAN protocols (B, C) are never found by the search.
// - A forced K-line protocol prints "BUS INIT: ...OK" on the first request,
//   a wrong forced protocol prints "BUS INIT: ...ERROR" / "UNABLE TO CONNECT".
// - Headers on (ATH1) show the 3 header bytes and the check byte:
//     J1850 PWM : 41 6B <src> <data> <CRC-8 SAE J1850>
//     J1850 VPW : 48 6B <src> <data> <CRC-8 SAE J1850>
//     ISO 9141-2: 48 6B <src> <data> <sum>
//     ISO 14230 : 8L F1 <src> <data> <sum>         (L = data length)
//     CAN 11    : 7E8 <PCI> <data> [padding]
//     CAN 29    : 18 DA F1 <src> <PCI> <data> [padding]
//   Headers off show only the data; CAN multi-frame uses the ELM's own
//   "014" / "0: .." / "1: .." layout.
// - Mode 03/07 on non-CAN: three codes per message, padded with 00 00, no
//   count byte. Mode 0A (permanent) is answered on CAN only.
// - Mode 09 on non-CAN: one message per 4 bytes, "49 <type> <seq> b b b b",
//   the VIN front-padded with 00 to 20 bytes.
// - Several modules answer one request; their lines arrive interleaved.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';

/// ATDP text per protocol, as an ELM327 v1.5 prints it.
const elmProtocolNames = {
  '1': 'SAE J1850 PWM',
  '2': 'SAE J1850 VPW',
  '3': 'ISO 9141-2',
  '4': 'ISO 14230-4 (KWP 5BAUD)',
  '5': 'ISO 14230-4 (KWP FAST)',
  '6': 'ISO 15765-4 (CAN 11/500)',
  '7': 'ISO 15765-4 (CAN 29/500)',
  '8': 'ISO 15765-4 (CAN 11/250)',
  '9': 'ISO 15765-4 (CAN 29/250)',
  'A': 'SAE J1939 (CAN 29/250)',
  'B': 'USER1 (CAN 11/125)',
  'C': 'USER2 (CAN 11/50)',
};

bool isCanCode(String code) => !'12345'.contains(code);
bool is29BitCode(String code) => code == '7' || code == '9' || code == 'A';

/// One control module on the fake car.
class FakeModule {
  FakeModule({
    required this.canId,
    required this.address,
    required this.pids,
    List<String>? stored,
    List<String>? pending,
    List<String>? permanent,
    this.vin,
    this.calId,
    this.ecuName,
    this.freezeDtc,
    this.freeze = const {},
  }) : stored = stored ?? [],
       pending = pending ?? [],
       permanent = permanent ?? [];

  /// 11-bit response id, e.g. 7E8.
  final String canId;

  /// J1850 / K-line source address, also the last byte of the 29-bit id (18 DA F1 xx).
  final int address;

  /// Data PIDs and their raw bytes. 0x01 and the 0x00/0x20/0x40 chain are derived.
  final Map<int, List<int>> pids;
  List<String> stored, pending, permanent;
  final String? vin, calId, ecuName;
  String? freezeDtc;
  final Map<int, List<int>> freeze;

  Set<int> get supported {
    final s = {...pids.keys, 0x01};
    for (var base = 0x20; base <= 0xE0; base += 0x20) {
      if (s.any((p) => p > base)) s.add(base);
    }
    return s;
  }

  List<int>? pidData(int pid) {
    if (pid % 0x20 == 0) {
      if (pid != 0 && !supported.contains(pid)) return null;
      final out = [0, 0, 0, 0];
      for (final p in supported) {
        if (p > pid && p <= pid + 0x20) {
          final i = p - pid - 1;
          out[i ~/ 8] |= 0x80 >> (i % 8);
        }
      }
      return out;
    }
    if (pid == 0x01) return [(stored.isNotEmpty ? 0x80 : 0) | stored.length, 0x07, 0x65, 0x00];
    return pids[pid];
  }
}

class FakeCar {
  FakeCar(this.bus, this.modules);

  /// ELM protocol code the car really uses.
  final String bus;
  final List<FakeModule> modules;
}

List<int> dtcToBytes(String code) {
  final letter = 'PCBU'.indexOf(code[0]);
  return [
    (letter << 6) | (int.parse(code[1]) << 4) | int.parse(code[2], radix: 16),
    int.parse(code.substring(3), radix: 16),
  ];
}

/// CRC-8 SAE J1850 (poly 0x1D, init 0xFF, final xor 0xFF), as sent on J1850 PWM and VPW.
int crcJ1850(List<int> data) {
  var crc = 0xFF;
  for (final b in data) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x1D) & 0xFF : (crc << 1) & 0xFF;
    }
  }
  return crc ^ 0xFF;
}

class MultiProtocolElm implements ObdTransport {
  MultiProtocolElm(this.car, {this.padCan = true, this.ignoreSpacesOn = false});
  final FakeCar car;

  /// Pad CAN frames to 8 bytes (most cars do; some don't).
  final bool padCan;

  /// Behave like clones that always print without spaces, whatever ATS says.
  final bool ignoreSpacesOn;

  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  bool _connected = false;
  String _buf = '';
  String _last = '';

  bool echo = true, spaces = true, headers = false;
  String sp = '0';
  String? active;

  /// Every command received, in order.
  final log = <String>[];

  @override
  TransportKind get kind => TransportKind.usb;
  @override
  String get name => 'Fake ELM327 (${elmProtocolNames[car.bus]})';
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
      var cmd = _buf.substring(0, i).trim();
      _buf = _buf.substring(i + 1);
      // A bare CR repeats the last command, like a real ELM327.
      if (cmd.isEmpty) {
        if (_last.isEmpty) {
          _emit('\r>');
          continue;
        }
        cmd = _last;
      }
      log.add(cmd);
      _last = cmd;
      final reply = _handle(cmd.toUpperCase().replaceAll(' ', ''));
      _emit('${echo ? '$cmd\r' : ''}$reply\r\r>');
    }
  }

  void _emit(String text) => scheduleMicrotask(() => _in.add(Uint8List.fromList(ascii.encode(text))));

  bool get _spaces => spaces && !ignoreSpacesOn;

  String _handle(String c) {
    if (c.startsWith('AT')) return _at(c.substring(2));
    if (c.length.isOdd || !RegExp(r'^[0-9A-F]+$').hasMatch(c)) return '?';
    return _obd(c);
  }

  void _defaults() {
    echo = true;
    headers = false;
    spaces = true;
    sp = '0';
    active = null;
  }

  String _at(String a) {
    if (a == 'Z' || a == 'WS') {
      _defaults();
      return '\rELM327 v1.5';
    }
    if (a == 'D') {
      _defaults();
      return 'OK';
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
    if (a.startsWith('SP') || a.startsWith('TP')) {
      final arg = a.substring(2);
      // ATSPA6 = automatic, try 6 first.
      final p = arg.length == 2 && arg.startsWith('A') ? '0' : arg;
      if (p != '0' && !elmProtocolNames.containsKey(p)) return '?';
      sp = p;
      active = null;
      return 'OK';
    }
    if (a == 'I') return 'ELM327 v1.5';
    if (a == '@1') return 'OBDII to RS232 Interpreter';
    if (a == 'RV') return '12.6V';
    if (a == 'DPN') {
      if (active == null) return sp;
      return sp == '0' ? 'A$active' : active!;
    }
    if (a == 'DP') {
      if (active == null) return sp == '0' ? 'AUTO' : elmProtocolNames[sp]!;
      return sp == '0' ? 'AUTO, ${elmProtocolNames[active]}' : elmProtocolNames[active]!;
    }
    return 'OK'; // L0, AT1, ST.., CAF, SH, CRA, M0, AL, PC ...
  }

  String _obd(String hex) {
    final pre = <String>[];
    if (active == null) {
      if (sp == '0') {
        pre.add('SEARCHING...');
        if (!'123456789'.contains(car.bus)) return [...pre, 'UNABLE TO CONNECT'].join('\r');
        active = car.bus;
      } else if (sp == car.bus) {
        active = sp;
        if ('345'.contains(sp)) pre.add('BUS INIT: ...OK');
      } else {
        return '345'.contains(sp) ? 'BUS INIT: ...ERROR' : 'UNABLE TO CONNECT';
      }
    }
    // A J1939 truck uses PGN requests, not SAE J1979 modes.
    if (active == 'A') return [...pre, 'NO DATA'].join('\r');

    final req = [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
    final perModule = <List<String>>[];
    for (final m in car.modules) {
      final payloads = _answer(m, req);
      if (payloads.isNotEmpty) perModule.add([for (final p in payloads) ..._frames(m, p)]);
    }
    if (perModule.isEmpty) return [...pre, 'NO DATA'].join('\r');
    final lines = <String>[];
    for (var i = 0; perModule.any((l) => i < l.length); i++) {
      for (final l in perModule) {
        if (i < l.length) lines.add(l[i]);
      }
    }
    return [...pre, ...lines].join('\r');
  }

  bool get _can => isCanCode(active!);

  List<List<int>> _answer(FakeModule m, List<int> req) {
    switch (req[0]) {
      case 0x01:
        final out = <int>[0x41];
        for (final pid in req.skip(1)) {
          final d = m.pidData(pid);
          if (d != null) out.addAll([pid, ...d]);
        }
        return out.length > 1 ? [out] : [];
      case 0x02:
        if (req.length < 3) return [];
        if (req[1] == 0x02)
          return m.freezeDtc == null
              ? []
              : [
                  [0x42, 0x02, 0x00, ...dtcToBytes(m.freezeDtc!)],
                ];
        final d = m.freeze[req[1]];
        return d == null
            ? []
            : [
                [0x42, req[1], 0x00, ...d],
              ];
      case 0x03:
        return _codes(0x43, m.stored);
      case 0x07:
        return _codes(0x47, m.pending);
      case 0x0A:
        return _can ? _codes(0x4A, m.permanent) : [];
      case 0x04:
        m.stored = [];
        m.pending = [];
        m.permanent = [];
        m.freezeDtc = null;
        return [
          [0x44],
        ];
      case 0x09:
        if (req.length < 2) return [];
        final String? s = switch (req[1]) {
          0x02 => m.vin,
          0x04 => m.calId?.padRight(16, '\u0000'),
          0x0A => m.ecuName,
          _ => null,
        };
        if (s == null) return [];
        final bytes = latin1.encode(s);
        if (_can)
          return [
            [0x49, req[1], 0x01, ...bytes],
          ];
        final padded = [...List.filled((4 - bytes.length % 4) % 4, 0), ...bytes];
        return [
          for (var i = 0; i < padded.length; i += 4) [0x49, req[1], i ~/ 4 + 1, ...padded.sublist(i, i + 4)],
        ];
      default:
        return [];
    }
  }

  List<List<int>> _codes(int sid, List<String> codes) {
    final raw = [for (final c in codes) ...dtcToBytes(c)];
    if (_can)
      return [
        [sid, codes.length, ...raw],
      ];
    final out = <List<int>>[];
    for (var i = 0; i < raw.length || out.isEmpty; i += 6) {
      final chunk = raw.sublist(i, i + 6 > raw.length ? raw.length : i + 6);
      out.add([sid, ...chunk, ...List.filled(6 - chunk.length, 0)]);
    }
    return out;
  }

  String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(_spaces ? ' ' : '');

  /// Adapter lines for one payload from one module.
  List<String> _frames(FakeModule m, List<int> p) {
    final code = active!;
    if (!_can) {
      final h = switch (code) {
        '1' => [0x41, 0x6B, m.address],
        '2' || '3' => [0x48, 0x6B, m.address],
        _ => [0x80 | p.length, 0xF1, m.address],
      };
      final msg = [...h, ...p];
      final check = code == '1' || code == '2' ? crcJ1850(msg) : msg.fold<int>(0, (a, b) => a + b) & 0xFF;
      return [
        headers ? _hex([...msg, check]) : _hex(p),
      ];
    }
    final id = is29BitCode(code) ? _hex([0x18, 0xDA, 0xF1, m.address]) : m.canId;
    String line(List<int> frame) => '$id${_spaces ? ' ' : ''}${_hex(frame)}';
    List<int> pad(List<int> f) => padCan ? [...f, ...List.filled(8 - f.length, 0x00)] : f;
    if (p.length <= 7)
      return [
        headers ? line(pad([p.length, ...p])) : _hex(p),
      ];
    if (!headers) {
      final out = [p.length.toRadixString(16).padLeft(3, '0').toUpperCase(), '0: ${_hex(p.sublist(0, 6))}'];
      var seq = 1;
      for (var i = 6; i < p.length; i += 7, seq++) {
        out.add(
          '${(seq & 0xF).toRadixString(16).toUpperCase()}: ${_hex(p.sublist(i, i + 7 > p.length ? p.length : i + 7))}',
        );
      }
      return out;
    }
    final frames = [
      line([0x10 | (p.length >> 8), p.length & 0xFF, ...p.sublist(0, 6)]),
    ];
    var seq = 1;
    for (var i = 6; i < p.length; i += 7, seq++) {
      frames.add(line(pad([0x20 | (seq & 0xF), ...p.sublist(i, i + 7 > p.length ? p.length : i + 7)])));
    }
    return frames;
  }
}

/// The standard test car: an engine module with 4 stored codes (so K-line
/// needs two messages and CAN needs multi-frame) and a transmission module
/// with its own PID and code. [transVin] makes the transmission answer 09 02
/// too, as on many GM J1850 VPW and K-line cars (some send only 00 bytes).
/// [transFirst] puts the transmission's lines ahead of the engine's.
FakeCar testCar(String bus, {String? transVin, bool transFirst = false}) {
  final modules = [
    FakeModule(
      canId: '7E8',
      address: 0x10,
      pids: {
        0x04: [0x40],
        0x05: [0x82],
        0x0C: [0x0C, 0xB2],
        0x0D: [0x3C],
        0x0F: [0x41],
        0x10: [0x01, 0xC2],
        0x11: [0x33],
        0x21: [0x00, 0x10],
        0x2F: [0x80],
        0x42: [0x37, 0x78],
        0x46: [0x3C],
      },
      stored: ['P0301', 'P0171', 'P0420', 'U0100'],
      pending: ['P0300'],
      permanent: ['P0420'],
      vin: testVin,
      calId: 'JMB*36761500',
      ecuName: 'ECM\u0000-EngineControl\u0000\u0000',
      freezeDtc: 'P0301',
      freeze: {
        0x0C: [0x0B, 0xB8],
        0x05: [0x80],
      },
    ),
    FakeModule(
      canId: '7E9',
      address: 0x18,
      pids: {
        0x0B: [0x23],
        0x0D: [0x3C],
      },
      stored: ['P0700'],
      vin: transVin,
    ),
  ];
  return FakeCar(bus, transFirst ? modules.reversed.toList() : modules);
}

const testVin = '1HGCM82633A004352';
