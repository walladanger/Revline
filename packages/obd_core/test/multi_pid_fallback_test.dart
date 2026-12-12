import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// The captured OBDII adapter answers single PIDs but delays or rejects combined requests.
class _BatchTransport implements ObdTransport {
  _BatchTransport(this.batchReply, {this.singleReply, this.dropOnBatch = false});

  final String? batchReply;
  final String? singleReply;
  final bool dropOnBatch;
  final commands = <String>[];
  final _incoming = StreamController<Uint8List>();
  final _done = Completer<void>();
  bool _connected = true;

  @override
  String get name => 'OBDII regression';
  @override
  TransportKind get kind => TransportKind.ble;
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
    final batch = command.startsWith('01') && command.length > 4;
    if (batch && dropOnBatch) {
      await disconnect();
      return;
    }
    final reply = batch
        ? batchReply
        : singleReply ?? switch (command) {
            '0104' => '7E803410480',
            '010C' => '7E804410C0000',
            '010D' => '7E803410D00',
            '0110' => '7E80441100000',
            '0111' => '7E803411100',
            '0144' => '7E80441448000',
            _ => 'NO DATA',
          };
    if (batch && reply == null) {
      Future<void>.delayed(const Duration(milliseconds: 4200), () {
        if (_connected) _incoming.add(Uint8List.fromList([0x3E]));
      });
    }
    if (reply != null) _incoming.add(Uint8List.fromList(ascii.encode('$reply\r>')));
  }
}

void main() {
  final pids = [for (final id in [0x04, 0x0C, 0x0D, 0x10, 0x11, 0x44]) pidById[id]!];

  ObdClient clientFor(_BatchTransport transport) {
    final client = ObdClient(transport);
    client.session.protocol = ObdProtocol.can11_500;
    client.session.attach();
    addTearDown(client.disconnect);
    return client;
  }

  for (final reply in <String?>[null, '?', 'NO DATA']) {
    test('batch ${reply ?? 'timeout'} falls back in the same cycle and stays disabled', () async {
      final transport = _BatchTransport(reply);
      final client = clientFor(transport);
      for (var cycle = 0; cycle < 4; cycle++) {
        final readings = await client.readPids(pids);
        expect(readings.keys, containsAll(pids.map((p) => p.pid)));
        expect(readings[0x0C]!.value, 0);
        expect(transport.isConnected, isTrue);
        expect(client.session.consecutiveTimeouts, 0);
      }
      expect(transport.commands.where((c) => c.length > 4), ['01040C0D101144']);
    });
  }

  test('successful combined response keeps batching enabled', () async {
    final transport = _BatchTransport('7E804410C0000\r7E803410D00');
    final client = clientFor(transport);
    final requested = [pidById[0x0C]!, pidById[0x0D]!];
    for (var cycle = 0; cycle < 2; cycle++) {
      expect((await client.readPids(requested)).length, 2);
    }
    expect(transport.commands, ['010C0D', '010C0D']);
  });

  test('physical link closure still reports a timeout', () async {
    final transport = _BatchTransport(null, dropOnBatch: true);
    final client = clientFor(transport);
    await expectLater(client.readPids(pids), throwsA(isA<ElmException>()
        .having((e) => e.kind, 'kind', ElmErrorKind.timeout)));
    expect(transport.isConnected, isFalse);
  });

  test('single request errors remain visible after a rejected batch', () async {
    final transport = _BatchTransport('?', singleReply: 'CAN ERROR');
    final client = clientFor(transport);
    await expectLater(client.readPids(pids), throwsA(isA<ElmException>()
        .having((e) => e.kind, 'kind', ElmErrorKind.canError)));
    expect(transport.commands, ['01040C0D101144', '0104']);
  });
}
