import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/services/ble_transport.dart';
import 'package:universal_ble/universal_ble.dart';

const deviceId = 'AA:BB:CC:DD:EE:01';
String uuid(String short) => '0000$short-0000-1000-8000-00805f9b34fb';

/// Fake only the radio boundary; use the real BLE package and transport.
class Radio extends UniversalBlePlatform {
  Radio(this.services, this.answers);
  final List<BleService> services;
  final Map<String, String> answers;
  final writes = <(String, String, BleOutputProperty)>[];
  bool connected = false;
  bool refuseFirst = false;
  int connects = 0;
  final firstFailure = Completer<void>();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<void> connect(String deviceId, {bool autoConnect = false, Duration? connectionTimeout, ConnectionPlatformConfig? platformConfig}) async {
    connects++;
    if (refuseFirst && connects == 1) {
      firstFailure.complete();
      throw StateError('GATT refused');
    }
    connected = true;
    updateConnection(deviceId, true);
  }
  @override
  Future<void> disconnect(String deviceId) async {
    connected = false;
    updateConnection(deviceId, false);
  }
  @override
  Future<BleConnectionState> getConnectionState(String deviceId) async =>
      connected ? BleConnectionState.connected : BleConnectionState.disconnected;
  @override
  Future<List<BleService>> discoverServices(String deviceId, bool withDescriptors, {DiscoverServicesPlatformConfig? platformConfig}) async => [
        for (final service in services)
          BleService(service.uuid, [
            for (final characteristic in service.characteristics)
              BleCharacteristic.withMetaData(deviceId: deviceId, serviceId: service.uuid,
                  uuid: characteristic.uuid, properties: characteristic.properties, descriptors: characteristic.descriptors),
          ]),
      ];
  @override
  Future<int> requestMtu(String deviceId, int expectedMtu) async => 23;
  @override
  Future<void> requestConnectionPriority(String deviceId, BleConnectionPriority priority) async {}
  @override
  Future<void> setNotifiable(String deviceId, String service, String characteristic, BleInputProperty bleInputProperty) async {}
  @override
  Future<void> writeValue(String deviceId, String service, String characteristic, Uint8List value, BleOutputProperty bleOutputProperty) async {
    writes.add((characteristic, String.fromCharCodes(value), bleOutputProperty));
    final rx = answers[characteristic];
    if (rx != null) {
      scheduleMicrotask(() => updateCharacteristicValue(deviceId, rx, Uint8List.fromList('ELM327 v2.1\r>'.codeUnits), null));
    }
  }
}

BleService single({bool indicate = false, bool withoutResponse = false}) => BleService('ffe0', [
      BleCharacteristic('ffe1', [
        indicate ? CharacteristicProperty.indicate : CharacteristicProperty.notify,
        withoutResponse ? CharacteristicProperty.writeWithoutResponse : CharacteristicProperty.write,
      ], []),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an unresponsive cached pair falls back and is remembered only after handshake', () async {
    final radio = Radio([
      BleService('fff0', [
        BleCharacteristic('fff1', [CharacteristicProperty.notify], []),
        BleCharacteristic('fff2', [CharacteristicProperty.write], []),
      ]),
      single(),
    ], {uuid('ffe1'): uuid('ffe1')});
    UniversalBle.setInstance(radio);
    final saved = <String>[];
    final t = BleObdTransport(deviceId: deviceId, name: 'OBDII',
        preferredLayout: 'fff0|fff1|fff2', probeTimeout: const Duration(milliseconds: 100),
        onLayoutFound: (layout) async { saved.add(layout); });
    addTearDown(t.disconnect);
    await t.connect();
    expect(t.isConnected, isTrue);
    expect(radio.writes.first.$1, uuid('fff2'));
    expect(radio.writes.last.$1, uuid('ffe1'));
    expect(saved, isEmpty);
    await t.confirmLayout();
    expect(saved.single, '${uuid('ffe0')}|${uuid('ffe1')}|${uuid('ffe1')}');
  });

  test('a cached layout with incompatible properties is skipped', () async {
    final radio = Radio([
      BleService('fff0', [
        BleCharacteristic('fff1', [CharacteristicProperty.read], []),
        BleCharacteristic('fff2', [CharacteristicProperty.read], []),
      ]), single(),
    ], {uuid('ffe1'): uuid('ffe1')});
    UniversalBle.setInstance(radio);
    final t = BleObdTransport(deviceId: deviceId, name: 'OBDII', preferredLayout: 'fff0|fff1|fff2');
    addTearDown(t.disconnect);
    await t.connect();
    expect(radio.writes.every((write) => write.$1 == uuid('ffe1')), isTrue);
  });

  test('indications and writes without response work together', () async {
    final radio = Radio([single(indicate: true, withoutResponse: true)], {uuid('ffe1'): uuid('ffe1')});
    UniversalBle.setInstance(radio);
    final t = BleObdTransport(deviceId: deviceId, name: 'OBDII');
    addTearDown(t.disconnect);
    await t.connect();
    await t.write(Uint8List.fromList('ATZ\r'.codeUnits));
    expect(radio.writes.last.$3, BleOutputProperty.withoutResponse);
  });

  test('no answering channel fails and closes the radio without saving a layout', () async {
    final radio = Radio([single()], {});
    UniversalBle.setInstance(radio);
    var saved = false;
    final t = BleObdTransport(deviceId: deviceId, name: 'OBDII', probeTimeout: const Duration(milliseconds: 30),
        onLayoutFound: (_) async { saved = true; });
    addTearDown(t.disconnect);
    await expectLater(t.connect(), throwsStateError);
    await t.confirmLayout();
    expect(radio.connected, isFalse);
    expect(t.isConnected, isFalse);
    expect(saved, isFalse);
  });

  test('a binary dongle never receives an ASCII ELM probe', () async {
    final radio = Radio([single()], {});
    UniversalBle.setInstance(radio);
    final t = BleObdTransport(deviceId: deviceId, name: 'OBD11', isDongle: true);
    addTearDown(t.disconnect);
    await t.connect();
    expect(t.isConnected, isTrue);
    expect(radio.writes, isEmpty);
  });

  test('Cancel during retry delay does not start another radio connection', () async {
    final radio = Radio([single()], {uuid('ffe1'): uuid('ffe1')})..refuseFirst = true;
    UniversalBle.setInstance(radio);
    final t = BleObdTransport(deviceId: deviceId, name: 'OBDII');
    final opening = t.connect();
    final rejected = expectLater(opening, throwsStateError);
    await radio.firstFailure.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await t.disconnect();
    await rejected;
    expect(radio.connects, 1);
    expect(radio.connected, isFalse);
  });

}

