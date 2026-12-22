import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  test('discovers Mode 09 information types per ECU on the demo adapter', () async {
    final client = ObdClient(DemoTransport(latency: const Duration(milliseconds: 1)));
    await client.connect();
    try {
      final types = await client.discoverVehicleInfoTypes();
      expect(types['7E8'], containsAll([0x02, 0x04, 0x0A]));
    } finally {
      await client.disconnect();
    }
  });
}
