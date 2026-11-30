import 'package:obd_core/obd_core.dart';
import 'package:test/test.dart';

void main() {
  test('parses numeric pack records into AdaptationEntry', () {
    const json = '''
    [
      {"module":"03","did":3586,"didHex":"0E02","name":"Brake booster level",
       "bitOffset":0,"bitLength":8,"signed":false,"factor":1.0,"offset":0.0},
      {"module":"09","did":3334,"name":"Hill-start threshold",
       "bitOffset":8,"bitLength":16,"signed":true,"factor":0.5,"offset":-40.0}
    ]
    ''';
    final entries = adaptationEntriesFromJson(json);
    expect(entries, hasLength(2));

    final brake = entries[0];
    expect(brake.module, '03');
    expect(brake.did, 3586);
    expect(brake.spec.name, 'Brake booster level');
    expect(brake.spec.bitLength, 8);

    final hill = entries[1];
    expect(hill.spec.bitOffset, 8);
    expect(hill.spec.bitLength, 16);
    expect(hill.spec.signed, isTrue);
    expect(hill.spec.factor, 0.5);
    expect(hill.spec.offset, -40);
  });

  test('parses coding/bitmask records into one entry per field', () {
    const json = '''
    [
      {"module":"19","did":1536,"didHex":"0600","name":"Lane assist vibrations",
       "fields":[
         {"bitOffset":109,"bitLength":2,"valueTexts":{"0":"Not active","1":"Active","3":"Selection via Menu"}}
       ]},
      {"module":"19","did":1536,"didHex":"0600","name":"Brake booster",
       "fields":[
         {"bitOffset":8,"bitLength":1,"valueTexts":{"0":"Not active","1":"Active"}},
         {"bitOffset":9,"bitLength":1,"valueTexts":{"0":"Off","1":"On"}}
       ]}
    ]
    ''';
    final entries = adaptationEntriesFromJson(json);
    expect(entries, hasLength(3));

    final lane = entries[0];
    expect(lane.spec.bitLength, 2);
    expect(lane.spec.valueTexts[3], 'Selection via Menu');

    final brake = entries[1];
    expect(brake.spec.bitOffset, 8);
    expect(brake.spec.valueTexts, {0: 'Not active', 1: 'Active'});
  });

  test('parses blob records', () {
    const json = '''
    [
      {"module":"09","did":10801,"didHex":"2A31","name":"Battery serial number",
       "kind":"blob","byteLength":10}
    ]
    ''';
    final blobs = blobEntriesFromJson(json);
    expect(blobs, hasLength(1));
    expect(blobs.single.did, 10801);
    expect(blobs.single.byteLength, 10);
    expect(blobs.single.didHex, '0x2A31');
  });

  test('tolerates missing optional fields', () {
    const json = '''
    [{"did":1234,"name":"No extras","bitLength":8}]
    ''';
    final entries = adaptationEntriesFromJson(json);
    expect(entries.single.did, 1234);
    expect(entries.single.module, '');
    expect(entries.single.spec.factor, 1);
    expect(entries.single.spec.offset, 0);
    expect(entries.single.spec.valueTexts, isEmpty);
  });
}
