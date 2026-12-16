import 'dart:async';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

/// A dongle transport that decodes each written frame and answers with canned
/// command responses, so the session and adaptation layers can be exercised
/// without hardware.
class _FakeDongle implements ObdTransport {
  _FakeDongle(this.handle);

  final List<List<int>> Function(List<int> command) handle;
  final _in = StreamController<Uint8List>.broadcast();
  final requests = <List<int>>[];
  bool _connected = true;

  @override
  TransportKind get kind => TransportKind.ble;

  @override
  String get name => 'fake dongle';

  @override
  Stream<Uint8List> get incoming => _in.stream;

  @override
  bool get isConnected => _connected;

  @override
  Future<void> get done => Completer<void>().future;

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {
    _connected = false;
    await _in.close();
  }

  @override
  Future<void> write(Uint8List data) async {
    final raws = ObdFrameAssembler().feed(data);
    if (raws.isEmpty) return;
    final decoded = obdDecodeFrame(raws.first);
    if (decoded == null) return;
    final command = decoded.payload.toList();
    // SendRequest carries `21 <len_lo> <len_hi> <request>`; SetProtocol and
    // IoControl are passed through unchanged.
    final request =
        command.isNotEmpty && command[0] == 0x21 ? command.sublist(3) : command;
    requests.add(request);
    for (final reply in handle(request)) {
      _in.add(obdFrame(reply, seed: 0x80));
    }
  }
}

/// Wrap a diagnostic payload in a successful SendRequest command response.
List<int> _sendOk(List<int> data) =>
    [0x21, 0x00, data.length & 0xFF, (data.length >> 8) & 0xFF, ...data];

/// Build a session on a fake dongle, already attached to the reply stream.
DongleSession _session(_FakeDongle transport) =>
    DongleSession(transport)..attach();

