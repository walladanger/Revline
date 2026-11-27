import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  const vin = 'WVWZZZ3CZEE512345';
  const p = '2026-11-27 14:31:05.100  I  connect  '; // 37-char prefix

  test(
    'prefix length matches RevLog',
    () => expect(p.length, RevLog.prefixLength),
  );

  test('noted VIN as text and hex; same VIN same token', () {
    final r = Redactor()..note(RedactKind.vin, vin);
    final pass = r.pass({RedactKind.vin});
    expect(pass.line('${p}VIN $vin'), '${p}VIN <VIN-1>');
    expect(
      pass.line('${p}raw 57 56 57 5A 5A 5A 33 43 5A 45 45 35 31 32 33 34 35'),
      '${p}raw <VIN-1>',
    );
    expect(pass.line('${p}again ${vin.toLowerCase()}'), '${p}again <VIN-1>');
    expect(
      pass.line(
        '${p}packed 5756575A5A5A33435A4545353132333435 lower 5756575a5a5a33435a4545353132333435',
      ),
      '${p}packed <VIN-1> lower <VIN-1>',
    );
    expect(pass.counts['VIN'], 1);
  });

  test('VIN pattern catches un-noted VINs, not hex or words', () {
    final pass = Redactor().pass({RedactKind.vin});
    expect(
      pass.line('${p}from file 1HGCM82633A004352'),
      '${p}from file <VIN-1>',
    );
    expect(
      pass.line('${p}cal ID 0123456789ABCDEF0'),
      '${p}cal ID 0123456789ABCDEF0',
    );
  });

  test('VIN block hides transport bytes and RX payload until the next TX', () {
    final pass = Redactor().pass({RedactKind.vin});
    final out = pass
        .text(
          [
            '2026-11-27 14:31:05.100  V  elm      TX 0902',
            '2026-11-27 14:31:05.120  V  ble      rx 20 bytes 34 39 20 30 32 |49 02|',
            '2026-11-27 14:31:05.140  V  elm      RX 0902 (40 ms)',
            '  014',
            '  0: 49 02 01 57 56 57',
            '2026-11-27 14:31:05.200  V  elm      TX 010C',
            '2026-11-27 14:31:05.230  V  ble      rx 9 bytes 34 31 20 30 43',
          ].join('\n'),
        )
        .split('\n');
    expect(out[0], endsWith('elm      TX 0902'));
    expect(out[1], endsWith('ble      <hidden: VIN reply>'));
    expect(out[2], endsWith('RX 0902 (40 ms)'));
    expect(out.sublist(3, 5), ['  ***', '  0: ** ** ** ** ** **']);
    expect(out[6], endsWith('rx 9 bytes 34 31 20 30 43'));
  });

  test(
    'VIN block: transport continuation hidden, TX 09 02 with space opens',
    () {
      final pass = Redactor().pass({RedactKind.vin});
      final out = pass
          .text(
            [
              '2026-11-27 14:31:05.100  V  elm      TX 09 02',
              '2026-11-27 14:31:05.120  V  usb      rx',
              '  49 02 01',
              'plain 49 02 text',
            ].join('\n'),
          )
          .split('\n');
      expect(out[1], endsWith('usb      <hidden: VIN reply>'));
      expect(out[2], '  <hidden>');
      expect(out[3], 'plain 49 02 text');
    },
  );

  test('VIN block is off when VIN is not ticked', () {
    final pass = Redactor().pass({RedactKind.network});
    final l = '2026-11-27 14:31:05.120  V  ble      rx 49 02';
    pass.line('2026-11-27 14:31:05.100  V  elm      TX 0902');
    expect(pass.line(l), l);
  });

  test('adapter IDs, network, paths; timestamp untouched', () {
    final r = Redactor()
      ..note(RedactKind.adapterId, 'A1B2C3D4-0000-4000-8000-ABCDEF012345')
      ..note(RedactKind.adapterId, 'FT5XK2QA', tag: 'SERIAL')
      ..note(RedactKind.network, 'WiFi_OBDII', tag: 'SSID')
      ..noteHome('C:\\Users\\Warwick', user: 'Warwick');
    final pass = r.pass(RedactKind.values.toSet());
    expect(
      pass.line(
        '${p}BLE A1B2C3D4-0000-4000-8000-ABCDEF012345 svc 0000fff0-0000-1000-8000-00805f9b34fb',
      ),
      '${p}BLE <DEV-1> svc 0000fff0-0000-1000-8000-00805f9b34fb',
    );
    expect(
      pass.line('${p}paired 00:1D:A5:68:98:8B serial FT5XK2QA'),
      '${p}paired <MAC-1> serial <SERIAL-1>',
    );
    expect(
      pass.line(
        '${p}on WiFi_OBDII at 192.168.0.10:35000 and fe80::1c2b:3d4e:5f60:7a8b',
      ),
      '${p}on <SSID-1> at <IP-1>:35000 and <IP-2>',
    );
    expect(
      pass.line(
        r'2026-11-27 14:31:05.100  I  storage  folder C:\Users\Warwick\Documents\Revline (Warwick)',
      ),
      r'2026-11-27 14:31:05.100  I  storage  folder <HOME>\Documents\Revline (<USER>)',
    );
    expect(
      pass.line('${p}reply at 12:34:56, AT SP 6, ISO 15765-4'),
      '${p}reply at 12:34:56, AT SP 6, ISO 15765-4',
    );
    expect(pass.counts, {'DEV': 1, 'MAC': 1, 'SERIAL': 1, 'IP': 2, 'SSID': 1});
  });

  test('unticked kinds stay; secret always goes', () {
    final r = Redactor()
      ..note(RedactKind.vin, vin)
      ..noteSecret('483921');
    final pass = r.pass({});
    expect(pass.line('${p}VIN $vin code 483921'), '${p}VIN $vin code <SECRET>');
    expect(pass.counts, isEmpty);
  });

  test('the 37-char prefix is never changed, even by a noted value', () {
    final r = Redactor()..note(RedactKind.adapterId, 'connect');
    final pass = r.pass({RedactKind.adapterId});
    expect(pass.line('${p}connect ok'), '${p}<DEV-1> ok');
  });

  test('continuation and plain lines are redacted in full', () {
    final r = Redactor()..note(RedactKind.network, 'WiFi_OBDII', tag: 'SSID');
    final pass = r.pass({RedactKind.network});
    expect(pass.line('# header WiFi_OBDII'), '# header <SSID-1>');
    expect(pass.line('  stack at 10.0.0.5'), '  stack at <IP-1>');
  });

  test('paths from other machines, home with forward slashes', () {
    final r = Redactor()..noteHome('/home/warwick', user: 'warwick');
    final pass = r.pass({RedactKind.paths});
    expect(
      pass.line('${p}a /home/bob/x b /Users/Ann/y c D:\\Users\\Cy\\z'),
      '${p}a <HOME>/x b <HOME>/y c <HOME>\\z',
    );
    expect(
      pass.line('${p}/HOME/WARWICK/doc user Warwick'),
      '${p}<HOME>/doc user <USER>',
    );
    expect(pass.counts, isEmpty);
  });

  test('short values ignored, duplicates share a token', () {
    final r = Redactor()
      ..note(RedactKind.vin, 'abc')
      ..noteSecret('xy')
      ..note(RedactKind.adapterId, 'DEVICE-9')
      ..note(RedactKind.adapterId, 'device-9');
    final pass = r.pass({RedactKind.vin, RedactKind.adapterId});
    expect(
      pass.line('${p}abc xy DEVICE-9 device-9'),
      '${p}abc xy <DEV-1> <DEV-1>',
    );
    expect(pass.counts, {'DEV': 1});
  });

  test('tokens are numbered per pass', () {
    final r = Redactor()
      ..note(RedactKind.adapterId, 'AAAA-1')
      ..note(RedactKind.adapterId, 'BBBB-2');
    final a = r.pass({RedactKind.adapterId});
    expect(a.line('${p}BBBB-2 AAAA-1'), '${p}<DEV-1> <DEV-2>');
    final b = r.pass({RedactKind.adapterId});
    expect(b.line('${p}AAAA-1'), '${p}<DEV-1>');
  });

  test('noted MAC is one token whatever separator or case', () {
    final r = Redactor()..note(RedactKind.adapterId, '00-1D-A5-68-98-8B', tag: 'MAC');
    final pass = r.pass({RedactKind.adapterId});
    expect(
      pass.line('${p}00:1D:A5:68:98:8B and 00-1D-A5-68-98-8B and 001da568988b DEV_001DA568988B'),
      '${p}<MAC-1> and <MAC-1> and <MAC-1> DEV_<MAC-1>',
    );
    expect(pass.line('${p}other 00:1D:A5:68:98:8C'), '${p}other <MAC-2>');
    expect(pass.counts['MAC'], 2);
  });

  test('noted VIN and pattern VIN share a key', () {
    final r = Redactor()..note(RedactKind.vin, '1hgcm82633a004352');
    final pass = r.pass({RedactKind.vin});
    expect(pass.line('${p}1HGCM82633A004352 1hgcm82633a004352'), '${p}<VIN-1> <VIN-1>');
    expect(pass.counts['VIN'], 1);
  });

  test('VIN block RX continuation masks packed and spaced hex runs', () {
    final pass = Redactor().pass({RedactKind.vin});
    final out = pass.text([
      '2026-11-27 14:31:05.100  V  elm      TX 0902',
      '2026-11-27 14:31:05.140  V  elm      RX 0902 (40 ms)',
      '  0: 490201575657',
      '  1: 5A5A5A33435A45',
      '  2: 5A5 12 words',
    ].join('\n')).split('\n');
    expect(out[1], endsWith('RX 0902 (40 ms)'));
    expect(out[2], '  0: ************');
    expect(out[3], '  1: **************');
    expect(out[4], '  2: *** ** words');
  });
}
