import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

class _ProbeElm extends DemoElm327 {
  _ProbeElm(this.probeReply);
  final String probeReply;
  @override
  String handle(String command) => command.trim().toUpperCase() == '0100'
      ? probeReply : super.handle(command);
}

void main() {
  for (final reply in ['', 'OK', '0100', '7E8034100BE', '7E804410C0000', '7E806412000000000']) {
    test('ELM vehicle probe rejects "$reply"', () async {
      final transport = DemoTransport(elm: _ProbeElm(reply), latency: const Duration(milliseconds: 1));
      final session = ElmSession(transport, wakeDelay: const Duration(milliseconds: 10));
      addTearDown(() async { await session.dispose(); await transport.disconnect(); });
      await transport.connect();
      final info = await session.initialize();
      expect(info.carConnected, isFalse);
    });
  }
  test('ELM vehicle probe accepts the complete captured support response', () async {
    final transport = DemoTransport(elm: _ProbeElm('7E8064100BE1FA813'), latency: const Duration(milliseconds: 1));
    final session = ElmSession(transport, wakeDelay: const Duration(milliseconds: 10));
    final traffic = <String>[];
    final sub = session.traffic.listen((e) => traffic.add(e.text));
    addTearDown(sub.cancel);
    addTearDown(() async { await session.dispose(); await transport.disconnect(); });
    await transport.connect();
    final info = await session.initialize();
    expect(info.carConnected, isTrue, reason: traffic.join('\n'));
  });
}
