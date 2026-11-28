import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';

import 'sim_dongle.dart';

Future<void> waitFor(bool Function() ok, {Duration timeout = const Duration(seconds: 8), String? what}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting${what == null ? '' : ' for $what'}');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Mode 01 "supported PIDs" bitmask for [base] (0x00, 0x20, 0x40 …).
List<int> supportMask(Set<int> pids, int base) {
  var v = 0;
  for (var i = 1; i <= 32; i++) {
    if (pids.contains(base + i)) v |= 1 << (32 - i);
  }
  return [v >> 24 & 0xFF, v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF];
}

/// A running car behind the dongle: 800 rpm, 0 km/h, 90 °C, 12.6 V.
SimDongle runningCar() {
  const sup = {0x05, 0x0C, 0x0D, 0x20, 0x40, 0x42};
  final pids = <int, List<int>>{
    0x00: supportMask(sup, 0x00),
    0x20: supportMask(sup, 0x20),
    0x40: supportMask(sup, 0x40),
    0x05: [130],
    0x0C: [0x0C, 0x80],
    0x0D: [0],
    0x42: [0x31, 0x38],
  };
  return SimDongle(respond: (req) {
    switch (req[0]) {
      case 0x01:
        return mode01(pids, req);
      case 0x22: // module identification / coding
        return [0x62, req[1], req[2], ...'5K0937087'.codeUnits];
      case 0x19:
        return [0x59, 0x02, 0xFF];
      default:
        return [0x7F, req[0], 0x11];
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native dongle: live data is polled, voltage comes from PID 42', () async {
    final sim = runningCar();
    final v = VehicleRepository();
    await v.connect(TransportSpec('Sim dongle', () => sim, isDongle: true));
    expect(v.state, ConnState.connected, reason: v.error ?? '');
    expect(v.isDongle, isTrue);
    expect(v.supported, containsAll([0x0C, 0x0D, 0x42]));
    await waitFor(() => v.values[0x0C] != null, what: 'RPM from the poll loop');
    expect(v.values[0x0C], 800);
    await waitFor(() => v.voltage != null, what: 'voltage');
    expect(v.voltage, closeTo(12.6, 0.01));
    await v.disconnect();
    expect(v.state, ConnState.idle);
  });

  test('native dongle: a module scan pauses the poller (no OBD-II requests in between)', () async {
    final sim = runningCar();
    final v = VehicleRepository();
    await v.connect(TransportSpec('Sim dongle', () => sim, isDongle: true));
    await waitFor(() => v.values[0x0C] != null, what: 'polling');
    await v.scanModules();
    expect(v.scanError, isNull);
    expect(v.moduleScan, isNotNull);
    expect(v.moduleScan!.where((m) => m.present), isNotEmpty);

    final reqs = sim.requests;
    final first = reqs.indexWhere((r) => r[0] == 0x22);
    final last = reqs.lastIndexWhere((r) => r[0] == 0x19);
    expect(first, greaterThanOrEqualTo(0));
    final during = reqs.sublist(first, last + 1).where((r) => r[0] == 0x01).toList();
    expect(during, isEmpty, reason: 'a poll switched the dongle to OBD-II mid-scan');

    // Polling resumes afterwards.
    final n = reqs.length;
    await waitFor(() => sim.requests.skip(n).any((r) => r[0] == 0x01), what: 'polling after the scan');
    await v.disconnect();
  });
}
