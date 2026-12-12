import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// A transport that plays back a script: for each command, a list of
/// (delay, text) chunks. Used to check the inactivity timeout.
class _ScriptedTransport implements ObdTransport {
  _ScriptedTransport(this.script);

  final Map<String, List<(Duration, String)>> script;
  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  final _line = StringBuffer();
  final commands = <String>[];
  bool _connected = false;

  @override
  TransportKind get kind => TransportKind.demo;
  @override
  String get name => 'Scripted';
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async => _connected = true;

  @override
  Future<void> write(Uint8List data) async {
    for (final b in data) {
      if (b != 0x0D) {
        _line.writeCharCode(b);
        continue;
      }
      final cmd = _line.toString();
      _line.clear();
      commands.add(cmd);
      var at = Duration.zero;
      for (final (delay, text) in script[cmd] ?? const <(Duration, String)>[]) {
        at += delay;
        Future<void>.delayed(at, () {
          if (_connected) _in.add(Uint8List.fromList(ascii.encode(text)));
        });
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }
}

ObdClient _demo(DemoElm327 elm) => ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));

const _ms = Duration(milliseconds: 1);

void main() {
  setUp(ElmSession.rejectedByAdapter.clear);

  group('secondary CAN profiles', () {
    const profiles = {
      ObdProtocol.user3: ['ATTPD'],
      ObdProtocol.user4: ['ATTPE'],
      ObdProtocol.user5: ['ATTPF'],
      ObdProtocol.fordMsCan: ['STP53'],
      ObdProtocol.fordMsCanManual: ['ATPBA104', 'ATTPB'],
      ObdProtocol.gmSwCan: ['STP64'],
      ObdProtocol.gmSwCanManual: ['ATPB210F', 'ATTPB'],
    };

    for (final entry in profiles.entries) {
      test('${entry.key.name} is selected and restored without probing the car', () async {
        final transport = _ScriptedTransport({
          for (final command in [
            'ATE0', 'ATD', 'ATL0', 'ATS0', 'ATH1', 'ATM0', 'ATAL',
            'ATAT1', 'ATST64', ...entry.value,
          ])
            command: [(Duration.zero, 'OK\r>')],
          'ATZ': [(Duration.zero, 'ELM329 v2.4\r>')],
          'ATI': [(Duration.zero, 'ELM329 v2.4\r>')],
          'AT@1': [(Duration.zero, '?\r>')],
          'ATRV': [(Duration.zero, '12.5V\r>')],
          '221234': [(Duration.zero, 'ELM329 v2.4\r>')],
        });
        await transport.connect();
        final session = ElmSession(transport, wakeDelay: Duration.zero);
        addTearDown(transport.disconnect);
        addTearDown(session.dispose);

        final info = await session.initialize(forceProtocol: entry.key);
        expect(info.protocol, entry.key);
        expect(info.isClone, isFalse);
        expect(info.terminalOnly, isTrue);
        expect(info.carConnected, isFalse);
        expect(await session.probeCar(), isFalse);
        expect(await session.request('0100'), isEmpty);
        expect(transport.commands, containsAllInOrder(entry.value));

        await session.sendRaw('221234', manual: true);
        expect(session.silentResets, 1);
        expect(transport.commands, containsAllInOrder(['221234', ...entry.value]));
        expect(transport.commands.where((c) => c == '221234'), hasLength(1));
        expect(transport.commands, isNot(contains('0100')));
        expect(transport.commands, isNot(contains('ATSP0')));
      });
    }

    test('rejects a secondary bus when the adapter lacks its command', () async {
      final elm = DemoElm327();
      final transport = DemoTransport(elm: elm, latency: _ms);
      await transport.connect();
      final session = ElmSession(transport, wakeDelay: const Duration(milliseconds: 30));
      addTearDown(transport.disconnect);
      addTearDown(session.dispose);
      await expectLater(
        session.initialize(forceProtocol: ObdProtocol.gmSwCan),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('STP64'))),
      );
      expect(session.info, isNull);
    });

    test('recognises ELM329 protocol slots and rejects non-protocol replies', () {
      expect(ObdProtocol.fromDpn('D'), ObdProtocol.user3);
      expect(ObdProtocol.fromDpn('AE'), ObdProtocol.user4);
      expect(ObdProtocol.fromDpn('F'), ObdProtocol.user5);
      expect(ObdProtocol.fromDpn('ERROR'), ObdProtocol.auto);
    });
  });

  test('late split reply is discarded before queued commands are written', () async {
    final t = _ScriptedTransport({
      '010C': [
        (const Duration(milliseconds: 80), '41 0C 1A F8'),
        (_ms, '\r>'),
      ],
      '010D': [(const Duration(milliseconds: 60), '41 0D 33\r>')],
      'ATRV': [(_ms, '12V\r>')],
    });
    await t.connect();
    final s = ElmSession(t)..attach();
    addTearDown(t.disconnect);
    addTearDown(s.dispose);
    final first = s.send('010C', timeout: const Duration(milliseconds: 25));
    final second = s.send('010D', timeout: const Duration(seconds: 1));
    final third = s.send('ATRV');
    await expectLater(first, throwsA(isA<ElmException>()));
    expect(await second, ['41 0D 33']);
    expect(await third, ['12V']);
  });

  test('missing recovery prompt closes the link without transmitting queued work', () async {
    final t = _ScriptedTransport({
      '010D': [(_ms, '41 0D 33\r>')],
    });
    await t.connect();
    final s = ElmSession(t)..attach();
    addTearDown(t.disconnect);
    addTearDown(s.dispose);
    final first = s.send('010C', timeout: const Duration(milliseconds: 10));
    final second = s.send('010D');
    final rejected = expectLater(second, throwsA(isA<ElmException>()));
    await expectLater(first, throwsA(isA<ElmException>()));
    await rejected;
    expect(t.isConnected, isFalse);
  });

  group('parser: both spacing styles', () {
    List<ObdMessage> parse(List<String> lines, ObdProtocol p) => parseMessages(lines, protocol: p, headers: true);

    test('drops incomplete and out-of-order frames independently by ECU', () {
      final messages = parse([
        '7E81009490201414243',
        '7E903410D33',
        '7E822444546',
        '7EA1009490201414243',
        '7EB06410012',
      ], ObdProtocol.can11_500);
      expect(messages.map((m) => m.ecu), ['7E9']);
    });

    test('numbered headerless CAN responses require length and ordered rows', () {
      List<ObdMessage> parseRows(List<String> rows) =>
          parseMessages(rows, protocol: ObdProtocol.can11_500, headers: false);
      expect(parseRows(['009', '0: 49 02 01 41 42 43', '2: 44 45 46']), isEmpty);
      expect(parseRows(['009', '0: 49 02 01 41 42 43']), isEmpty);
      expect(parseRows(['009', '0: 49 02 01 41 42 43', '1: 44 45 46']).single.data.length, 9);
    });

    test('CAN 11-bit single frame is the same with and without spaces', () {
      final a = parse(['7E8 06 41 00 BE 3F A8 13'], ObdProtocol.can11_500);
      final b = parse(['7E8064100BE3FA813'], ObdProtocol.can11_500);
      expect(b.single.ecu, a.single.ecu);
      expect(b.single.data, a.single.data);
      expect(b.single.data, [0x41, 0x00, 0xBE, 0x3F, 0xA8, 0x13]);
    });

    test('CAN 29-bit single frame, spaces off', () {
      final m = parse(['18DAF110064100BE3FA813'], ObdProtocol.can29_500);
      expect(m.single.ecu, '18DAF110');
      expect(m.single.data, [0x41, 0x00, 0xBE, 0x3F, 0xA8, 0x13]);
    });

    test('ISO-TP multi-frame VIN, spaces off', () {
      final m = parse(['7E81014490201575657', '7E821424E37414E3745', '7E82245353132333435'], ObdProtocol.can11_500);
      expect(String.fromCharCodes(m.single.data.sublist(3)), DemoElm327.vin);
    });

    test('auto protocol guesses 11-bit from the odd length without spaces', () {
      final m = parse(['7E803410D3C'], ObdProtocol.auto);
      expect(m.single.ecu, '7E8');
      expect(m.single.data, [0x41, 0x0D, 0x3C]);
    });

    test('K-line, spaces off', () {
      final m = parse(['486B10410D3CC1'], ObdProtocol.iso9141);
      expect(m.single.ecu, '10');
      expect(m.single.data, [0x41, 0x0D, 0x3C]);
    });

    test('status text squeezed by ATS0 clones is still recognised', () {
      expect(() => throwIfError(['NODATA'], '0142'),
          throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.noData)));
      expect(() => throwIfError(['UNABLETOCONNECT'], '0100'),
          throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.unableToConnect)));
      expect(cleanLines('0100\rSEARCHING...\r7E8064100BE3FA813\r', echo: '0100'), ['7E8064100BE3FA813']);
      // Hex data that happens to contain "ERR"-like letters is not an error.
      expect(() => throwIfError(['7E8 03 7F 22 31'], '22F190'), returnsNormally);
    });
  });

  group('bring-up against the demo adapter', () {
    test('Car Scanner-style init order: ATE0 twice, ATD, spaces off, headers on, ATM0, ATAL, ATST', () async {
      final elm = DemoElm327();
      final c = _demo(elm);
      final info = await c.connect();
      expect(info.carConnected, isTrue);
      final i = elm.atLog.indexOf('ATZ');
      expect(elm.atLog.sublist(i, i + 13), [
        'ATZ', 'ATE0', 'ATE0', 'ATD', 'ATE0', 'ATL0', 'ATS0', 'ATH1', 'ATM0', 'ATAL', 'ATAT1', 'ATST64', 'ATSP0', //
      ]);
      expect(elm.echo, isFalse);
      expect(elm.spaces, isFalse);
      expect(elm.headers, isTrue);
      expect(c.session.spacesOff, isTrue);
      // Everything still parses with spaces off, multi-frame included.
      final r = await c.readPids([pidById[0x0C]!, pidById[0x0D]!]);
      expect(r.keys, containsAll([0x0C, 0x0D]));
      expect(await c.readVin(), DemoElm327.vin);
      await c.disconnect();
    });

    test('conservative profile keeps spaces on with fixed timing', () async {
      final elm = DemoElm327();
      final t = DemoTransport(elm: elm, latency: _ms);
      await t.connect();
      final s = ElmSession(t);
      final info = await s.initialize(conservative: true);
      expect(info.carConnected, isTrue);
      expect(elm.atLog, containsAllInOrder(['ATS1', 'ATAT0', 'ATST96']));
      expect(elm.spaces, isTrue);
      expect((await s.request('010D')).single.data.first, 0x41);
      await t.disconnect();
    });

    test('S1: a swallowed first ATZ is retried after a wake-up CR', () async {
      final elm = DemoElm327()..muteReplies = 1;
      final c = _demo(elm);
      final info = await c.connect();
      expect(info.version, contains('ELM327'));
      expect(c.supportedPids, contains(0x0C));
      await c.disconnect();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('S1: an adapter that never answers fails after three ATZ tries', () async {
      final elm = DemoElm327()..muteReplies = 99;
      final t = DemoTransport(elm: elm, latency: _ms);
      await t.connect();
      final s = ElmSession(t, wakeDelay: _ms);
      final sw = Stopwatch()..start();
      await expectLater(s.initialize(), throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.timeout)));
      expect(sw.elapsed, greaterThan(const Duration(seconds: 17))); // 5 + 6 + 7 s
      expect(elm.muteReplies, 99 - 3);
      await t.disconnect();
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('S2: ignition off leaves the adapter connected, the car follows later', () async {
      final elm = DemoElm327()..ignitionOn = false;
      final c = _demo(elm);
      final info = await c.connect();
      expect(info.carConnected, isFalse);
      expect(c.adapterReady, isTrue);
      expect(c.carConnected, isFalse);
      expect(c.supportedPids, isEmpty);
      expect(info.voltage, isNotNull);

      expect(await c.waitForCar(), isFalse);
      elm.ignitionOn = true;
      expect(await c.waitForCar(), isTrue);
      expect(c.carConnected, isTrue);
      expect(c.protocol, ObdProtocol.can11_500);
      expect(c.supportedPids, contains(0x0D));
      expect(c.session.info!.protocolText, contains('CAN 11/500'));
      await c.disconnect();
    });

    test('S5: STOPPED is retried, for settings and for the car probe', () async {
      final elm = DemoElm327()..stopOnce.addAll(['ATAL', '0100']);
      final c = _demo(elm);
      final info = await c.connect();
      expect(info.carConnected, isTrue);
      expect(elm.atLog.where((x) => x == 'ATAL'), hasLength(2));
      await c.disconnect();
    });

    test('S5: rejected commands are remembered per adapter and skipped next time', () async {
      final first = DemoElm327()..rejectAt.addAll(['M0', 'AL', '@1']);
      final c1 = _demo(first);
      final info = await c1.connect();
      expect(info.carConnected, isTrue);
      expect(info.description, isEmpty);
      expect(c1.session.rejectedCommands, containsAll(['ATM0', 'ATAL', 'AT@1']));
      expect(first.atLog.where((x) => x == 'ATM0'), hasLength(2)); // asked twice, then given up
      await c1.disconnect();

      final second = DemoElm327()..rejectAt.addAll(['M0', 'AL', '@1']);
      final c2 = _demo(second);
      await c2.connect();
      expect(second.atLog, isNot(contains('ATM0')));
      expect(second.atLog, isNot(contains('ATAL')));
      expect(second.atLog, isNot(contains('AT@1')));
      await c2.disconnect();
    });

    test('S5: a silent reset is noticed and the settings come back', () async {
      final elm = DemoElm327();
      final c = _demo(elm);
      await c.connect();
      await c.session.send('ATSH7E0');
      elm.simulateReset();
      expect(elm.headers, isFalse);
      final r = await c.readPids([pidById[0x0D]!]);
      expect(r.keys, contains(0x0D)); // the request was repeated after restoring
      expect(c.session.silentResets, 1);
      expect(elm.echo, isFalse);
      expect(elm.headers, isTrue);
      expect(elm.spaces, isFalse);
      expect(elm.txHeader, '7E0'); // bus settings restored from the shadow copy
      await c.disconnect();
    });

    test('S5: a terminal ATZ is followed by the settings before the next command', () async {
      final elm = DemoElm327();
      final c = _demo(elm);
      await c.connect();
      await c.session.sendRaw('ATZ');
      expect(elm.headers, isFalse);
      final r = await c.readPids([pidById[0x0C]!]);
      expect(r.keys, contains(0x0C));
      expect(elm.headers, isTrue);
      await c.disconnect();
    });
  });

  group('S3: inactivity read timeout', () {
    test('a slow trickle longer than the timeout still completes', () async {
      final t = _ScriptedTransport({
        '0902': [
          for (var i = 0; i < 6; i++) (const Duration(milliseconds: 150), '7E8 2$i 41 41 41 41 41 41 41\r'),
          (const Duration(milliseconds: 150), '>'),
        ],
      });
      await t.connect();
      final s = ElmSession(t)..attach();
      final lines = await s.send('0902', timeout: const Duration(milliseconds: 400));
      expect(lines, hasLength(6)); // 1.05 s in total, never 400 ms of silence
      await t.disconnect();
    });

    test('silence longer than the timeout is a timeout', () async {
      final t = _ScriptedTransport({
        '010C': [(const Duration(milliseconds: 100), '7E8'), (const Duration(milliseconds: 900), ' 04 41 0C 1A F8\r>')],
      });
      await t.connect();
      final s = ElmSession(t)..attach();
      await expectLater(s.send('010C', timeout: const Duration(milliseconds: 400)),
          throwsA(isA<ElmException>().having((e) => e.kind, 'kind', ElmErrorKind.timeout)));
      await t.disconnect();
    });

    test('SEARCHING... stretches the timeout for the protocol search', () async {
      final t = _ScriptedTransport({
        '0100': [
          (const Duration(milliseconds: 50), 'SEARCHING...\r'),
          (const Duration(milliseconds: 900), '7E8 06 41 00 BE 3F A8 13\r>'),
        ],
      });
      await t.connect();
      final s = ElmSession(t, searchingTimeout: const Duration(milliseconds: 1500))..attach();
      final lines = await s.send('0100', timeout: const Duration(milliseconds: 400));
      expect(lines, ['7E8 06 41 00 BE 3F A8 13']);
      await t.disconnect();
    });
  });
}
