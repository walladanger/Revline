import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() => Logger.root.level = Level.INFO);

  test('levels map to logging levels', () {
    expect(DebugLevel.basic.level, Level.INFO);
    expect(DebugLevel.detailed.level, Level.FINE);
    expect(DebugLevel.verbose.level, Level.ALL);
  });

  test('letters', () {
    expect(
      [
        Level.SHOUT,
        Level.SEVERE,
        Level.WARNING,
        Level.INFO,
        Level.CONFIG,
        Level.FINE,
        Level.FINER,
        Level.FINEST,
      ].map(RevLog.letter).join(),
      'EEWIIDVV',
    );
  });

  test('fixed columns', () {
    final line = RevLog.format(
      LogRecord(
        Level.INFO,
        'Connected to OBDII (Bluetooth) in 3.42 s',
        'revline.connect',
      ),
    );
    expect(
      line,
      matches(
        RegExp(
          r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}  I  connect  Connected to OBDII \(Bluetooth\) in 3\.42 s$',
        ),
      ),
    );
    expect(line.indexOf('Connected'), RevLog.prefixLength);
    expect(
      RevLog.format(
        LogRecord(Level.FINEST, 'TX 010C', 'revline.elm'),
      ).substring(23),
      '  V  elm      TX 010C',
    );
  });

  test('multi-line message and \\r become indented continuation lines', () {
    final lines = RevLog.format(
      LogRecord(
        Level.FINEST,
        'RX 0902 (40 ms)\r014\r\n0: 49 02 01',
        'revline.elm',
      ),
    ).split('\n');
    expect(lines.sublist(1), ['  014', '  0: 49 02 01']);
  });

  test('error and stack trace are appended indented', () {
    final lines = RevLog.format(
      LogRecord(
        Level.SEVERE,
        'Notify failed',
        'revline.ble',
        StateError('gone'),
        StackTrace.fromString('#0 a\n#1 b'),
      ),
    ).split('\n');
    expect(lines.sublist(1), ['  error: Bad state: gone', '  #0 a', '  #1 b']);
  });

  test('control bytes escaped, tab kept, long message capped', () {
    expect(
      RevLog.format(
        LogRecord(Level.FINEST, 'RX \x00\x01AB\x7F\tok', 'revline.usb'),
      ),
      endsWith(
        r'RX \x00\x01AB\x7F'
        '\tok',
      ),
    );
    final long = RevLog.format(
      LogRecord(Level.FINEST, 'x' * 10000, 'revline.usb'),
    );
    expect(long.split('\n'), hasLength(1));
    expect(long, endsWith('x… (+6000 chars)'));
    expect(long.length, RevLog.prefixLength + 4000 + '… (+6000 chars)'.length);
  });

  test('setLevel changes what is emitted', () {
    final got = <LogRecord>[];
    final sub = Logger.root.onRecord.listen(got.add);
    RevLog.setLevel(DebugLevel.basic);
    RevLog.of('elm').fine('hidden');
    RevLog.setLevel(DebugLevel.detailed);
    RevLog.of('elm').fine('shown');
    sub.cancel();
    expect(got.map((r) => r.message), ['shown']);
  });
}
