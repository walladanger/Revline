import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  test('summarizes classic frames by interface and identifier', () {
    final result = analyzeCanTrace('''
(10.000) can0 123#0102
(10.100) can0 123#0102
(10.200) can0 123#0103
(10.300) can1 123#AA
(10.400) can0 00000123#BB
''');
    expect(result.accepted, 5);
    expect(result.skipped, 0);
    expect(result.channels, hasLength(3));
    final first = result.channels.first;
    expect(first.id, '123');
    expect(first.count, 3);
    expect(first.changed, 1);
    expect(first.lastData, '0103');
    expect(first.meanIntervalMs, closeTo(100, 0.001));
    expect(result.channels.any((c) => c.extended && c.id == '00000123'), isTrue);
  });

  test('skips unsupported, invalid and out-of-order frames', () {
    final result = analyzeCanTrace('''
(2) can0 123#AA
(1) can0 123#BB
(3) can0 123##1AABB
(4) can0 123#R
(5) can0 FFF#AA
(6) can0 123#ABC
bad line
''');
    expect(result.accepted, 1);
    // Six nonblank lines are rejected: timestamp, FD, remote, ID, data, syntax.
    expect(result.skipped, 6);
    expect(result.channels.single.meanIntervalMs, isNull);
  });

  test('rejects oversized input', () {
    expect(() => analyzeCanTrace('x' * (8 * 1024 * 1024 + 1)), throwsFormatException);
  });
}
