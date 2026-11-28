/// OBD-II bus protocols as numbered by the ELM327 (`ATSPn` / `ATDPN`).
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
  user2('C', 'USER2 CAN (11/50 by default)', isCan: true, headerBytes: 2);

  const ObdProtocol(this.code, this.description,
      {required this.isCan, required this.headerBytes});

  /// Single hex digit used by `ATSP` / reported by `ATDPN`.
  final String code;
  final String description;
  final bool isCan;

  /// Size of the message header in bytes when headers are on (`ATH1`).
  /// 11-bit CAN ids print as 3 hex chars; we treat them as 2 logical bytes.
  final int headerBytes;

  bool get is29Bit => isCan && headerBytes == 4;

  /// Parse the answer to `ATDPN`, e.g. "A6" (auto, found 6) or "6".
  static ObdProtocol fromDpn(String raw) {
    final s = raw.trim().toUpperCase();
    if (s.isEmpty) return ObdProtocol.auto;
    final digit = s.length >= 2 && s.startsWith('A') ? s.substring(1, 2) : s.substring(0, 1);
    return ObdProtocol.values.firstWhere((p) => p.code == digit,
        orElse: () => ObdProtocol.auto);
  }
}
