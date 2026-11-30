import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  test('hexAscii shows hex and printable text, capped', () {
    expect(hexAscii([0x41, 0x54, 0x5A, 0x0D]), '41 54 5A 0D |ATZ.|');
    expect(hexAscii(List.filled(70, 0x30), max: 4), '30 30 30 30 |0000| … +66');
    expect(hexAscii(const []), ' ||');
  });
}
