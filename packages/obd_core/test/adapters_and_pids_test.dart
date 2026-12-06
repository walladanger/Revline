// Adapter catalogue and the J1979 text helpers added for the store cables.
//
// The four products share USB id 0403:6001, so these tests pin the tie-break
// on the USB product string, the "unknown" fallback, and the exact labels the
// UI is expected to show for the code/bitfield PIDs.
import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  group('adapterFor', () {
    test('resolves each store cable by id and USB product string', () {
      expect(adapterFor('0403:6001').id, 'kkl-409-clip');
      expect(
        adapterFor('0403:6001', product: 'FT232R USB UART').id,
        'kkl-409-clip',
      );
      expect(adapterFor('0403:6001', product: 'EOBD2').id, 'galletto-1260');
      expect(
        adapterFor('0403:6001', product: 'FT245R USB FIFO').id,
        'vag-can-pro',
      );
    });

    test('product string match is case-insensitive', () {
      expect(adapterFor('0403:6001', product: 'eobd2').id, 'galletto-1260');
      expect(
        adapterFor('0403:6001', product: 'ft245r usb fifo').id,
        'vag-can-pro',
      );
    });

    test('falls back to the unknown adapter', () {
      expect(adapterFor(null).id, 'unknown');
      expect(adapterFor('').id, 'unknown');
      expect(adapterFor('1234:5678').id, 'unknown');
      // A different FTDI product string is not one of ours, even on 0403:6001.
      expect(
        adapterFor('0403:6001', product: 'Some Other Device').id,
        'unknown',
      );
    });

    test('nothing is claimed as verified without a unit test', () {
      final adapters = [
        adapterFor('0403:6001'),
        adapterFor('0403:6001', product: 'EOBD2'),
        adapterFor('0403:6001', product: 'FT245R USB FIFO'),
      ];
      for (final a in adapters) {
        expect(a.verified, isFalse, reason: a.id);
        expect(a.ids, isNotEmpty, reason: a.id);
      }
    });

    test('the flasher is flagged as read-only and not ELM327', () {
      final g = adapterFor('0403:6001', product: 'EOBD2');
      expect(g.protocols, ['K-line']);
      expect(g.caveats.join(' '), contains('never write an ECU'));
      expect(g.caveats.join(' '), contains('no ELM327'));
    });
  });

  group('secondary air status', () {
    test('decodes the four J1979 codes', () {
      expect(secondaryAirText(0x01), 'upstream of catalyst');
      expect(secondaryAirText(0x02), 'downstream of catalyst');
      expect(secondaryAirText(0x04), 'from atmosphere / off');
      expect(secondaryAirText(0x08), 'pump on for diagnostics');
    });

    test('reports an unknown code instead of guessing', () {
      expect(secondaryAirText(0x00), 'unknown (0x00)');
      expect(secondaryAirText(0x10), 'unknown (0x10)');
    });
  });

  group('oxygen sensors present', () {
    test('lists bank 1 and bank 2 sensors', () {
      expect(o2PresentText(0x00), 'none');
      expect(o2PresentText(0x01), 'B1S1');
      expect(o2PresentText(0x11), 'B1S1, B2S1');
      expect(
        o2PresentText(0xFF),
        'B1S1, B2S1, B1S2, B2S2, B1S3, B2S3, B1S4, B2S4',
      );
    });
  });

  group('OBD standard', () {
    test('names the common standards', () {
      expect(obdStandardText(0x01), 'OBD-II as defined by CARB');
      expect(obdStandardText(0x06), 'EOBD');
      expect(obdStandardText(0x09), 'EOBD, OBD and OBD-II');
      expect(obdStandardText(0x15), 'world wide harmonized OBD');
    });

    test('keeps reserved values visible', () {
      expect(obdStandardText(0x00), 'reserved/unknown (0x00)');
      expect(obdStandardText(0x1B), 'reserved/unknown (0x1b)');
    });
  });

  group('auxiliary input status', () {
    test('only bit 0 is defined', () {
      expect(auxInputText(0x00), 'PTO off');
      expect(auxInputText(0x01), 'PTO active');
      expect(auxInputText(0xFF), 'PTO active');
    });
  });

  group('monitor status this drive cycle', () {
    test('names the availability bits', () {
      expect(monitorDriveText(0x00), 'none');
      expect(monitorDriveText(0x03), 'misfire + fuel system');
      expect(monitorDriveText(0x80), 'A/C refrigerant');
    });
  });

  group('PID table', () {
    test('has the corrected J1979 rows', () {
      expect(pidById[0x12]?.name, 'Commanded secondary air status');
      expect(pidById[0x13]?.name, 'Oxygen sensors present (2 banks)');
      expect(pidById[0x1C]?.name, 'OBD standard');
      expect(pidById[0x1E]?.name, 'Auxiliary input status (PTO)');
      expect(pidById[0x41]?.name, 'Monitor status this drive cycle');
      expect(pidById.containsKey(0x16), isFalse);
    });

    test('splitMode01 reads 0x41 as a four-byte PID', () {
      final split = splitMode01([
        0x41,
        0x41,
        0x00,
        0x00,
        0x00,
        0x00,
        0x0C,
        0x1A,
        0xF8,
      ]);
      expect(split[0x41], [0x00, 0x00, 0x00, 0x00]);
      expect(split[0x0C], [0x1A, 0xF8]);
    });
  });
}
