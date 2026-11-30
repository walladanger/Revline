import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:serial_ffi/serial_ffi.dart';
import 'package:test/test.dart';

import 'pty.dart';

void main() {
  group('real tty (Linux pty)', skip: Platform.isLinux ? false : 'needs Linux', () {
    late PtyAdapter adapter;
    tearDown(() => adapter.close());

    test('opens, sets speed, and the adapter sees it', () async {
      adapter = PtyAdapter()..start();
      final link = FfiSerialLink(adapter.slavePath);
      await link.open(115200);
      expect(link.isOpen, isTrue);
      expect(adapter.slaveBaud, 115200);
      await link.setBaud(38400);
      expect(adapter.slaveBaud, 38400);
      await link.close();
      expect(link.isOpen, isFalse);
    });

    test('K-line: 10400 baud (no termios code) and break', () async {
      adapter = PtyAdapter()..start();
      final link = FfiSerialLink(adapter.slavePath);
      await link.open(10400);
      expect(adapter.slaveSpeed2, 10400);
      await link.setBreak(true);
      await link.setBreak(false);
      await link.setBaud(9600);
      expect(adapter.slaveBaud, 9600);
      await link.setBaud(10400);
      expect(adapter.slaveSpeed2, 10400);
      await link.close();
    });

    test('round trip at the right speed', () async {
      adapter = PtyAdapter()..start();
      final link = FfiSerialLink(adapter.slavePath);
      await link.open(38400);
      final got = <int>[];
      final sub = link.incoming.listen(got.addAll);
      await link.write(Uint8List.fromList(ascii.encode('ATI\r')));
      final end = DateTime.now().add(const Duration(seconds: 2));
      while (!got.contains(0x3E) && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(latin1.decode(got), contains('ELM327'));
      await sub.cancel();
      await link.close();
    });

    test('auto speed + full OBD session over a real tty', () async {
      adapter = PtyAdapter(adapterBaud: 115200)..start();
      int? remembered;
      final t = SerialObdTransport(FfiSerialLink(adapter.slavePath),
          name: 'pty', onBaudFound: (b) => remembered = b);
      final client = ObdClient(t);
      final info = await client.connect();
      expect(t.activeBaud, 115200);
      expect(remembered, 115200);
      expect(adapter.speedsSeen.first, 38400); // tried the common speed first
      expect(info.version, contains('ELM327'));
      expect(info.protocolText, contains('15765'));
      final r = await client.readPids([pidById[0x0C]!, pidById[0x0D]!, pidById[0x05]!]);
      expect(r.keys, containsAll([0x0C, 0x0D, 0x05]));
      final vin = await client.readVin();
      expect(vin, DemoElm327.vin);
      await client.disconnect();
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('speed detection logs each try', () async {
      adapter = PtyAdapter(adapterBaud: 115200)..start();
      final got = <LogRecord>[];
      final sub = Logger.root.onRecord.listen(got.add);
      Logger.root.level = Level.FINE;
      addTearDown(() => Logger.root.level = Level.INFO);
      final t = SerialObdTransport(FfiSerialLink(adapter.slavePath), name: 'pty');
      try {
        await t.connect();
        await t.disconnect();
      } finally {
        await sub.cancel();
      }
      final msgs = got.where((r) => r.loggerName == 'revline.serial').map((r) => r.message).toList();
      final tries = msgs.indexOf('try 38400 baud: no answer');
      final ans = msgs.indexOf('try 115200 baud: answered');
      final using = msgs.indexOf('using 115200 baud');
      expect(tries, greaterThanOrEqualTo(0), reason: '$msgs');
      expect(ans, greaterThan(tries));
      expect(using, greaterThan(ans));
      expect(msgs.any((m) => m.startsWith('open ${adapter.slavePath} @ ')), isTrue);
      expect(msgs, contains('close ${adapter.slavePath}'));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('pulling the plug completes closed and done', () async {
      adapter = PtyAdapter()..start();
      final link = FfiSerialLink(adapter.slavePath);
      final t = SerialObdTransport(link, name: 'pty', baud: 38400);
      await t.connect();
      adapter.close();
      await t.done.timeout(const Duration(seconds: 3));
      expect(t.isConnected, isFalse);
      expect(link.closeReason, isNotNull);
    });

    test('a missing port explains itself', () async {
      adapter = PtyAdapter()..start();
      final link = FfiSerialLink('/dev/ttyUSB_not_here');
      await expectLater(
          link.open(38400), throwsA(isA<PortOpenFailed>().having((e) => e.reason, 'reason', contains('no such port'))));
    });

    test('a non-serial file is refused', () async {
      adapter = PtyAdapter()..start();
      final f = File('${Directory.systemTemp.createTempSync('rl').path}/plain')..writeAsStringSync('x');
      await expectLater(FfiSerialLink(f.path).open(38400), throwsA(isA<PortOpenFailed>()));
    });
  });

  // Real sysfs names contain ':' (e.g. 1-1:1.0), which Windows does not allow in
  // file names, and the fake tree also needs symlinks; the parser is
  // Linux-only, so this runs on Linux and macOS.
  group('Linux listing (fake sysfs)', skip: Platform.isWindows ? 'fake sysfs names use ":", not allowed on Windows' : false, () {
    test('finds USB and rfcomm ports with USB details, skips ttyS', () {
      final root = Directory.systemTemp.createTempSync('sysfs');
      final sys = '${root.path}/sys/class/tty';
      final dev = '${root.path}/dev';
      Directory(sys).createSync(recursive: true);
      Directory(dev).createSync();
      final usbDev = Directory('${root.path}/sys/devices/pci/usb1/1-1')..createSync(recursive: true);
      File('${usbDev.path}/idVendor').writeAsStringSync('1a86\n');
      File('${usbDev.path}/idProduct').writeAsStringSync('7523\n');
      File('${usbDev.path}/product').writeAsStringSync('USB Serial\n');
      final iface = Directory('${usbDev.path}/1-1:1.0/ttyUSB0')..createSync(recursive: true);
      for (final n in ['ttyUSB0', 'rfcomm0', 'ttyS0']) {
        Directory('$sys/$n').createSync();
        File('$dev/$n').writeAsStringSync('');
      }
      Link('$sys/ttyUSB0/device').createSync(iface.path);
      final ports = sortPorts(listLinuxPorts(sysRoot: sys, devRoot: dev));
      expect(ports.map((p) => p.path.split('/').last), ['ttyUSB0', 'rfcomm0']);
      final usb = ports.first;
      expect(usb.kind, SerialPortKind.usb);
      expect(usb.vid, 0x1A86);
      expect(usb.pid, 0x7523);
      expect(usb.chip, 'WCH CH340');
      expect(usb.label, 'USB Serial (ttyUSB0)');
      expect(usb.likelyObd, isTrue);
      expect(ports.last.kind, SerialPortKind.bluetooth);
    });
  });

  group('macOS listing (fake /dev)', () {
    test('USB vs Bluetooth by name, skips system ports', () {
      final dev = Directory.systemTemp.createTempSync('dev');
      for (final n in [
        'cu.usbserial-A50285BI',
        'cu.wchusbserial1410',
        'cu.OBDII-SPPDev',
        'cu.Bluetooth-Incoming-Port',
        'cu.debug-console',
        'tty.usbserial-A50285BI',
      ]) {
        File('${dev.path}/$n').writeAsStringSync('');
      }
      final ports = sortPorts(listMacPorts(devRoot: dev.path));
      final names = ports.map((p) => p.path.split('/').last).toList();
      expect(names, containsAll(['cu.usbserial-A50285BI', 'cu.wchusbserial1410', 'cu.OBDII-SPPDev']));
      expect(names, hasLength(3));
      final bt = ports.firstWhere((p) => p.kind == SerialPortKind.bluetooth);
      expect(bt.btName, 'OBDII');
      expect(bt.likelyObd, isTrue);
      expect(ports.firstWhere((p) => p.path.endsWith('wchusbserial1410')).chip, 'WCH CH340');
    });
  });

  group('Windows id parsing', () {
    test('VID/PID from USB and FTDIBUS ids', () {
      expect(parseVidPid(r'USB\VID_1A86&PID_7523&REV_0264'), (vid: 0x1A86, pid: 0x7523));
      expect(parseVidPid(r'FTDIBUS\VID_0403+PID_6001+A50285BIA\0000'), (vid: 0x0403, pid: 0x6001));
      expect(parseVidPid(r'ACPI\PNP0501\1'), (vid: null, pid: null));
    });

    test('FTDI serial from the instance id', () {
      expect(parseFtdiSerial(r'FTDIBUS\VID_0403+PID_6001+A50285BIA\0000'), 'A50285BI');
      expect(parseFtdiSerial(r'USB\VID_1A86&PID_7523\5&2A1B&0&2'), isNull);
    });

    test('Bluetooth outgoing vs incoming port', () {
      expect(
          parseBtOutgoingAddress(
              r'BTHENUM\{00001101-0000-1000-8000-00805F9B34FB}_LOCALMFG&0002\7&32C5E4B1&0&AABBCCDDEEFF_C00000000'),
          'AA:BB:CC:DD:EE:FF');
      expect(
          parseBtOutgoingAddress(
              r'BTHENUM\{00001101-0000-1000-8000-00805F9B34FB}_LOCALMFG&0000\7&32C5E4B1&0&000000000000_00000000'),
          isNull);
    });

    test('labels and remember keys', () {
      final bt = SerialPortInfo(
          path: 'COM6',
          kind: SerialPortKind.bluetooth,
          description: 'Standard Serial over Bluetooth link (COM6)',
          btAddress: 'AA:BB:CC:DD:EE:FF',
          btName: 'OBDII');
      expect(bt.label, 'OBDII (COM6)');
      expect(bt.rememberKey, 'bt:AA:BB:CC:DD:EE:FF');
      final ftdi = SerialPortInfo(
          path: 'COM4', kind: SerialPortKind.usb, description: 'USB Serial Port (COM4)', vid: 0x0403, pid: 0x6001, serialNumber: 'A50285BI');
      expect(ftdi.label, 'USB Serial Port (COM4)');
      expect(ftdi.rememberKey, 'usb:0403:6001:A50285BI');
      expect(ftdi.chip, 'FTDI');
      final plain = SerialPortInfo(path: 'COM1', kind: SerialPortKind.other, description: 'Communications Port (COM1)');
      expect(plain.likelyObd, isFalse);
      expect(sortPorts([plain, ftdi, bt]).first.path, isNot('COM1'));
    });
  });
}
