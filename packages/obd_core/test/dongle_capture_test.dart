import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

class _CapturedDongle implements ObdTransport {
  _CapturedDongle(this.reply, {this.validAckAfter = false, this.closeOnWrite = false});
  final List<List<int>> reply;
  final bool validAckAfter;
  final bool closeOnWrite;
  final _input = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  bool _up = true;
  @override
  String get name => 'Captured dongle';
  @override
  TransportKind get kind => TransportKind.ble;
  @override
  Stream<Uint8List> get incoming => _input.stream;
  @override
  Future<void> get done => _done.future;
  @override
  bool get isConnected => _up;
  @override
  Future<void> connect() async => _up = true;
  @override
  Future<void> disconnect() async {
    _up = false;
    if (!_done.isCompleted) _done.complete();
  }
  @override
  Future<void> write(Uint8List bytes) async {
    if (closeOnWrite) {
      await disconnect();
      return;
    }
    for (final fragment in reply) {
      _input.add(Uint8List.fromList(fragment));
    }
    if (validAckAfter) _input.add(obdFrame([0x20, 0x00], seed: 0x80));
  }
}

void main() {
  // Exact fragmented replies from the three failed native bring-up attempts.
  final captures = [
    [[0x0F, 0xF6], [0x01, 0x46, 0xA9, 0x04]],
    [[0x0F, 0xFD], [0x01, 0xBC, 0x75, 0x04]],
    [[0x0F, 0xA0], [0x01, 0x5F, 0x0D, 0x04]],
  ];
  for (var i = 0; i < captures.length; i++) {
    test('capture $i distinguishes a protocol mismatch from radio silence', () async {
      final transport = _CapturedDongle(captures[i]);
      final session = DongleSession(transport, defaultTimeout: const Duration(milliseconds: 30))..attach();
      addTearDown(session.dispose);
      await expectLater(session.setProtocol(DongleProtocol.isoTp),
          throwsA(isA<DongleProtocolMismatch>().having((e) => e.command, 'command', 'SetProtocol')
              .having((e) => e.receivedFrames, 'captured frames', hasLength(1))));
    });
  }
  test('an unrelated frame followed by the expected acknowledgement succeeds', () async {
    final transport = _CapturedDongle(captures.first, validAckAfter: true);
    final session = DongleSession(transport, defaultTimeout: const Duration(milliseconds: 30))..attach();
    addTearDown(session.dispose);
    await session.setProtocol(DongleProtocol.isoTp);
  });
  test('a link closed during write fails without waiting for the command timeout', () async {
    final transport = _CapturedDongle([], closeOnWrite: true);
    final session = DongleSession(transport, defaultTimeout: const Duration(seconds: 3))..attach();
    addTearDown(session.dispose);
    await expectLater(session.setProtocol(DongleProtocol.isoTp).timeout(const Duration(milliseconds: 100)),
        throwsA(isA<DongleTimeout>()));
  });
}
