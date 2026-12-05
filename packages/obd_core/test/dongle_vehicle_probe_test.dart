import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

import 'support/sim_dongle.dart';

void main() {
  for (final response in <List<int>>[
    [], [0x41], [0x41, 0x00, 0xBE], [0x41, 0x20, 0, 0, 0, 0],
    [0x49, 0x00, 0, 0, 0, 0], [0x7F, 0x01, 0x11],
  ]) {
    test('native vehicle probe rejects $response', () async {
      final transport = SimDongle(respond: (_) => response);
      final client = DongleClient(transport);
      addTearDown(client.disconnect);
      await client.connect();
      expect(await client.discoverSupportedPids(), isEmpty);
      expect(client.carConnected, isFalse);
    });
  }
  test('a complete zero bitmask is a valid vehicle reply', () async {
    final client = DongleClient(SimDongle(respond: (_) => [0x41, 0x00, 0, 0, 0, 0]));
    addTearDown(client.disconnect);
    await client.connect();
    expect(await client.discoverSupportedPids(), isEmpty);
    expect(client.carConnected, isTrue);
  });
  test('a later malformed probe clears earlier vehicle confirmation', () async {
    final transport = SimDongle(respond: (_) => [0x41, 0x00, 0, 0x10, 0, 0]);
    final client = DongleClient(transport);
    addTearDown(client.disconnect);
    await client.connect();
    expect(await client.discoverSupportedPids(), contains(0x0C));
    expect(client.carConnected, isTrue);
    transport.respond = (_) => [];
    expect(await client.discoverSupportedPids(), isEmpty);
    expect(client.carConnected, isFalse);
  });
}
