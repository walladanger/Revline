// Uses the owner's private VAG pack if present (never committed). Skipped otherwise.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final f = File(Platform.environment['REVLINE_VAG_PACK'] ?? '/home/claude/vagpack/revline-vag.pack');

  test('real VAG pack: manual guides, specs and the MY 2014 USA schedule', () async {
    final pack = DataPack.parse(utf8.decode(gzip.decode(f.readAsBytesSync())));
    const vin = 'WVWBN7AN7EE512345';
    const audi = 'WAULFAFR4EA054648'; // the owner's 2014 A5
    for (final slot in serviceSlots) {
      expect(pack.guidesFor(slot.slot, vin), isNotEmpty, reason: 'CC manual notes for ${slot.slot}');
      expect(pack.guidesFor(slot.slot, audi), isEmpty, reason: 'CC notes never on the Audi (${slot.slot})');
    }
    expect(pack.guidesFor('epb_open', vin).first.steps,
        contains('Select the electromechanical parking brake and the function “Moving piston of parking brake motor out and in”.'));
    expect(pack.search(RefKind.specs, 'wheel bolts').single.title, contains('120 Nm'));
    expect(pack.search(RefKind.specs, 'CBFA').first.title, contains('4.6 L (4.9 qt)'));
    expect(pack.services, isEmpty, reason: 'no real procedures until verified');
    expect(pack.modelsForVin(vin).join(' '), contains('CC'), reason: 'US CC model code AN');
    expect(pack.guidesFor('readiness', vin).single.title, contains('drive cycle'));
    expect(pack.guidesFor('readiness', audi), isEmpty);
    expect(pack.modelsForVin(audi), ['A5 / S5 (8T)'], reason: 'Audi US code FR');
    expect(pack.maintenanceFor(audi), isEmpty, reason: 'CC schedule only');
    expect(RefKind.specs.browsable, isFalse, reason: 'specs kept in the pack, not shown');

    final sched = pack.maintenanceFor(vin);
    expect(sched.map((m) => m.id), containsAll(['oil', 'rotate', 'cabin', 'trans', 'air', 'plugs', 'brakefluid']));
    expect(pack.maintenanceFor('WVWZZZ3CZEE000000'), isEmpty, reason: 'CC model code only');
    final oil = sched.firstWhere((m) => m.id == 'oil');
    expect(oil.everyKm! / kmPerMile, closeTo(10000, 0.01));
    expect(oil.everyMonths, 12);

    SharedPreferences.setMockInitialValues({});
    final care = CareRepository(await SharedPreferences.getInstance(), imperial: true);
    care.recordService('oil', km: 150000, date: DateTime(2026, 9, 1));
    final before = care.items.length;
    care.applySchedule([for (final m in sched) m.toServiceItem()], label: 'Volkswagen Group · MY 2014 USA');
    final o = care.items.firstWhere((i) => i.id == 'oil');
    expect(o.lastKm, 150000, reason: 'history kept');
    expect(o.intervalKm! / kmPerMile, closeTo(10000, 0.01));
    expect(care.items.any((i) => i.id == 'coolant'), isTrue, reason: 'own items kept');
    expect(care.items.length, greaterThan(before));
    expect(care.scheduleSource, 'Volkswagen Group · MY 2014 USA');
  }, skip: !f.existsSync());
}
