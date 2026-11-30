import 'dart:convert';
import 'dart:io';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// TP2.0 through an ELM327 in raw CAN mode (ATCAF0), with the owner's real
/// modules (fixtures) behind the demo adapter.
void main() {
  final engine = jsonDecode(utf8.decode(gzip.decode(File('test/fixtures/vag_tp20_cc_engine.json.gz').readAsBytesSync())))
      as Map<String, dynamic>;
  final sessions = (engine['sessions'] as List).cast<Map<String, dynamic>>();
  final scans = ((jsonDecode(File('test/fixtures/vag_tp20_modules.json').readAsStringSync()) as Map)['cars'] as List)
      .cast<Map<String, dynamic>>();
  final enginePairs = [
    for (final s in sessions)
      for (final e in (s['exchanges'] as List)) [e[1] as String, e[2] as String],
  ];

  /// The car's TP2.0 modules from a scan fixture.
  List<Tp20SimEcu> modulesOf(Map<String, dynamic> car) => [
        for (final m in (car['modules'] as List).cast<Map<String, dynamic>>())
          () {
            final setup = tp20Bytes(m['setup_reply'] as String);
            final pairs = ((m['pairs'] as List?) ?? const []).map((p) => (p as List).cast<String>());
            return Tp20SimEcu(
              logical: int.parse(m['logical'] as String, radix: 16),
              rxId: setup[4] | (setup[5] & 0x07) << 8,
              paramsReply: tp20Bytes(m['params_reply'] as String),
              chainHandler: Tp20Replay.fromPairs(pairs).all,
            );
          }(),
      ];

  Future<(ObdClient, DemoElm327)> demo({bool conservative = false}) async {
    final t = DemoTransport(latency: Duration.zero);
    final client = ObdClient(t);
    await client.connect();
    if (conservative) {
      // spaces between bytes, as on adapters that reject ATS0
      await client.session.send('ATS1');
      client.session.spacesOff = false;
    }
    return (client, t.elm);
  }

  group('raw CAN lines', () {
    test('with and without spaces, status words skipped', () {
      final f = parseRawCanLines(['300A10F8AFF4AFF', '300 B1', 'NO DATA', 'CAN ERROR', 'OK', '201 00 D0 00 03 40 07 01']);
      expect(f.map((x) => x.toString()), ['300 A1 0F 8A FF 4A FF', '300 B1', '201 00 D0 00 03 40 07 01']);
    });
  });

  group('CC engine through the adapter', () {
    for (final conservative in [false, true]) {
      test('first 300 recorded exchanges over ELM327 raw CAN (spaces ${conservative ? 'on' : 'off'})', () async {
        final (client, elm) = await demo(conservative: conservative);
        elm.tp20Bus = Tp20SimBus([Tp20SimEcu(logical: 0x01, rxId: 0x740, handler: Tp20Replay.fromPairs(enginePairs).call)]);
        final port = ElmCanPort(client.session);
        final ch = Tp20Channel(port, 0x01);
        expect(await ch.open(), isTrue);
        expect([ch.txId, ch.rxId], [0x740, 0x300]);
        var n = 0;
        for (final s in sessions) {
          for (final e in (s['exchanges'] as List)) {
            if (n == 300) break;
            expect(tp20Hex(await ch.request(tp20Bytes(e[1] as String))), e[2], reason: 'exchange $n');
            n++;
          }
        }
        await ch.close();
        await port.release();
        // back to normal OBD afterwards
        expect(elm.autoFormat, isTrue);
        expect((await client.readPids([pidById[0x0C]!]))[0x0C], isNotNull);
        expect(elm.atLog, containsAllInOrder(['ATCAF0', 'ATSH200', 'ATCF200', 'ATCM700', 'ATSH740', 'ATCRA300', 'ATCAF1']));
        expect(elm.flowControlsSent, 0, reason: "the module's 1x frames look like ISO-TP first frames to the chip");
        await client.disconnect();
      });
    }
  });

  group('adapter settings for TP2.0', () {
    test('raw mode: no flow control, real frame lengths, fixed short timeout; all put back after', () async {
      final (client, elm) = await demo();
      elm.tp20Bus = Tp20SimBus([Tp20SimEcu(logical: 0x01, rxId: 0x740, handler: Tp20Replay.fromPairs(enginePairs).call)]);
      final port = ElmCanPort(client.session);
      final ch = Tp20Channel(port, 0x01);
      final from = elm.atLog.length;
      expect(await ch.open(), isTrue);
      await ch.close();
      await port.release();
      final log = elm.atLog.sublist(from);
      expect(log.take(6), ['ATCAF0', 'ATCFC0', 'ATV1', 'ATH1', 'ATAT0', 'ATST0C']);
      expect(log.reversed.take(6).toList().reversed, ['ATCAF1', 'ATCFC1', 'ATV0', 'ATAT1', 'ATST64', 'ATAR']);
      expect([elm.autoFormat, elm.flowControl, elm.variableDlc], [true, true, false]);
      expect(port.rejected, isEmpty);
      await client.disconnect();
    });

    test('an adapter that refuses ATV1 pads every frame to 8 bytes: strict modules ignore them, the refusal is kept', () async {
      final (client, elm) = await demo();
      elm.rejectAt.add('V1');
      elm.tp20Bus = Tp20SimBus([Tp20SimEcu(logical: 0x01, rxId: 0x740, handler: Tp20Replay.fromPairs(enginePairs).call)]);
      final port = ElmCanPort(client.session);
      expect(await Tp20Channel(port, 0x01).open(), isFalse, reason: 'an 8-byte setup frame is not a TP2.0 setup frame');
      expect(port.rejected, {'ATV1'});
      await port.release();
      await client.disconnect();
    });

    test('an adapter without raw CAN: the TP2.0 pass stops at the first module and says why', () async {
      final (client, elm) = await demo();
      elm.rejectAt.add('CAF0');
      final bus = elm.tp20Bus = Tp20SimBus(demoTp20Modules());
      final res = await scanUdsModules(client.session, modules: const []);
      expect(res.where((r) => r.present), isEmpty);
      expect(res.first.note, 'TP2.0: the adapter has no raw CAN mode (it refused ATCAF0)');
      expect(res.skip(1).map((r) => r.note).toSet(), {'TP2.0 not tried: the adapter has no raw CAN mode (it refused ATCAF0)'});
      expect(bus.log, isEmpty, reason: 'nothing sent on the bus');
      expect((await client.readPids([pidById[0x0C]!]))[0x0C], isNotNull, reason: 'OBD still works');
      await client.disconnect();
    });
  });

  for (final car in scans) {
    test('module scan of the ${car['car']}: every TP2.0 module it had, through the adapter', () async {
      final (client, elm) = await demo();
      elm.tp20Bus = Tp20SimBus(modulesOf(car));
      final res = await scanUdsModules(client.session, modules: const []); // TP2.0 only: the demo's UDS modules aren't this car's
      final found = {for (final r in res.where((r) => r.present)) r.module.address: r};
      final want = (car['modules'] as List).cast<Map<String, dynamic>>();
      expect(found.keys.toSet(), {for (final m in want) m['address']});
      for (final m in want) {
        final r = found[m['address']]!;
        expect(r.transport, 'TP2.0');
        expect(r.tp20!.logicalHex, m['logical']);
        expect(r.channel, '${m['tester_tx']} → ${m['tester_rx']}');
        if (m['address'] == '25') {
          expect(r.partNumber, isNull, reason: 'immobiliser replies are not in the fixtures');
          continue;
        }
        // iCarsoft's part number, as it wrote it after reading the module
        expect(m['part'].toString().replaceAll('~', ' ').split(' ').first, r.partNumber!.split(' ').first, reason: m['address']);
      }
      // OBD still works after
      expect((await client.readPids([pidById[0x0C]!]))[0x0C], isNotNull);
      await client.disconnect();
    });
  }

  test('A5 fault lists: VW five-digit codes from the modules that had faults', () async {
    final (client, elm) = await demo();
    elm.tp20Bus = Tp20SimBus(modulesOf(scans.firstWhere((c) => (c['car'] as String).startsWith('Audi'))));
    final res = await scanUdsModules(client.session, modules: const []);
    final faults = {for (final r in res.where((r) => r.dtcs.isNotEmpty)) r.module.address: r.dtcs.map((d) => d.code).toList()};
    expect(faults, {
      '09': ['01496'],
      '16': ['00886'],
      '46': ['02615', '02616'],
      '47': ['00871'],
      '52': ['02123'],
      '5F': ['03276'],
      '6C': ['02203'],
    });
    await client.disconnect();
  });

  test('CC engine fault list through the scan: P0299, SAE code from the engine', () async {
    final (client, elm) = await demo();
    elm.tp20Bus = Tp20SimBus([Tp20SimEcu(logical: 0x01, rxId: 0x740, handler: Tp20Replay.fromPairs(enginePairs).call)]);
    final res = await scanUdsModules(client.session, modules: const [], tp20Modules: [vagTp20Module('01')!]);
    final e = res.single;
    expect(e.present, isTrue);
    expect(e.partNumber, '06J906027GP');
    expect(e.systemName, 'MED17.5.2 TFSI 2 06');
    expect(e.dtcs.single.code, 'P0299');
    expect(e.dtcs.single.description, contains('nderboost'));
    await client.disconnect();
  });
}