void main() {
  group('DataObjectSpec', () {
    test('decodes an unsigned byte', () {
      const spec = DataObjectSpec(name: 'Byte', bitLength: 8);
      final v = spec.decode([0x2A]);
      expect(v.raw, 0x2A);
      expect(v.value, 42);
    });

    test('applies factor and offset', () {
      const spec = DataObjectSpec(
        name: 'Temperature',
        bitLength: 8,
        factor: 0.25,
        offset: -40,
        unit: '°C',
      );
      final v = spec.decode([80]);
      expect(v.value, -20);
      expect(v.toString(), '-20 °C');
    });

    test('decodes a signed byte', () {
      const spec = DataObjectSpec(name: 'Delta', bitLength: 8, signed: true);
      expect(spec.decode([0xFE]).value, -2);
      expect(spec.decode([0x7F]).value, 127);
    });

    test('decodes a field spanning two bytes', () {
      const spec = DataObjectSpec(name: 'Nibble pair', bitOffset: 4, bitLength: 8);
      final v = spec.decode([0x0A, 0xB0]);
      expect(v.raw, 0xAB);
      expect(v.value, 171);
    });

    test('decodes a single bit', () {
      const spec = DataObjectSpec(name: 'Flag', bitOffset: 3, bitLength: 1);
      expect(spec.decode([0x10]).value, 1);
      expect(spec.decode([0x00]).value, 0);
    });

    test('encodes into a fresh payload', () {
      const spec = DataObjectSpec(name: 'Nibble pair', bitOffset: 4, bitLength: 8);
      expect(spec.encode(0xAB, 2), equals([0x0A, 0xB0]));
    });

    test('writeInto leaves neighbouring bits untouched', () {
      const spec = DataObjectSpec(name: 'Nibble pair', bitOffset: 4, bitLength: 8);
      final payload = [0xF0, 0x0F];
      spec.writeInto(payload, 0xAB);
      expect(payload, equals([0xFA, 0xBF]));
      expect(spec.decode(payload).value, 0xAB);
    });

    test('round-trips a scaled signed value', () {
      const spec = DataObjectSpec(
        name: 'Offset',
        bitOffset: 8,
        bitLength: 8,
        signed: true,
        factor: 0.5,
      );
      final payload = spec.encode(-3, 2);
      expect(spec.decode(payload).value, -3);
    });

    test('rejects a value outside the raw bit range', () {
      const spec = DataObjectSpec(name: 'Nibble', bitLength: 4);
      expect(() => spec.encode(16, 1), throwsRangeError);
      expect(() => spec.encode(-1, 1), throwsRangeError);
    });

    test('rejects a payload that is too short', () {
      const spec = DataObjectSpec(name: 'Wide', bitOffset: 4, bitLength: 12);
      expect(spec.byteLength, 2);
      expect(() => spec.decode([0x00]), throwsRangeError);
    });

    test('renders value texts', () {
      const spec = DataObjectSpec(
        name: 'Mode',
        bitLength: 2,
        valueTexts: {0: 'Off', 1: 'Comfort', 2: 'Auto'},
      );
      expect(spec.decode([0x40]).toString(), 'Comfort');
      expect(spec.decode([0xC0]).toString(), '3');
    });
  });

  group('DongleVag adaptations', () {
    const entry = AdaptationEntry(
      module: '09',
      did: 0x0601,
      spec: DataObjectSpec(name: 'Delay', bitLength: 8),
    );

    test('reads a channel with 22 <did>', () async {
      final transport = _FakeDongle(
        (_) => [_sendOk([0x62, 0x06, 0x01, 0x2A])],
      );
      final vag = DongleVag(_session(transport));

      final value = await vag.readAdaptation(entry);

      expect(value.name, 'Delay');
      expect(value.value.value, 42);
      expect(value.didHex, '0x0601');
      expect(transport.requests.single, equals([0x22, 0x06, 0x01]));
    });

    test('writes one field with read-modify-write', () async {
      final transport = _FakeDongle((cmd) {
        if (cmd[0] == 0x22) return [_sendOk([0x62, 0x06, 0x01, 0xF0, 0x0F])];
        return [_sendOk([0x6E, 0x06, 0x01])];
      });
      final vag = DongleVag(_session(transport));

      const wide = AdaptationEntry(
        module: '09',
        did: 0x0601,
        spec: DataObjectSpec(name: 'Field', bitOffset: 4, bitLength: 8),
      );
      final ok = await vag.writeAdaptation(wide, 0xAB);

      expect(ok, isTrue);
      expect(transport.requests, hasLength(2));
      expect(transport.requests[0], equals([0x22, 0x06, 0x01]));
      expect(
        transport.requests[1],
        equals([0x2E, 0x06, 0x01, 0xFA, 0xBF]),
      );
    });

    test('refuses to write a read-only field', () async {
      final transport = _FakeDongle((_) => const []);
      final vag = DongleVag(_session(transport));

      const ro = AdaptationEntry(
        module: '09',
        did: 0x0601,
        spec: DataObjectSpec(name: 'Counter', bitLength: 8, readOnly: true),
      );

      await expectLater(
        vag.writeAdaptation(ro, 1),
        throwsA(isA<StateError>()),
      );
      expect(transport.requests, isEmpty);
    });

    test('reads several fields from one identifier in a single request',
        () async {
      final transport = _FakeDongle(
        (_) => [_sendOk([0x62, 0x06, 0x01, 0x11, 0x22])],
      );
      final vag = DongleVag(_session(transport));

      const first = AdaptationEntry(
        module: '09',
        did: 0x0601,
        spec: DataObjectSpec(name: 'First', bitLength: 8),
      );
      const second = AdaptationEntry(
        module: '09',
        did: 0x0601,
        spec: DataObjectSpec(name: 'Second', bitOffset: 8, bitLength: 8),
      );

      final values = await vag.readAdaptations([first, second]);

      expect(transport.requests, hasLength(1));
      expect(values.map((v) => v.value.value), equals([0x11, 0x22]));
    });

    test('scanDataIdentifiers keeps only positive replies', () async {
      final transport = _FakeDongle((cmd) {
        final did = (cmd[1] << 8) | cmd[2];
        if (did == 0x0600) return [_sendOk([0x62, 0x06, 0x00, 0xAA, 0xBB])];
        return [_sendOk([0x7F, 0x22, 0x31])];
      });
      final vag = DongleVag(_session(transport));

      final found = await vag.scanDataIdentifiers(
        from: 0x0600,
        to: 0x0603,
        timeout: const Duration(milliseconds: 200),
      );

      expect(transport.requests, hasLength(4));
      expect(found.keys, equals([0x0600]));
      expect(found[0x0600], equals([0xAA, 0xBB]));
    });

    test('scanDataIdentifiers honours the include filter', () async {
      final transport = _FakeDongle(
        (_) => [_sendOk([0x62, 0x06, 0x02, 0x01])],
      );
      final vag = DongleVag(_session(transport));

      await vag.scanDataIdentifiers(
        from: 0x0600,
        to: 0x0603,
        timeout: const Duration(milliseconds: 200),
        include: (did) => did.isEven,
      );

      expect(transport.requests, hasLength(2));
      expect(transport.requests.map((c) => (c[1] << 8) | c[2]),
          equals([0x0600, 0x0602]));
    });

    test('securityAccess computes the key from the seed', () async {
      final transport = _FakeDongle((cmd) {
        if (cmd[0] != 0x27) return const [];
        if (cmd[1] == 0x01) return [_sendOk([0x67, 0x01, 0x12, 0x34])];
        return [_sendOk([0x67, 0x02])];
      });
      final vag = DongleVag(_session(transport));

      final ok = await vag.securityAccess(
        (seed) => [for (final b in seed) b ^ 0xFF],
      );

      expect(ok, isTrue);
      expect(transport.requests, hasLength(2));
      expect(transport.requests[0], equals([0x27, 0x01]));
      expect(transport.requests[1], equals([0x27, 0x02, 0xED, 0xCB]));
    });

    test('securityAccess treats an all-zero seed as already unlocked', () async {
      final transport = _FakeDongle(
        (_) => [_sendOk([0x67, 0x01, 0x00, 0x00])],
      );
      final vag = DongleVag(_session(transport));

      final ok = await vag.securityAccess((_) => fail('key must not be sent'));

      expect(ok, isTrue);
      expect(transport.requests, hasLength(1));
    });

    test('enterExtendedSession sends 10 03', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x50, 0x03])]);
      final vag = DongleVag(_session(transport));

      expect(await vag.enterExtendedSession(), isTrue);
      expect(transport.requests.single, equals([0x10, 0x03]));
    });

    test('enterDefaultSession sends 10 01', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x50, 0x01])]);
      final vag = DongleVag(_session(transport));

      expect(await vag.enterDefaultSession(), isTrue);
      expect(transport.requests.single, equals([0x10, 0x01]));
    });

    test('ioControl activates an actuator with 2F <did> 01', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x6F, 0x06, 0x01, 0x01])]);
      final vag = DongleVag(_session(transport));

      expect(await vag.ioControl(0x0601, true), isTrue);
      expect(transport.requests.single, equals([0x2F, 0x06, 0x01, 0x01]));
    });

    test('ioControl deactivates with 2F <did> 00', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x6F, 0x06, 0x01, 0x00])]);
      final vag = DongleVag(_session(transport));

      expect(await vag.ioControl(0x0601, false), isTrue);
      expect(transport.requests.single, equals([0x2F, 0x06, 0x01, 0x00]));
    });

    test('ioControl throws on a negative response', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x7F, 0x2F, 0x31])]);
      final vag = DongleVag(_session(transport));

      expect(() => vag.ioControl(0x0601, true), throwsA(isA<DongleNegativeResponse>()));
    });

    test('startRoutine sends 31 01 <routineId> <params>', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x71, 0x01, 0x02, 0x03, 0x00])]);
      final vag = DongleVag(_session(transport));

      final result = await vag.startRoutine(0x0203, [0xAA]);

      expect(transport.requests.single, equals([0x31, 0x01, 0x02, 0x03, 0xAA]));
      expect(result, equals([0x00]));
    });

    test('stopRoutine sends 31 02 <routineId>', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x71, 0x02, 0x02, 0x03])]);
      final vag = DongleVag(_session(transport));

      await vag.stopRoutine(0x0203);

      expect(transport.requests.single, equals([0x31, 0x02, 0x02, 0x03]));
    });

    test('routineResults sends 31 03 <routineId> and returns the result record', () async {
      final transport = _FakeDongle(
        (_) => [_sendOk([0x71, 0x03, 0x02, 0x03, 0x01, 0x2A])],
      );
      final vag = DongleVag(_session(transport));

      final result = await vag.routineResults(0x0203);

      expect(transport.requests.single, equals([0x31, 0x03, 0x02, 0x03]));
      expect(result, equals([0x01, 0x2A]));
    });

    test('routineControl throws on a negative response', () async {
      final transport = _FakeDongle((_) => [_sendOk([0x7F, 0x31, 0x22])]);
      final vag = DongleVag(_session(transport));

      expect(
        () => vag.startRoutine(0x0203),
        throwsA(isA<DongleNegativeResponse>()),
      );
    });
  });
}
