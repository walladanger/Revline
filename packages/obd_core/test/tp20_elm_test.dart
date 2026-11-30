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
        await client.disconnect();
      });
    }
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
