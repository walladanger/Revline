import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';

import 'sim_dongle.dart';

/// The radio can report a completed connection after the user cancels it.
class DelayedTransport implements ObdTransport {
  DelayedTransport(this.inner);
  final ObdTransport inner;
  final started = Completer<void>();
  final release = Completer<void>();
  int disconnects = 0;
  @override
  TransportKind get kind => inner.kind;
  @override
  String get name => inner.name;
  @override
  Stream<Uint8List> get incoming => inner.incoming;
  @override
  bool get isConnected => inner.isConnected;
  @override
  Future<void> get done => inner.done;
  @override
  Future<void> connect() async {
    started.complete();
    await release.future;
    await inner.connect();
  }
  @override
  Future<void> write(Uint8List data) => inner.write(data);
  @override
  Future<void> disconnect() async {
    disconnects++;
    await inner.disconnect();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final native in [false, true]) {
    test('cancel closes a pending ${native ? 'native' : 'ELM'} connection, including late completion', () async {
      final inner = native
          ? SimDongle(respond: (req) => [0x7F, req[0], 0x11])
          : DemoTransport(latency: const Duration(milliseconds: 1));
      final radio = DelayedTransport(inner);
      final repo = VehicleRepository();
      final opening = repo.connect(TransportSpec('Pending adapter', () => radio, isDongle: native));
      addTearDown(() async {
        if (!radio.release.isCompleted) radio.release.complete();
        await opening;
        await repo.disconnect();
      });
      await radio.started.future;
      await repo.disconnect();
      expect(radio.disconnects, greaterThan(0), reason: 'Cancel must close the pending radio immediately');
      radio.release.complete();
      await opening;
      expect(radio.isConnected, isFalse, reason: 'A late radio callback must not leave a connection open');
      expect(repo.state, ConnState.idle);
      expect(repo.info, isNull);
    });
  }

  test('late completion cannot overwrite a replacement adapter', () async {
    final old = DelayedTransport(DemoTransport(latency: const Duration(milliseconds: 1)));
    final repo = VehicleRepository();
    final opening = repo.connect(TransportSpec('Old adapter', () => old));
    addTearDown(() async {
      if (!old.release.isCompleted) old.release.complete();
      await opening;
      await repo.disconnect();
    });
    await old.started.future;
    await repo.connect(TransportSpec('Replacement', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    final info = repo.info;
    old.release.complete();
    await opening;
    expect(repo.state, ConnState.connected);
    expect(repo.info, same(info));
    expect(old.isConnected, isFalse);
  });
}
