// A simulated binary-framed dongle for app tests (same as obd_core's
// test/support/sim_dongle.dart): decodes the frames Revline
// sends, answers SetProtocol / IoControl with status 0, and answers
// SendRequest from [respond]. Replies are framed the same way the real
// dongle frames them (rolling-XOR seed + CRC), so the whole path is covered.
import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';

class SimDongle implements ObdTransport {
  SimDongle({this.respond, this.name = 'Sim dongle'});

  /// Answer for one diagnostic request (raw UDS/OBD bytes), or null to stay
  /// silent (the session then times out).
  List<int>? Function(List<int> request)? respond;

  @override
  final String name;

  /// Every diagnostic request received, in order.
  final requests = <List<int>>[];

  /// Every SetProtocol id received.
  final protocols = <int>[];

  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  final _asm = ObdFrameAssembler();
  bool _up = false;

  @override
  TransportKind get kind => TransportKind.ble;
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _up;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async => _up = true;

  @override
  Future<void> disconnect() async {
    _up = false;
    if (!_done.isCompleted) _done.complete();
  }

  void _reply(List<int> payload) {
    Timer(const Duration(milliseconds: 1), () {
      if (_up) _in.add(obdFrame(payload));
    });
  }

  @override
  Future<void> write(Uint8List data) async {
    for (final raw in _asm.feed(data)) {
      final p = obdDecodeFrame(raw, verifyCrc: true);
      if (p == null || !p.crcOk || p.payload.isEmpty) continue;
      final cmd = p.payload;
      switch (cmd[0]) {
        case 0x20:
          protocols.add(cmd[1]);
          _reply([0x20, 0x00]);
        case 0x22:
          _reply([0x22, 0x00]);
        case 0x21:
          final req = cmd.sublist(3);
          requests.add(req);
          final ans = respond?.call(req);
          if (ans != null) _reply([0x21, 0x00, ans.length & 0xFF, (ans.length >> 8) & 0xFF, ...ans]);
      }
    }
  }
}

/// A car behind the dongle for Mode 01: answers each requested PID it knows
/// (several per request, like a CAN ECU), `7F 01 12` when it knows none.
List<int>? mode01(Map<int, List<int>> pids, List<int> req) {
  if (req.isEmpty || req[0] != 0x01) return null;
  final out = <int>[0x41];
  for (final pid in req.skip(1)) {
    final d = pids[pid];
    if (d != null) out.addAll([pid, ...d]);
  }
  return out.length == 1 ? [0x7F, 0x01, 0x12] : out;
}
