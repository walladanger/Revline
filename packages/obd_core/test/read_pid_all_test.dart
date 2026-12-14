import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// Replies to every command with a fixed (possibly multi-ECU) answer.
class _MultiEcuTransport implements ObdTransport {
  _MultiEcuTransport(this.reply);

  final String Function(String command) reply;
  final commands = <String>[];
  final _incoming = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool _connected = true;

  @override
  String get name => 'multi-ECU fake';
  @override
  TransportKind get kind => TransportKind.wifi;
  @override
  bool get isConnected => _connected;
  @override
  Stream<Uint8List> get incoming => _incoming.stream;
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
  Future<void> write(Uint8List bytes) async {
    final command = ascii.decode(bytes).trim();
    commands.add(command);
    _incoming.add(Uint8List.fromList(ascii.encode('${reply(command)}\r\r>')));
  }
}

void main() {
  final speed = pidById[0x0D]!;
  final rpm = pidById[0x0C]!;

  ObdClient clientFor(_MultiEcuTransport t, {ObdProtocol protocol = ObdProtocol.can11_500}) {
    final client = ObdClient(t);
    client.session.protocol = protocol;
    client.session.attach();
    addTearDown(client.disconnect);
    return client;
  }

  test('returns one reading per ECU, engine ECU first', () async {
    // Transmission (7E9) answers before the engine (7E8), as happens on the bus.
    final t = _MultiEcuTransport((_) => '7E9 03 41 0D 3B\r7E8 03 41 0D 3C');
    final all = await clientFor(t).readPidAll(speed);
    expect(all.keys, ['7E8', '7E9']);
    expect(all['7E8']!.value, 0x3C);
    expect(all['7E9']!.value, 0x3B);
    expect(all['7E8']!.ecu, '7E8');
    expect(all['7E8']!.pid, same(speed));
    expect(t.commands.last, '010D');
  });

  test('readPids still keeps only the first answer (unchanged behaviour)', () async {
    final t = _MultiEcuTransport((_) => '7E9 03 41 0D 3B\r7E8 03 41 0D 3C');
    final one = await clientFor(t).readPids([speed]);
    expect(one[0x0D]!.value, 0x3B);
    expect(one[0x0D]!.ecu, isNull);
  });

  test('29-bit ids sort after 11-bit ids, then by value', () {
    final ids = ['18DAF118', '7E9', '18DAF110', '7E8']..sort(compareEcuIds);
    expect(ids, ['7E8', '7E9', '18DAF110', '18DAF118']);
  });

  test('decodes a two-byte PID', () async {
    final t = _MultiEcuTransport((_) => '7E8 04 41 0C 1A F8');
    final all = await clientFor(t).readPidAll(rpm);
    expect(all.values.single.value, closeTo(1726, 0.01));
  });

  test('NO DATA returns an empty map', () async {
    final t = _MultiEcuTransport((_) => 'NO DATA');
    expect(await clientFor(t).readPidAll(speed), isEmpty);
  });

  test('an ECU with a short reply is left out; the others are kept', () async {
    final t = _MultiEcuTransport((_) => '7E8 03 41 0C 1A\r7E9 04 41 0C 1A F8');
    final all = await clientFor(t).readPidAll(rpm);
    expect(all.keys, ['7E9']);
  });

  test('an ECU answering a different PID is ignored', () async {
    final t = _MultiEcuTransport((_) => '7E8 03 41 0D 3C\r7E9 03 41 05 50');
    final all = await clientFor(t).readPidAll(speed);
    expect(all.keys, ['7E8']);
  });

  test('a non-benign adapter error is thrown', () async {
    final t = _MultiEcuTransport((_) => 'CAN ERROR');
    expect(clientFor(t).readPidAll(speed),
        throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.canError)));
  });

  test('computed PIDs are refused', () async {
    final computed = computedPids.first;
    final t = _MultiEcuTransport((_) => 'NO DATA');
    expect(() => clientFor(t).readPidAll(computed), throwsArgumentError);
    expect(t.commands, isEmpty);
  });

  test('K-line replies are keyed by source address', () async {
    final t = _MultiEcuTransport((_) => '48 6B 10 41 0D 3C C1');
    final all = await clientFor(t, protocol: ObdProtocol.iso9141).readPidAll(speed);
    expect(all.keys, ['10']);
    expect(all['10']!.value, 0x3C);
  });
}
