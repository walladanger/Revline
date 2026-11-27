import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('probe reply judge', () {
    test('accepts a clean ELM identity', () {
      final r = judgeProbeReply(ascii.encode('ATI\rELM327 v1.5\r\r>'));
      expect(r, isNotNull);
      expect(r!.text, 'ELM327 v1.5');
      expect(r.strong, isTrue);
    });

    test('accepts an STN identity without echo', () {
      final r = judgeProbeReply(ascii.encode('STN2120 v5.6.19\r\r>'));
      expect(r!.strong, isTrue);
    });

    test('accepts a clean vendor string as a weak match', () {
      final r = judgeProbeReply(ascii.encode('ACME DIAG\r>'));
      expect(r!.strong, isFalse);
      expect(r.text, 'ACME DIAG');
    });

    test('rejects line noise even when it contains a > byte', () {
      expect(judgeProbeReply([0x91, 0xF3, 0x3E, 0xA7, 0x88, 0x3E]), isNull);
    });

    test('rejects no prompt and empty', () {
      expect(judgeProbeReply(ascii.encode('ELM327 v1.5')), isNull);
      expect(judgeProbeReply(const []), isNull);
      expect(judgeProbeReply(ascii.encode('\r\r>')), isNull);
    });
  });

  group('baud probe', () {
    test('finds 115200 after trying 38400', () async {
      final link = DemoSerialLink(adapterBaud: 115200);
      await link.open(38400);
      final r = await probeElmBaud(link);
      expect(r, isNotNull);
      expect(r!.baud, 115200);
      expect(r.reply, contains('ELM327'));
      expect(link.baudHistory.take(3), [38400, 38400, 115200]);
    });

    test('skips speeds the driver refuses', () async {
      final link = DemoSerialLink(adapterBaud: 57600, refusedBauds: {230400, 500000});
      await link.open(38400);
      final r = await probeElmBaud(link);
      expect(r!.baud, 57600);
      expect(link.baudHistory, isNot(contains(500000)));
    });

    test('returns null when nothing answers', () async {
      final link = DemoSerialLink(adapterBaud: 4800);
      await link.open(38400);
      final r = await probeElmBaud(link, candidates: const [38400, 9600], answer: const Duration(milliseconds: 150));
      expect(r, isNull);
    });
  });

  group('SerialObdTransport', () {
    test('detects the speed, remembers it, and a full session runs over it', () async {
      final link = DemoSerialLink(adapterBaud: 9600);
      int? remembered;
      final statuses = <String>[];
      final t = SerialObdTransport(link, name: 'USB test', onBaudFound: (b) => remembered = b, onStatus: statuses.add);
      final client = ObdClient(t);
      final info = await client.connect();
      expect(t.activeBaud, 9600);
      expect(remembered, 9600);
      expect(statuses, isNotEmpty);
      expect(info.version, contains('ELM327'));
      expect(client.supportedPids, contains(0x0C));
      final readings = await client.readPids([pidById[0x0C]!, pidById[0x05]!]);
      expect(readings.keys, containsAll([0x0C, 0x05]));
      await client.disconnect();
    });

    test('preferred speed is tried first', () async {
      final link = DemoSerialLink(adapterBaud: 500000);
      final t = SerialObdTransport(link, name: 'USB test', preferredBaud: 500000);
      await t.connect();
      expect(link.baudHistory.first, 500000);
      expect(link.baudHistory.where((b) => b != 500000), isEmpty);
      await t.disconnect();
    });

    test('fixed speed skips probing', () async {
      final link = DemoSerialLink(adapterBaud: 38400);
      final t = SerialObdTransport(link, name: 'COM5', baud: 38400, kind: TransportKind.bluetoothClassic);
      await t.connect();
      expect(t.probeReply, isNull);
      expect(t.kind, TransportKind.bluetoothClassic);
      await t.disconnect();
    });

    test('no answer closes the port and explains', () async {
      final link = DemoSerialLink(adapterBaud: 1200, latency: const Duration(milliseconds: 1));
      final t = SerialObdTransport(link, name: 'USB test');
      await expectLater(t.connect(), throwsA(isA<BaudNotFound>()));
      expect(link.isOpen, isFalse);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('unplug completes done', () async {
      final link = DemoSerialLink();
      final t = SerialObdTransport(link, name: 'USB test', baud: 38400);
      await t.connect();
      link.unplug();
      await t.done.timeout(const Duration(seconds: 1));
      expect(t.isConnected, isFalse);
    });
  });

  test('chip names', () {
    expect(usbChipName(0x0403), 'FTDI');
    expect(usbChipName(0x1A86, 0x7523), 'WCH CH340');
    expect(usbChipName(0x10C4), contains('CP210x'));
    expect(usbChipName(null), '');
  });
}
