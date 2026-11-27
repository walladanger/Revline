import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/data/services/platform/io_bits_io.dart';
import 'package:revline/data/services/usb_otg.dart';
import 'package:revline/ui/features/connect/transport_specs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A Wi-Fi ELM327 on localhost: answers like the demo car, one client at a time.
Future<ServerSocket> fakeWifiAdapter() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((client) {
    final elm = DemoElm327();
    final line = StringBuffer();
    client.listen((data) {
      for (final b in data) {
        if (b == 0x0D) {
          final cmd = line.toString();
          line.clear();
          client.add(ascii.encode('${cmd.trim().isEmpty ? '' : elm.handle(cmd)}\r>'));
        } else if (b != 0x0A) {
          line.writeCharCode(b);
        }
      }
    }, onError: (Object _) {}, onDone: client.destroy);
  });
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Wi-Fi', () {
    test('candidates: gateway first, then the phone subnet, then the usual defaults, no repeats', () {
      final c = wifiCandidates(gateway: '192.168.0.10', localAddresses: ['192.168.0.5']);
      expect(c.first, ('192.168.0.10', 35000));
      expect(c.take(3), [('192.168.0.10', 35000), ('192.168.0.10', 23), ('192.168.0.10', 3333)]);
      expect(c, contains(('192.168.0.1', 35000)));
      expect(c, contains(('192.168.4.1', 35000)));
      expect(c, contains(('192.168.80.1', 3333)));
      expect(c.toSet().length, c.length);
      expect(c, isNot(contains(('192.168.0.5', 35000)))); // never probe ourselves
    });

    test('finder reports the adapter that answers ATI and skips dead addresses', () async {
      final server = await fakeWifiAdapter();
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = closed.port;
      await closed.close();
      final found = await findWifiAdapters(candidates: [
        ('127.0.0.1', deadPort),
        ('127.0.0.1', server.port),
      ], connectTimeout: const Duration(milliseconds: 300));
      expect(found, hasLength(1));
      expect(found.single.port, server.port);
      expect(found.single.reply, contains('ELM327'));
      await server.close();
    });

    test('a full session runs over the Wi-Fi transport', () async {
      final server = await fakeWifiAdapter();
      final v = VehicleRepository();
      await v.connect(TransportSpec('Wi-Fi test', () => createWifiTransport('127.0.0.1', server.port)));
      expect(v.state, ConnState.connected, reason: v.error ?? '');
      expect(v.transportKind, TransportKind.wifi);
      await v.disconnect();
      await server.close();
    });

    test('nothing listening gives an actionable message', () async {
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      final v = VehicleRepository();
      await v.connect(TransportSpec('Wi-Fi test', () => createWifiTransport('127.0.0.1', port)));
      expect(v.state, ConnState.failed);
      expect(v.error, contains('No adapter answered'));
    });
  });

  group('serial (USB / Bluetooth COM)', () {
    test('speed is detected, shown while probing, and remembered for the next connect', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final v = VehicleRepository();
      final statuses = <String>[];
      v.addListener(() => statuses.add(v.status));
      DemoSerialLink? last;
      final spec = serialSpec(
        label: 'USB test',
        rememberKey: 'usb:1a86:7523',
        link: () => last = DemoSerialLink(adapterBaud: 115200, latency: const Duration(milliseconds: 1)),
        kind: TransportKind.usb,
        repo: v,
        prefs: prefs,
      );
      await v.connect(spec);
      expect(v.state, ConnState.connected, reason: v.error ?? '');
      expect(v.transportKind, TransportKind.usb);
      expect(prefs.getInt('baud:usb:1a86:7523'), 115200);
      expect(statuses.any((s) => s.contains('Finding adapter speed')), isTrue);
      await v.disconnect();

      // Second time: the remembered speed goes first, no probing through 38400.
      await v.connect(spec);
      expect(v.state, ConnState.connected);
      expect(last!.baudHistory.first, 115200);
      await v.disconnect();
    });

    test('a fixed speed from the options is used as is', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final v = VehicleRepository();
      DemoSerialLink? link;
      await v.connect(serialSpec(
        label: 'COM6',
        rememberKey: 'bt:AA:BB',
        link: () => link = DemoSerialLink(adapterBaud: 38400, latency: const Duration(milliseconds: 1)),
        kind: TransportKind.bluetoothClassic,
        repo: v,
        prefs: prefs,
        baud: 38400,
      ));
      expect(v.state, ConnState.connected);
      expect(link!.baudHistory, [38400]);
      expect(prefs.getInt('baud:bt:AA:BB'), isNull);
      await v.disconnect();
    });

    test('unplugging mid-session starts the reconnect loop', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final v = VehicleRepository();
      DemoSerialLink? link;
      await v.connect(serialSpec(
        label: 'USB test',
        rememberKey: 'k',
        link: () => link = DemoSerialLink(latency: const Duration(milliseconds: 1)),
        kind: TransportKind.usb,
        repo: v,
        prefs: prefs,
        baud: 38400,
      ));
      expect(v.state, ConnState.connected);
      link!.unplug();
      final end = DateTime.now().add(const Duration(seconds: 5));
      while (v.state == ConnState.connected && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(v.state, anyOf(ConnState.reconnecting, ConnState.connected));
      expect(v.reconnectAttempt + v.reconnects, greaterThan(0));
      await v.disconnect();
    });
  });

  group('USB OTG bridge (Dart side, native mocked)', () {
    const method = MethodChannel('revline/usb');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(method, null));

    test('device list maps fields, sorts serial adapters first, keys survive replug', () async {
      messenger.setMockMethodCallHandler(method, (call) async {
        if (call.method == 'list') {
          return [
            {'id': '/dev/bus/usb/001/003', 'vid': 0x046D, 'pid': 0xC52B, 'product': 'USB Receiver', 'chip': '', 'supported': false, 'permitted': false},
            {
              'id': '/dev/bus/usb/001/004',
              'vid': 0x0403,
              'pid': 0x6001,
              'product': 'FT232R USB UART',
              'serial': 'A50285BI',
              'chip': 'FTDI',
              'supported': true,
              'permitted': true,
            },
          ];
        }
        return null;
      });
      final l = await UsbOtg.list();
      expect(l.first.label, 'FT232R USB UART');
      expect(l.first.vidPid, '0403:6001');
      expect(l.first.rememberKey, 'otg:0403:6001:A50285BI');
      expect(l.first.likelyObd, isTrue);
      expect(l.last.supported, isFalse);
    });

    test('open asks for permission when needed and refuses non-serial devices', () async {
      final calls = <String>[];
      var permitted = false;
      messenger.setMockMethodCallHandler(method, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'list':
            return [
              {'id': '/dev/bus/usb/001/007', 'vid': 0x1A86, 'pid': 0x7523, 'chip': 'WCH CH340', 'supported': true, 'permitted': permitted},
            ];
          case 'requestPermission':
            return false; // user tapped Deny
        }
        return null;
      });
      final dev = (await UsbOtg.list()).single;
      final link = UsbOtgLink(dev);
      await expectLater(link.open(38400), throwsA(isA<StateError>().having((e) => e.message, 'msg', contains('not allowed'))));
      expect(calls, containsAllInOrder(['list', 'list', 'requestPermission']));
      expect(link.isOpen, isFalse);
      permitted = true;
    });
  });
}
