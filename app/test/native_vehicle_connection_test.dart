import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';

import 'sim_dongle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Duration oldRetry;
  setUp(() {
    oldRetry = VehicleRepository.carRetryInterval;
    VehicleRepository.carRetryInterval = const Duration(milliseconds: 20);
  });
  tearDown(() => VehicleRepository.carRetryInterval = oldRetry);

  test('native ACK without vehicle response waits, then starts live data when the car answers', () async {
    var awake = false;
    final transport = SimDongle(respond: (request) {
      if (!awake) return [];
      if (request[0] == 0x01 && request[1] == 0x00) return [0x41, 0x00, 0, 0x10, 0, 0];
      if (request[0] == 0x01 && request[1] == 0x0C) return [0x41, 0x0C, 0, 0];
      return [0x7F, request[0], 0x11];
    });
    final vehicle = VehicleRepository();
    addTearDown(vehicle.disconnect);
    await vehicle.connect(TransportSpec('Native test', () => transport, isDongle: true));
    expect(vehicle.state, ConnState.waitingForCar);
    expect(vehicle.values, isEmpty);
    awake = true;
    final end = DateTime.now().add(const Duration(seconds: 2));
    while (vehicle.values[0x0C] == null && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(vehicle.state, ConnState.connected);
    expect(vehicle.values[0x0C], 0);
  });

  test('disconnect cancels the native vehicle wait', () async {
    final transport = SimDongle(respond: (_) => []);
    final vehicle = VehicleRepository();
    addTearDown(vehicle.disconnect);
    await vehicle.connect(TransportSpec('Native test', () => transport, isDongle: true));
    expect(vehicle.state, ConnState.waitingForCar);
    await vehicle.disconnect();
    final count = transport.requests.length;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(vehicle.state, ConnState.idle);
    expect(transport.requests.length, count);
  });
}
