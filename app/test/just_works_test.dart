import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/features/connect/last_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 8)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ElmSession.rejectedByAdapter.clear);

  group('ignition off is not a failed connection', () {
    test('adapter up → waiting for car → connected when the ignition comes on', () async {
      VehicleRepository.carRetryInterval = const Duration(milliseconds: 200);
      final elm = DemoElm327()..ignitionOn = false;
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))));
      expect(v.state, ConnState.waitingForCar, reason: v.error ?? '');
      expect(v.adapterReady, isTrue);
      expect(v.isConnected, isFalse);
      expect(v.error, isNull);
      expect(v.status, contains('ignition'));
      // The terminal works while waiting.
      expect(await v.sendRaw('ATI'), contains('ELM327'));

      elm.ignitionOn = true;
      await waitFor(() => v.state == ConnState.connected);
      expect(v.supported, contains(0x0C));
      await waitFor(() => v.values[0x0C] != null);
      await v.disconnect();
      expect(v.state, ConnState.idle);
    });

    test('a dropped link while waiting goes into the reconnect loop', () async {
      VehicleRepository.carRetryInterval = const Duration(seconds: 30);
      final elm = DemoElm327()..ignitionOn = false;
      DemoTransport? t;
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => t = DemoTransport(elm: elm, latency: const Duration(milliseconds: 1))));
      expect(v.state, ConnState.waitingForCar);
      await t!.disconnect();
      await waitFor(() => v.state == ConnState.reconnecting || v.reconnects > 0);
      await v.disconnect();
    });
  });

  group('last adapter', () {
    test('JSON round trip for every kind', () {
      const all = [
        LastAdapter(kind: LastAdapterKind.demo, label: 'Demo car'),
        LastAdapter(kind: LastAdapterKind.ble, label: 'OBDII', id: 'AA:BB:CC:DD:EE:FF', isDongle: true),
        LastAdapter(kind: LastAdapterKind.classic, label: 'OBDII', id: '00:1D:A5:68:98:8B'),
        LastAdapter(kind: LastAdapterKind.wifi, label: 'Wi-Fi 192.168.0.10', host: '192.168.0.10', port: 35000),
        LastAdapter(kind: LastAdapterKind.otg, label: 'FT232R', id: 'usb:0403:6001:A50285BI'),
        LastAdapter(kind: LastAdapterKind.port, label: 'OBDII (COM6)', id: 'COM6', rememberKey: 'bt:00:1D', bluetoothPort: true),
      ];
      for (final a in all) {
        final b = LastAdapter.fromJson(a.toJson())!;
        expect(b.toJson(), a.toJson());
        expect(b.detail, isNotEmpty);
      }
      expect(LastAdapter.fromJson({'kind': 'nope', 'label': 'x'}), isNull);
    });

    test('saved, loaded, and turned back into a working connection', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      expect(LastAdapter.load(prefs), isNull);
      await const LastAdapter(kind: LastAdapterKind.demo, label: 'Demo car').save(prefs);
      final v = VehicleRepository();
      final (spec, problem) = await resolveLastAdapter(v);
      expect(problem, isNull);
      await v.connect(spec!);
      expect(v.state, ConnState.connected, reason: v.error ?? '');
      expect(v.isDemo, isTrue);
      await v.disconnect();
    });

    test('reconnect keeps the selected CAN profile and accepts Detect as an override', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const last = LastAdapter(kind: LastAdapterKind.wifi, label: 'OBD', host: '127.0.0.1', port: 35000);
      final repo = VehicleRepository();
      final spec = last.spec(repo: repo, prefs: prefs, force: ObdProtocol.fordMsCanManual)!;
      await rememberAdapterOnSuccess(spec, last, prefs).onAdapterReady!(() => true);
      expect((await resolveLastAdapter(repo)).$1?.forceProtocol, ObdProtocol.fordMsCanManual);
      expect((await resolveLastAdapter(repo, force: ObdProtocol.auto)).$1?.forceProtocol, ObdProtocol.auto);
    });

    test('garbage in prefs is ignored', () async {
      SharedPreferences.setMockInitialValues({LastAdapter.prefsKey: '{not json'});
      final prefs = await SharedPreferences.getInstance();
      expect(LastAdapter.load(prefs), isNull);
      final (spec, problem) = await resolveLastAdapter(VehicleRepository());
      expect(spec, isNull);
      expect(problem, isNotNull);
    });
  });
}
