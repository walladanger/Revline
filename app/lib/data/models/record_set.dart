import 'package:obd_core/obd_core.dart';

/// What the record button records (PROD-040.18).
enum RecordSet {
  gauges,
  fast,
  all,
  saved;

  String get label => switch (this) {
        RecordSet.gauges => 'Gauges on screen',
        RecordSet.fast => 'Fast set',
        RecordSet.all => 'Every supported',
        RecordSet.saved => 'My saved set',
      };
}

/// Read every poll cycle; everything else is read a few per cycle in turn.
const fastPids = {0x0C, 0x0D, 0x11, 0x04, 0x0B, 0x10, 0x0E, 0x45, 0x49, 0x4C, 0x06, 0x14, 0x44, 0x62, 0x47, 0x5A};

/// The PIDs a set records, in table order. [supported] empty = not known yet
/// (keep everything).
List<PidDef> pidsForSet(
  RecordSet set, {
  required Set<int> supported,
  required List<int> gaugePids,
  required List<int> savedPids,
}) {
  final ids = switch (set) {
    RecordSet.gauges => {0x0C, ...gaugePids},
    RecordSet.fast => fastPids,
    RecordSet.all => {for (final p in pidTable) p.pid},
    RecordSet.saved => savedPids.toSet(),
  };
  return [
    for (final p in pidTable)
      if (ids.contains(p.pid) && (supported.isEmpty || supported.contains(p.pid))) p,
  ];
}
