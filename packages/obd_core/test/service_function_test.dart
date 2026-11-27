import 'dart:convert';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

ServiceFunction demo(String slot) => demoServiceFunctions.firstWhere((f) => f.slot == slot);

final sent = <String>[];

Future<(ObdClient, DemoElm327)> demoCar() async {
  final elm = DemoElm327();
  final client = ObdClient(DemoTransport(elm: elm, latency: const Duration(milliseconds: 1)));
  await client.connect();
  sent.clear();
  client.session.traffic.listen((t) {
    if (t.dir == TrafficDir.tx) sent.add(t.text);
  });
  return (client, elm);
}

void main() {
  group('gates', () {
    test('unknown readings fail safe', () {
      final g = checkGates(const ServiceRequirements(), ServiceConditions(at: DateTime(2026)));
      expect(gatesPass(g), isFalse);
      expect(g.where((c) => c.ok == null), isNotEmpty);
    });

    test('engine off, parked, healthy battery passes; low battery or running engine fails', () {
      ServiceConditions c({double rpm = 0, double kmh = 0, double volts = 12.6}) =>
          ServiceConditions(rpm: rpm, kmh: kmh, volts: volts, at: DateTime(2026));
      const r = ServiceRequirements();
      expect(gatesPass(checkGates(r, c())), isTrue);
      expect(gatesPass(checkGates(r, c(rpm: 780))), isFalse);
      expect(gatesPass(checkGates(r, c(kmh: 12))), isFalse);
      expect(gatesPass(checkGates(r, c(volts: 11.7))), isFalse);
      expect(gatesPass(checkGates(const ServiceRequirements(needsStn: true), c())), isFalse);
    });
  });

  group('runner on the demo car', () {
    test('refuses to start with the engine running and writes nothing', () async {
      final (client, elm) = await demoCar();
      final run = await runServiceFunction(client.session, demo('oil_reset'));
      expect(run.blocked, isTrue);
      expect(run.success, isFalse);
      expect(elm.oilServiceKm, 640);
      expect(sent.where((t) => t.startsWith('2E')), isEmpty);
      await client.disconnect();
    });

    test('oil reset, inspection reset, battery registration with read-back', () async {
      final (client, elm) = await demoCar();
      elm.engineRunning = false;
      final lines = <String>[];
      final oil = await runServiceFunction(client.session, demo('oil_reset'), onLog: (l) => lines.add(l.text));
      expect(oil.success, isTrue, reason: lines.join('\n'));
      expect(elm.oilServiceKm, 15000);
      expect(lines, contains('OK — 15000'));

      expect((await runServiceFunction(client.session, demo('inspection_reset'))).success, isTrue);
      expect(elm.inspectionKm, 30000);

      final bat = await runServiceFunction(client.session, demo('battery_register'));
      expect(bat.success, isTrue);
      expect(elm.batteryData, [0x01, 0x46, 0x00]);
      expect(bat.log.map((l) => l.text), contains('OK — 014600'));

      // Back to normal OBD addressing afterwards.
      expect(elm.txHeader, '7DF');
      expect((await client.readPids([pidById[0x0D]!]))[0x0D], isNotNull);
      await client.disconnect();
    });

    test('EPB open then close survives "response pending" and checks the result', () async {
      final (client, elm) = await demoCar();
      elm.engineRunning = false;
      final open = await runServiceFunction(client.session, demo('epb_open'));
      expect(open.success, isTrue, reason: open.log.map((l) => l.text).join('\n'));
      expect(elm.epbState, 'open');
      final close = await runServiceFunction(client.session, demo('epb_close'));
      expect(close.success, isTrue);
      expect(elm.epbState, 'closed');
      await client.disconnect();
    });

    test('a refused step stops the run and names the reason', () async {
      final (client, elm) = await demoCar();
      elm.engineRunning = false;
      final bad = ServiceFunction.fromJson({
        'id': 'bad', 'slot': 'oil_reset', 'title': 'Skips the session', 'source': 'demo', 'verified': true,
        'module': {'address': '17', 'name': 'Instrument cluster', 'tx': '714', 'rx': '77E'},
        'steps': [
          {'say': 'Write without extended session', 'req': '2E22030000', 'expect': '6E2203'},
          {'say': 'Never sent', 'req': '2E22040000', 'expect': '6E2204'},
        ],
      });
      final run = await runServiceFunction(client.session, bad);
      expect(run.success, isFalse);
      expect(run.log.map((l) => l.text), contains(startsWith('Refused: Service not supported in the active session')));
      expect(sent, contains('2E22030000'));
      expect(sent, isNot(contains('2E22040000')));
      expect(elm.oilServiceKm, 640);
      await client.disconnect();
    });

    test('pack procedures never run on the demo car; unverified never run at all', () async {
      final (client, elm) = await demoCar();
      elm.engineRunning = false;
      final pack = ServiceFunction.fromJson({
        'id': 'p', 'slot': 'oil_reset', 'title': 'x', 'source': 'manual:test', 'verified': true,
        'module': {'address': '17', 'name': 'Cluster', 'tx': '714', 'rx': '77E'},
        'steps': [{'say': 's', 'req': '1003', 'expect': '5003'}],
      });
      expect(serviceRefusal(client.session, pack), contains('real cars'));
      expect(() => runServiceFunction(client.session, pack), throwsStateError);
      final unverified = ServiceFunction.fromJson({...{'id': 'u', 'source': 'demo', 'verified': false}, 'module': {'tx': '714', 'rx': '77E'}});
      expect(serviceRefusal(client.session, unverified), contains('not marked verified'));
      await client.disconnect();
    });
  });

  test('packs carry service procedures, manual guides and specs', () {
    final pack = DataPack.parse(jsonEncode({
      'meta': {'format': 'revline-pack', 'schema': 1, 'id': 'vag', 'make': 'VAG', 'title': 'VW', 'version': '1', 'wmi': ['WVW']},
      'service': [
        {
          'id': 'cc_oil', 'slot': 'oil_reset', 'title': 'Oil reset', 'source': 'manual:CC.pdf p.12', 'verified': false,
          'models': ['an'],
          'module': {'address': '17', 'name': 'Cluster', 'tx': '714', 'rx': '77E'},
          'steps': [{'say': 'Session', 'req': '10 03', 'expect': '50 03'}],
        },
      ],
      'guides': [
        {'slot': 'epb_open', 'title': 'Replacing rear pads', 'steps': ['Switch ignition on', 'Run retract'], 'cautions': ['Chock wheels'], 'source': 'CC.pdf p.40', 'models': ['an']},
        {'slot': 'epb_open', 'title': 'Any model', 'steps': ['Generic step']},
      ],
      'specs': [
        ['Brakes', 'Rear calliper bolt', '35 Nm', 'CC.pdf p.41'],
      ],
      'maintenance': [
        {'id': 'oil', 'name': 'Change oil', 'every_mi': 10000, 'every_months': 12, 'schedule': 'MY 2014 USA', 'models': ['AN'], 'source': 'svc.pdf p.107'},
        {'id': 'brakefluid', 'name': 'Brake fluid', 'every_months': 24, 'schedule': 'MY 2014 USA', 'source': 'svc.pdf p.118'},
      ],
    }));
    final f = pack.services.single;
    expect(f.steps.single.request, '1003');
    expect(f.verified, isFalse);
    expect(pack.servicesFor('oil_reset', 'WVWBN7AN7EE512345'), hasLength(1));
    expect(pack.servicesFor('oil_reset', 'WVWZZZ3CZEE512345'), isEmpty);
    // CC manual notes only for the CC (VIN chars 7-8 "AN"); unscoped notes for every car.
    expect(pack.guidesFor('epb_open', 'WVWBN7AN7EE512345').map((g) => g.title), ['Replacing rear pads', 'Any model']);
    expect(pack.guidesFor('epb_open', 'WVWBN7AN7EE512345').first.cautions, ['Chock wheels']);
    expect(pack.guidesFor('epb_open', 'WAULFAFR4EA054648').map((g) => g.title), ['Any model']);
    expect(pack.guidesFor('epb_open', null).map((g) => g.title), ['Any model']);
    // Specs stay in the pack and searchable in core, but the reference browser doesn't list them.
    expect(pack.count(RefKind.specs), 1);
    expect(RefKind.specs.browsable, isFalse);
    expect([for (final k in RefKind.values) if (k.browsable) k], isNot(contains(RefKind.specs)));
    expect(pack.search(RefKind.specs, 'calliper').single.title, 'Rear calliper bolt: 35 Nm');
    expect(pack.maintenanceFor('WVWBN7AN7EE512345'), hasLength(2));
    expect(pack.maintenanceFor('WVWZZZ3CZEE512345').single.id, 'brakefluid');
    final oil = pack.maintenance.first.toServiceItem();
    expect(oil.intervalKm, closeTo(16093.44, 0.01));
    expect(oil.intervalMonths, 12);
    expect(oil.notes, contains('svc.pdf p.107'));
  });

  test('low battery blocks writes only: live data, codes and module scan still read at 11.4 V', () async {
    final (client, elm) = await demoCar();
    elm.engineRunning = false;
    elm.batteryVoltsOverride = 11.4;

    // Reads are never gated.
    expect(await client.session.readVoltage(), closeTo(11.4, 0.01));
    final vals = await client.readPids([pidById[0x05]!, pidById[0x0C]!]);
    expect(vals[0x05], isNotNull);
    expect(vals[0x0C]!.value, 0);
    expect(await client.readDtcs(), isNotEmpty);
    final scan = await scanUdsModules(client.session);
    expect(scan.where((m) => m.present), isNotEmpty);

    // A write is refused before anything is sent.
    sent.clear();
    final run = await runServiceFunction(client.session, demo('oil_reset'));
    expect(run.blocked, isTrue);
    expect(run.gates.firstWhere((g) => g.label.startsWith('Battery')).ok, isFalse);
    expect(sent.where((t) => t.startsWith('10') || t.startsWith('2E') || t.startsWith('31')), isEmpty);
    expect(elm.oilServiceKm, 640);

    // Back above 12 V, the same write runs.
    elm.batteryVoltsOverride = 12.4;
    expect((await runServiceFunction(client.session, demo('oil_reset'))).success, isTrue);
    expect(elm.oilServiceKm, 15000);
    await client.disconnect();
  });

  test('read-only replay of a captured draft: sends reads only and compares with the capture', () async {
    final (client, elm) = await demoCar();
    final draft = ServiceFunction.fromJson({
      'id': 'capture_oil', 'slot': 'oil_reset', 'title': 'Oil reset (captured)', 'verified': false,
      'source': 'capture:test.log', 'blocked': '',
      'module': {'address': '17', 'name': 'Instrument cluster', 'tx': '714', 'rx': '77E'},
      'steps': [
        {'say': 'Extended diagnostic session', 'req': '1003', 'expect': '5003', 'kind': 'session'},
        {'say': 'Read data 0x2203', 'req': '222203', 'expect': '622203', 'kind': 'read'},
        {'say': 'Read data 0xF187', 'req': '22F187', 'expect': '62F187', 'kind': 'read'},
        {'say': 'Write data 0x2203 = 0000', 'req': '2E22030000', 'expect': '6E2203', 'kind': 'read'},
        {'say': 'Read data 0xF1A0', 'req': '22F1A0', 'expect': '62F1A0', 'kind': 'read'},
      ],
      'captured': [
        {'t': 0, 'req': '1003', 'resp': ['5003003201F4']},
        {'t': 0.1, 'req': '222203', 'resp': ['6222030280']},
        {'t': 0.2, 'req': '22F187', 'resp': ['62F187' '3343303932303931304B']},
        {'t': 0.3, 'req': '2E22030000', 'resp': ['6E2203']},
      ],
    });
    expect(draft.isDraft, isTrue);
    expect(draft.captured[1].finalResponse, '6222030280');
    sent.clear();
    final res = await replayReads(client.session, draft);
    expect(res.map((r) => r.step.request), ['222203', '22F187', '22F1A0'], reason: 'mislabelled write never sent');
    expect(res[0].verdict, ReplayVerdict.same);
    expect(res[1].verdict, ReplayVerdict.differs);
    expect(res[2].verdict, ReplayVerdict.refused);
    expect(sent.where((t) => t.startsWith('10') || t.startsWith('2E') || t.startsWith('31')), isEmpty);
    expect(elm.oilServiceKm, 640);
    expect(elm.txHeader, '7DF');
    await client.disconnect();
  });
}
