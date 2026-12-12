/// ELM protocol slots and explicit secondary CAN bus profiles.
enum ObdProtocol {
  auto('0', 'Automatic', isCan: false, headerBytes: 0),
  j1850Pwm('1', 'SAE J1850 PWM (41.6 kbaud)', isCan: false, headerBytes: 3),
  j1850Vpw('2', 'SAE J1850 VPW (10.4 kbaud)', isCan: false, headerBytes: 3),
  iso9141('3', 'ISO 9141-2 (5 baud init)', isCan: false, headerBytes: 3),
  kwp5baud('4', 'ISO 14230-4 KWP (5 baud init)', isCan: false, headerBytes: 3),
  kwpFast('5', 'ISO 14230-4 KWP (fast init)', isCan: false, headerBytes: 3),
  can11_500('6', 'ISO 15765-4 (CAN 11/500)', isCan: true, headerBytes: 2),
  can29_500('7', 'ISO 15765-4 (CAN 29/500)', isCan: true, headerBytes: 4),
  can11_250('8', 'ISO 15765-4 (CAN 11/250)', isCan: true, headerBytes: 2),
  can29_250('9', 'ISO 15765-4 (CAN 29/250)', isCan: true, headerBytes: 4),
  j1939('A', 'SAE J1939 (CAN 29/250)', isCan: true, headerBytes: 4),
  user1('B', 'USER1 CAN (11/125 by default)', isCan: true, headerBytes: 2),
  user2('C', 'USER2 CAN (11/50 by default)', isCan: true, headerBytes: 2),
  user3(
    'D',
    'ELM329 USER3 CAN',
    isCan: true,
    headerBytes: 4,
    busSetup: ['ATTPD'],
  ),
  user4(
    'E',
    'ELM329 USER4 CAN',
    isCan: true,
    headerBytes: 2,
    busSetup: ['ATTPE'],
  ),
  user5(
    'F',
    'ELM329 USER5 CAN',
    isCan: true,
    headerBytes: 2,
    busSetup: ['ATTPF'],
  ),
  fordMsCan(
    'ford-ms-can',
    'Ford MS-CAN · auto switch',
    isCan: true,
    headerBytes: 2,
    busSetup: ['STP53'],
  ),
  fordMsCanManual(
    'ford-ms-can-manual',
    'Ford MS-CAN · manual switch',
    isCan: true,
    headerBytes: 2,
    busSetup: ['ATPBA104', 'ATTPB'],
  ),
  gmSwCan(
    'gm-sw-can',
    'GM GMLAN · auto switch',
    isCan: true,
    headerBytes: 4,
    busSetup: ['STP64'],
  ),
  gmSwCanManual(
    'gm-sw-can-manual',
    'GM GMLAN · wired SW-CAN',
    isCan: true,
    headerBytes: 4,
    busSetup: ['ATPB210F', 'ATTPB'],
  );

  const ObdProtocol(
    this.code,
    this.description, {
    required this.isCan,
    required this.headerBytes,
    this.busSetup = const [],
  });

  /// ELM protocol number or the identifier of an explicit bus profile.
  final String code;
  final String description;

  /// Secondary bus setup commands. These buses are exposed in Terminal.
  final List<String> busSetup;
  bool get terminalOnly => busSetup.isNotEmpty;
  final bool isCan;

  /// Size of the message header in bytes when headers are on (`ATH1`).
  /// 11-bit CAN ids print as 3 hex chars; we treat them as 2 logical bytes.
  final int headerBytes;

  bool get is29Bit => isCan && headerBytes == 4;

  /// Parse the answer to `ATDPN`, e.g. "A6" (auto, found 6) or "6".
  static ObdProtocol fromDpn(String raw) {
    final match = RegExp(
      r'^A?([0-9A-F])$',
    ).firstMatch(raw.trim().toUpperCase());
    final digit = match?.group(1);
    return ObdProtocol.values.firstWhere(
      (p) => p.code == digit,
      orElse: () => ObdProtocol.auto,
    );
  }
}
