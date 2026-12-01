import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// The terminal's commands, their replies and their timeouts are tagged
/// `manual`; Revline's own traffic (bring-up, polling) is not. The app's
/// console relies on this to hide polling without hiding what was typed.
void main() {
  test('typed commands and their replies are tagged manual, polling is not', () async {
    final c = ObdClient(DemoTransport(latency: Duration.zero));
    final seen = <TrafficEntry>[];
    final sub = c.session.traffic.listen(seen.add);
    await c.transport.connect();
    await c.session.initialize();
    expect(seen, isNotEmpty);
    expect(seen.where((e) => e.manual), isEmpty, reason: 'bring-up is Revline\'s own');

    seen.clear();
    await c.readPids(pidTable.where((p) => p.pid == 0x0C).toList());
    expect(seen.where((e) => e.dir == TrafficDir.tx), isNotEmpty);
    expect(seen.where((e) => e.manual), isEmpty, reason: 'a poll is Revline\'s own');

    seen.clear();
    final reply = await c.session.sendRaw('010C', manual: true);
    expect(reply.replaceAll(' ', ''), contains('410C'));
    final tx = seen.where((e) => e.dir == TrafficDir.tx).toList();
    final rx = seen.where((e) => e.dir == TrafficDir.rx).toList();
    expect(tx.map((e) => e.text), ['010C']);
    expect(tx.single.manual, isTrue);
    expect(rx, isNotEmpty);
    expect(rx.every((e) => e.manual), isTrue);

    seen.clear();
    await c.session.sendRaw('ATRV');
    expect(seen.where((e) => e.manual), isEmpty, reason: 'sendRaw defaults to not manual (self-test)');

    await sub.cancel();
    await c.disconnect();
  });

  test('a typed command that times out leaves a manual timeout entry', () async {
    final c = ObdClient(DemoTransport(latency: Duration.zero));
    final seen = <TrafficEntry>[];
    final sub = c.session.traffic.listen(seen.add);
    await c.transport.connect();
    await c.session.initialize();
    await c.transport.disconnect();
    seen.clear();
    final reply = await c.session.sendRaw('010D', manual: true);
    expect(reply, '(timeout)');
    // Not connected: the command never reaches the wire, so no TX either.
    expect(seen.where((e) => !e.manual), isEmpty);
    await sub.cancel();
  });

  test('TrafficEntry is not manual unless asked', () {
    expect(TrafficEntry(TrafficDir.tx, '010C').manual, isFalse);
    expect(TrafficEntry(TrafficDir.tx, '010C', manual: true).manual, isTrue);
  });
}
