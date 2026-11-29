import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/models/garage_car.dart';
import 'package:revline/data/repositories/care_repository.dart';
import 'package:revline/data/repositories/garage_repository.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/reminder_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The demo ECU behind a "real" Bluetooth adapter, so the garage treats it as
/// an owner's car (VIN WVWBN7AN7EE512345, a 2014 VW CC).
class _RealCar implements ObdTransport {
  _RealCar() : _d = DemoTransport(latency: const Duration(milliseconds: 1));
  final DemoTransport _d;
  @override
  TransportKind get kind => TransportKind.ble;
  @override
  String get name => 'vLinker MC+';
  @override
  Stream<Uint8List> get incoming => _d.incoming;
  @override
  bool get isConnected => _d.isConnected;
  @override
  Future<void> get done => _d.done;
  @override
  Future<void> connect() => _d.connect();
  @override
  Future<void> write(Uint8List data) => _d.write(data);
  @override
  Future<void> disconnect() => _d.disconnect();
}

const ccVin = DemoElm327.vin;

Future<void> _connect(VehicleRepository v, GarageRepository g, {bool real = false}) async {
  await v.connect(TransportSpec(real ? 'vLinker MC+' : 'Demo car',
      () => real ? _RealCar() : DemoTransport(latency: const Duration(milliseconds: 1))));
  for (var i = 0; i < 300 && g.connectedId == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 300 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('migration of the single pre-garage schedule', () {
    test('goes to the last connected car', () async {
      SharedPreferences.setMockInitialValues({
        'odoKm': 150000.0,
        'odoAt': '2026-11-01T10:00:00.000',
        'odoSrc': 'car',
        'careItems': jsonEncode([
          const ServiceItem(id: 'oil', name: 'Oil', intervalKm: 16000).copyWith(lastKm: 140000).toJson(),
        ]),
        'careScheduleSource': 'Audi · MY 2014',
        'lastVin': 'WAULFAFR4EA054648',
      });
      final prefs = await SharedPreferences.getInstance();
      final g = GarageRepository(prefs);
      expect(g.cars, hasLength(1));
      final car = g.loaded!;
      expect(car.id, 'WAULFAFR4EA054648');
      expect(car.vin, 'WAULFAFR4EA054648');
      expect(car.placeholder, isFalse);
      expect(car.care.odometerKm, 150000);
      expect(car.care.odometerSource, 'car');
      expect(car.care.items.single.lastKm, 140000);
      expect(car.care.scheduleSource, 'Audi · MY 2014');
      expect(car.title(), 'Audi', reason: 'make from the VIN until a pack names the model');
      expect(car.title(packModel: 'A5 / S5 (8T) (2008 >)'), 'Audi A5 / S5 (8T)');
      expect(g.migratedCarId, car.id);
      expect(prefs.getString('careItems'), isNotNull, reason: 'old keys left alone');

      // Next start reads the garage, not the old keys.
      final again = GarageRepository(prefs);
      expect(again.cars.single.care.odometerKm, 150000);
    });

    test('becomes "My car" when the last car was the demo or unknown', () async {
      SharedPreferences.setMockInitialValues({'odoKm': 1000.0, 'lastVin': ccVin});
      final g = GarageRepository(await SharedPreferences.getInstance());
      expect(g.loaded!.placeholder, isTrue);
      expect(g.loaded!.title(), 'My car');
    });

    test('a fresh install starts with an empty garage', () async {
      SharedPreferences.setMockInitialValues({});
      final g = GarageRepository(await SharedPreferences.getInstance());
      expect(g.cars, isEmpty);
      expect(g.loaded, isNull);
    });
  });

  group('per-car Care', () {
    test('Care follows the loaded car; each car keeps its own', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final care = CareRepository(prefs, imperial: true);
      final g = care.garage;
      expect(care.items, isNotEmpty, reason: 'defaults with an empty garage');
      expect(care.odometerKm, isNull);

      final a = g.addManual(nickname: 'Daily', make: 'Audi', model: 'A5', year: 2014, odometerKm: 190000);
      expect(g.loadedId, a.id);
      expect(care.odometerKm, 190000);
      care.recordService('oil', km: 185000, date: DateTime(2026, 10, 1));

      final b = g.addManual(vin: 'wvw-bn7an7ee512345 ', odometerKm: 80000);
      expect(b.id, ccVin, reason: 'VIN cleaned and used as the id');
      expect(g.loadedId, b.id);
      expect(care.odometerKm, 80000);
      expect(care.items.firstWhere((i) => i.id == 'oil').lastKm, isNull, reason: "B has none of A's history");

      g.load(a.id);
      expect(care.odometerKm, 190000);
      expect(care.items.firstWhere((i) => i.id == 'oil').lastKm, 185000);

      // Saved and read back.
      final again = GarageRepository(prefs);
      expect(again.cars, hasLength(2));
      expect(again.loadedId, a.id);
      expect(again.byId(a.id)!.nickname, 'Daily');
      expect(again.byId(b.id)!.care.odometerKm, 80000);
    });

    test('editing Care with an empty garage makes a "My car" placeholder', () async {
      SharedPreferences.setMockInitialValues({});
      final care = CareRepository(await SharedPreferences.getInstance());
      care.setOdometer(12345);
      expect(care.garage.cars.single.placeholder, isTrue);
      expect(care.odometerKm, 12345);
    });

    test('adding a VIN that is already in the garage updates that car', () async {
      SharedPreferences.setMockInitialValues({});
      final g = GarageRepository(await SharedPreferences.getInstance());
      g.addManual(vin: ccVin, nickname: 'CC');
      g.addManual(vin: ccVin, nickname: 'The CC');
      expect(g.cars.single.nickname, 'The CC');
    });

    test('open panels: one or two cars open, three or more minimised, choices kept', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final g = GarageRepository(prefs);
      final a = g.addManual(nickname: 'A');
      final b = g.addManual(nickname: 'B');
      expect(g.isOpen(a.id) && g.isOpen(b.id), isTrue);
      final c = g.addManual(nickname: 'C');
      expect([g.isOpen(a.id), g.isOpen(b.id), g.isOpen(c.id)], [false, false, false]);
      g.setOpen(b.id, true);
      expect(GarageRepository(prefs).isOpen(b.id), isTrue, reason: 'remembered');
      g.setAllOpen(true);
      expect(g.cars.every((x) => g.isOpen(x.id)), isTrue);
    });
  });

  group('following the connection', () {
    test('the demo is added, loaded and its data kept after disconnecting', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final g = GarageRepository(prefs)..autoReadDelay = const Duration(milliseconds: 10);
      final v = VehicleRepository();
      g.attach(v);

      await _connect(v, g);
      final car = g.connected!;
      expect(car.demo, isTrue);
      expect(car.id, 'demo-$ccVin');
      expect(g.loadedId, car.id);
      expect(car.snapshot.ecuName, isNotNull);
      expect(car.snapshot.adapter, 'Demo car');
      expect(car.snapshot.readiness, isNotNull);

      // Codes are read once on their own.
      await _until(() => car.snapshot.dtcs != null);
      expect(car.snapshot.dtcs, isNotEmpty, reason: 'the demo car has codes');
      expect(car.snapshot.codesAt, isNotNull);

      await v.disconnect();
      expect(g.connectedId, isNull);
      expect(car.lastSeen, isNotNull);

      // Everything survives a restart.
      final again = GarageRepository(prefs);
      final saved = again.byId(car.id)!;
      expect(saved.snapshot.dtcs!.map((d) => d.code), car.snapshot.dtcs!.map((d) => d.code));
      expect(saved.snapshot.readiness!.monitors.length, car.snapshot.readiness!.monitors.length);
      expect(saved.snapshot.ecuName, car.snapshot.ecuName);
      expect(saved.demo, isTrue);
      expect(again.loadedId, car.id);
    });

    test('a real car takes over the "My car" placeholder and its Care', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final care = CareRepository(prefs, imperial: true);
      final g = care.garage..autoReadCodes = false;
      care.setOdometer(120000);
      final placeholder = g.loaded!;
      final v = VehicleRepository();
      g.attach(v);

      await _connect(v, g, real: true);
      expect(g.cars, hasLength(1));
      expect(g.connected, same(placeholder));
      expect(placeholder.vin, ccVin);
      expect(placeholder.placeholder, isFalse);
      expect(care.odometerKm, 120000);
      await v.disconnect();
    });

    test('the demo never takes over the placeholder', () async {
      SharedPreferences.setMockInitialValues({});
      final care = CareRepository(await SharedPreferences.getInstance());
      final g = care.garage..autoReadCodes = false;
      care.setOdometer(5000);
      final v = VehicleRepository();
      g.attach(v);
      await _connect(v, g);
      expect(g.cars, hasLength(2));
      expect(g.connected!.demo, isTrue);
      expect(g.byId(g.cars.first.id)!.placeholder, isTrue);
      await v.disconnect();
    });

    test('a car added by hand with its VIN is found when it connects', () async {
      SharedPreferences.setMockInitialValues({});
      final g = GarageRepository(await SharedPreferences.getInstance())..autoReadCodes = false;
      final other = g.addManual(nickname: 'Truck');
      final cc = g.addManual(vin: ccVin, nickname: 'CC', odometerKm: 1000);
      g.load(other.id);
      final v = VehicleRepository();
      g.attach(v);
      await _connect(v, g, real: true);
      expect(g.connectedId, cc.id);
      expect(g.loadedId, cc.id, reason: 'connecting loads the car');
      expect(g.cars, hasLength(2));
      expect(cc.snapshot.adapter, 'vLinker MC+');
      expect(cc.snapshot.link, isNotNull);
      await v.disconnect();
    });

    test('a new connection does not reuse the last car\'s VIN', () async {
      final v = VehicleRepository();
      await v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      await _until(() => v.identityRead);
      expect(v.vin, ccVin);
      await v.disconnect();
      expect(v.vin, ccVin, reason: 'still readable after disconnecting');
      final next = v.connect(TransportSpec('Demo car', () => DemoTransport(latency: const Duration(milliseconds: 1))));
      await _until(() => v.state == ConnState.connecting);
      expect(v.vin, isNull);
      expect(v.identityRead, isFalse);
      await next;
      await v.disconnect();
    });
  });

  test('a removed car takes its data with it; the next car is loaded', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final g = GarageRepository(prefs);
    final a = g.addManual(nickname: 'A');
    final b = g.addManual(nickname: 'B');
    g.remove(b.id);
    expect(g.loadedId, a.id);
    expect(GarageRepository(prefs).cars.map((c) => c.id), [a.id]);
  });

  test('an unreadable garage is kept as a backup, not lost', () async {
    SharedPreferences.setMockInitialValues({'garage': '{not json'});
    final prefs = await SharedPreferences.getInstance();
    final g = GarageRepository(prefs);
    expect(g.loadError, isNotNull);
    expect(prefs.getString('garage.corrupt'), '{not json');
  });

  test('snapshot JSON round trip, and one bad part does not lose the rest', () {
    final s = CarSnapshot(
      ecuName: 'ECM',
      dtcs: [Dtc('P0300', DtcKind.stored)],
      codesAt: DateTime(2026, 11, 28),
      readiness: MonitorStatus(milOn: true, dtcCount: 1, isDiesel: false, monitors: {'Misfire': (true, true)}),
      readinessAt: DateTime(2026, 11, 28),
    );
    final j = jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;
    final back = CarSnapshot.fromJson(j);
    expect(back.dtcs!.single.code, 'P0300');
    expect(back.readiness!.milOn, isTrue);
    j['readiness'] = {'monitors': 'garbage'};
    final partial = CarSnapshot.fromJson(j);
    expect(partial.readiness, isNull);
    expect(partial.dtcs!.single.code, 'P0300');
  });

  test('reminders: per car, and the migrated car keeps its old state', () async {
    SharedPreferences.setMockInitialValues({'careNotified': jsonEncode({'oil': 'overdue'})});
    final prefs = await SharedPreferences.getInstance();
    final r = ReminderService(prefs);
    final now = DateTime.now();
    GarageCar car(String id, double odo) => GarageCar(
          id: id,
          care: CarCare(odometerKm: odo, items: [
            ServiceItem(id: 'oil', name: 'Oil', intervalKm: 10000, lastKm: 0, lastDate: now),
          ]),
        );
    await r.check([car('A', 12000), car('B', 9500)], DistanceUnit.km, enabled: false, migratedCarId: 'A');
    final state = Map<String, String>.from(jsonDecode(prefs.getString('careNotified')!) as Map);
    expect(state, {'A/oil': 'overdue', 'B/oil': 'dueSoon'});
  });
}
