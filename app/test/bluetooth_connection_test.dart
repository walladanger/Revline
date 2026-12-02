import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/features/connect/last_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      final ObdTransport inner = native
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
    final replacing = repo.connect(TransportSpec('Replacement', () => DemoTransport(latency: const Duration(milliseconds: 1))));
    old.release.complete();
    await opening;
    await replacing;
    expect(repo.state, ConnState.connected);
    expect(repo.info, same(repo.client!.session.info));
    expect(old.isConnected, isFalse);
  });

  test('a superseded preference callback cannot overwrite the working adapter', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final entered = Completer<void>();
    final release = Completer<void>();
    final repo = VehicleRepository();
    const obsolete = LastAdapter(kind: LastAdapterKind.ble, label: 'Old', id: 'old');
    const replacement = LastAdapter(kind: LastAdapterKind.ble, label: 'New', id: 'new');
    final oldSpec = rememberAdapterOnSuccess(TransportSpec('Old',
        () => DemoTransport(latency: const Duration(milliseconds: 1)),
        onAdapterReady: (_) async { entered.complete(); await release.future; }), obsolete, prefs);
    final opening = repo.connect(oldSpec);
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await opening;
      await repo.disconnect();
    });
    await entered.future;
    final replacing = repo.connect(rememberAdapterOnSuccess(TransportSpec('New',
        () => DemoTransport(latency: const Duration(milliseconds: 1))), replacement, prefs));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    release.complete();
    await opening;
    await replacing;
    expect(LastAdapter.load(prefs)!.id, 'new');
    expect(repo.state, ConnState.connected);
  });

  test('reconnect waits until the failed attempt has finished disconnecting', () async {
    final repo = VehicleRepository();
    final failed = SlowFailedTransport();
    DemoTransport? first;
    var attempts = 0;
    final spec = TransportSpec('Adapter', () {
      attempts++;
      if (attempts == 2) return failed;
      final t = DemoTransport(latency: const Duration(milliseconds: 1));
      if (attempts == 1) first = t;
      return t;
    });
    addTearDown(() async {
      if (!failed.releaseClose.isCompleted) failed.releaseClose.complete();
      await repo.disconnect();
    });
    await repo.connect(spec);
    await first!.disconnect();
    await failed.closeStarted.future;
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(attempts, 2, reason: 'A new attempt must not race the previous radio cleanup');
    failed.releaseClose.complete();
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (attempts < 3 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(attempts, 3);
  });

  test('replacement waits for an already connected radio to finish closing', () async {
    final repo = VehicleRepository();
    final old = SlowActiveTransport();
    addTearDown(() async {
      if (!old.releaseClose.isCompleted) old.releaseClose.complete();
      await repo.disconnect();
    });
    await repo.connect(TransportSpec('Same radio', () => old));
    final closing = repo.disconnect();
    await old.closeStarted.future;
    var replacementCreated = false;
    final replacing = repo.connect(TransportSpec('Same radio', () {
      replacementCreated = true;
      return DemoTransport(latency: const Duration(milliseconds: 1));
    }));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(replacementCreated, isFalse);
    old.releaseClose.complete();
    await closing;
    await replacing;
    expect(replacementCreated, isTrue);
    expect(repo.state, ConnState.connected);
    expect(old.isConnected, isFalse);
  });

  test('a failed selection preserves the last successful adapter', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const good = LastAdapter(kind: LastAdapterKind.ble, label: 'Working BLE', id: 'good');
    const bad = LastAdapter(kind: LastAdapterKind.ble, label: 'Broken BLE', id: 'bad');
    await good.save(prefs);
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final failed = rememberAdapterOnSuccess(TransportSpec('Broken', () => FailingTransport()), bad, prefs);
    await repo.connect(failed);
    expect(repo.state, ConnState.failed);
    expect(LastAdapter.load(prefs)!.id, 'good');
  });

  test('a verified adapter is remembered even when the ignition is off', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const selected = LastAdapter(kind: LastAdapterKind.ble, label: 'Working BLE', id: 'good');
    final repo = VehicleRepository();
    addTearDown(repo.disconnect);
    final elm = DemoElm327()..ignitionOn = false;
    final spec = rememberAdapterOnSuccess(TransportSpec('Working BLE',
        () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))), selected, prefs);
    await repo.connect(spec);
    expect(repo.state, ConnState.waitingForCar);
    expect(LastAdapter.load(prefs)!.id, 'good');
  });

}


class FailingTransport extends DelayedTransport {
  FailingTransport() : super(DemoTransport());
  @override
  Future<void> connect() async => throw StateError('Radio refused connection');
}


class SlowFailedTransport extends DelayedTransport {
  SlowFailedTransport() : super(DemoTransport());
  final closeStarted = Completer<void>();
  final releaseClose = Completer<void>();
  @override
  Future<void> connect() async => throw StateError('Radio refused connection');
  @override
  Future<void> disconnect() async {
    if (!closeStarted.isCompleted) closeStarted.complete();
    await releaseClose.future;
    await super.disconnect();
  }
}


class SlowActiveTransport extends DelayedTransport {
  SlowActiveTransport() : super(DemoTransport(latency: const Duration(milliseconds: 1))) {
    release.complete();
  }
  final closeStarted = Completer<void>();
  final releaseClose = Completer<void>();
  @override
  Future<void> disconnect() async {
    if (!closeStarted.isCompleted) closeStarted.complete();
    await releaseClose.future;
    await super.disconnect();
  }
}

