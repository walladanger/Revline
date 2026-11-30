import 'dart:convert';

import '../dtc.dart';

/// KWP2000 answers as VW-group modules give them (on TP2.0 and on K-line).

String _text(List<int> b) => latin1.decode([for (final x in b) if (x >= 0x20 && x < 0x7F) x]).replaceAll('_', ' ').trim();

/// `5A 9B …`: VW identification. Layout from the owner's CC and A5 modules:
/// bytes 2–13 part number (padded), 14–17 software version, 18–27 coding /
/// workshop data, 28–47 component name ("MED17.5.2 TFSI 2 06", "J540 EPB4 …").
class KwpIdent {
  KwpIdent({required this.partNumber, this.softwareVersion, this.component});
  final String partNumber;
  final String? softwareVersion;
  final String? component;

  /// Null unless [reply] is a positive `1A 9B` answer.
  static KwpIdent? parse(List<int> reply) {
    if (reply.length < 14 || reply[0] != 0x5A || reply[1] != 0x9B) return null;
    final pn = _text(reply.sublist(2, 14));
    if (pn.isEmpty) return null;
    final sw = reply.length >= 18 ? _text(reply.sublist(14, 18)) : '';
    final comp = reply.length > 28 ? _text(reply.sublist(28, reply.length < 48 ? reply.length : 48)) : '';
    return KwpIdent(
      partNumber: pn,
      softwareVersion: sw.isEmpty ? null : sw,
      component: comp.isEmpty ? null : comp.replaceAll(RegExp(r'\s+'), ' '),
    );
  }
}

/// One fault from `58 <count> (<hi> <lo> <status>)*`.
class KwpDtc {
  KwpDtc(this.raw, this.status, {required this.sae});

  /// The two code bytes as one number.
  final int raw;
  final int status;

  /// True when the code is an SAE code (engine): 0x0299 → P0299. Otherwise it
  /// is a VW five-digit code, written in decimal: 0x0522 → 01314.
  final bool sae;

  String get code => sae ? decodeDtcBytes(raw >> 8, raw & 0xFF) : raw.toString().padLeft(5, '0');

  /// ISO 14230-3 statusOfDTC, bits 6–5: storage state.
  int get storageState => (status >> 5) & 0x03;
  bool get warningLamp => status & 0x80 != 0;

  /// Bits 3–0: fault symptom (VW's fault type number).
  int get symptom => status & 0x0F;

  String get statusText => [
        switch (storageState) {
          3 => 'Present',
          2 => 'Maturing',
          1 => 'Stored, not present now',
          _ => 'No fault stored',
        },
        if (warningLamp) 'Warning lamp',
        'status 0x${status.toRadixString(16).toUpperCase().padLeft(2, '0')}',
      ].join(' · ');
}

/// Faults in a `58 …` answer. [sae]: the module reports SAE codes (the engine,
/// VW address 01); other modules report VW five-digit codes.
List<KwpDtc> parseKwpDtcs(List<int> reply, {required bool sae}) {
  if (reply.isEmpty || reply[0] != 0x58) return const [];
  final out = <KwpDtc>[];
  for (var i = 2; i + 2 < reply.length; i += 3) {
    final raw = reply[i] << 8 | reply[i + 1];
    if (raw == 0 || raw == 0xFFFF) continue;
    out.add(KwpDtc(raw, reply[i + 2], sae: sae));
  }
  return out;
}

/// Positive answer to [sid]? (`sid + 0x40` first byte.)
bool kwpPositive(List<int>? reply, int sid) => reply != null && reply.isNotEmpty && reply[0] == sid + 0x40;

/// `7F <sid> <nrc>` → nrc, else null.
int? kwpNegative(List<int>? reply) =>
    reply != null && reply.length >= 3 && reply[0] == 0x7F ? reply[2] : null;
