/// VIN helpers (ISO 3779 / FMVSS 115): validation, check digit, model year,
/// manufacturer from the WMI.
library;

const _translit = <String, int>{
  'A': 1, 'B': 2, 'C': 3, 'D': 4, 'E': 5, 'F': 6, 'G': 7, 'H': 8,
  'J': 1, 'K': 2, 'L': 3, 'M': 4, 'N': 5, 'P': 7, 'R': 9,
  'S': 2, 'T': 3, 'U': 4, 'V': 5, 'W': 6, 'X': 7, 'Y': 8, 'Z': 9,
};
const _weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2];

String? vinCheckDigit(String vin) {
  if (vin.length != 17) return null;
  var sum = 0;
  for (var i = 0; i < 17; i++) {
    final c = vin[i];
    final v = int.tryParse(c) ?? _translit[c];
    if (v == null) return null;
    sum += v * _weights[i];
  }
  final r = sum % 11;
  return r == 10 ? 'X' : '$r';
}

class VinInfo {
  VinInfo({
    required this.vin,
    required this.valid,
    required this.checkDigitOk,
    required this.wmi,
    required this.manufacturer,
    required this.region,
    required this.modelYear,
    required this.plant,
    required this.serial,
  });
  final String vin;
  final bool valid;

  /// Only mandatory in North America; EU/Asian VINs often fail it legitimately.
  final bool checkDigitOk;
  final String wmi;
  final String manufacturer;
  final String region;
  final int? modelYear;
  final String plant;
  final String serial;
}

VinInfo decodeVin(String raw, {DateTime? now}) {
  final vin = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  final valid = RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(vin);
  if (!valid) {
    return VinInfo(
        vin: vin, valid: false, checkDigitOk: false, wmi: '', manufacturer: 'Unknown',
        region: 'Unknown', modelYear: null, plant: '', serial: '');
  }
  final wmi = vin.substring(0, 3);
  return VinInfo(
    vin: vin,
    valid: true,
    checkDigitOk: vinCheckDigit(vin) == vin[8],
    wmi: wmi,
    manufacturer: _manufacturer(wmi),
    region: _region(vin[0]),
    modelYear: _modelYear(vin, now ?? DateTime.now()),
    plant: vin[10],
    serial: vin.substring(11),
  );
}

int? _modelYear(String vin, DateTime now) {
  const codes = 'ABCDEFGHJKLMNPRSTVWXY123456789';
  final idx = codes.indexOf(vin[9]);
  if (idx < 0) return null;
  final candidates = [1980 + idx, 2010 + idx, 2040 + idx];
  // North American rule: a letter in position 7 means the 2010+ cycle.
  if (RegExp(r'[A-Z]').hasMatch(vin[6]) && '145'.contains(vin[0])) {
    return candidates[1];
  }
  final limit = now.year + 1;
  return candidates.lastWhere((y) => y <= limit, orElse: () => candidates.first);
}

String _region(String c) {
  if ('ABCDEFGH'.contains(c)) return 'Africa';
  if ('JKLMNPR'.contains(c)) return 'Asia';
  if ('STUVWXYZ'.contains(c)) return 'Europe';
  if ('12345'.contains(c)) return 'North America';
  if ('67'.contains(c)) return 'Oceania';
  if ('89'.contains(c)) return 'South America';
  return 'Unknown';
}

String _manufacturer(String wmi) {
  final exact = _wmi[wmi];
  if (exact != null) return exact;
  final two = _wmi2[wmi.substring(0, 2)];
  return two ?? 'Unknown ($wmi)';
}

const _wmi = <String, String>{
  'WVW': 'Volkswagen', 'WVG': 'Volkswagen (SUV)', 'WV1': 'Volkswagen Commercial',
  'WV2': 'Volkswagen Commercial', '1VW': 'Volkswagen (USA)', '3VW': 'Volkswagen (Mexico)',
  'WAU': 'Audi', 'WA1': 'Audi (SUV)', 'TRU': 'Audi (Hungary)', 'WUA': 'Audi Sport',
  'WBA': 'BMW', 'WBS': 'BMW M', 'WBY': 'BMW i', '5UX': 'BMW (USA SUV)', 'WMW': 'MINI',
  'WDD': 'Mercedes-Benz', 'WDB': 'Mercedes-Benz', 'W1K': 'Mercedes-Benz', 'W1N': 'Mercedes-Benz (SUV)',
  '4JG': 'Mercedes-Benz (USA)', 'WP0': 'Porsche', 'WP1': 'Porsche (SUV)',
  'VSS': 'SEAT', 'TMB': 'Škoda', 'ZFA': 'Fiat', 'ZAR': 'Alfa Romeo', 'ZFF': 'Ferrari',
  'YV1': 'Volvo', 'YV4': 'Volvo (SUV)', 'SAL': 'Land Rover', 'SAJ': 'Jaguar', 'SCC': 'Lotus',
  'VF1': 'Renault', 'VF3': 'Peugeot', 'VF7': 'Citroën', 'WF0': 'Ford (Germany)',
  'W0L': 'Opel/Vauxhall', 'KMH': 'Hyundai', '5NP': 'Hyundai (USA)', 'KNA': 'Kia', 'KND': 'Kia (SUV)',
  '5XY': 'Kia (USA)', 'JHM': 'Honda', '1HG': 'Honda (USA)', '2HG': 'Honda (Canada)', '5FN': 'Honda (USA)',
  '19X': 'Honda (USA)', 'JH4': 'Acura', 'JT2': 'Toyota', 'JTD': 'Toyota', 'JTE': 'Toyota', 'JTM': 'Toyota',
  '4T1': 'Toyota (USA)', '5TD': 'Toyota (USA)', '5TF': 'Toyota (USA truck)', 'JTH': 'Lexus', '2T1': 'Toyota (Canada)',
  'JN1': 'Nissan', 'JN8': 'Nissan (SUV)', '1N4': 'Nissan (USA)', '5N1': 'Nissan (USA)', '3N1': 'Nissan (Mexico)',
  'JF1': 'Subaru', 'JF2': 'Subaru', '4S3': 'Subaru (USA)', '4S4': 'Subaru (USA)', 'JM1': 'Mazda', '3MZ': 'Mazda (Mexico)',
  'JA3': 'Mitsubishi', 'JA4': 'Mitsubishi', 'JS1': 'Suzuki',
  '1FA': 'Ford', '1FT': 'Ford (truck)', '1FM': 'Ford (MPV)', '3FA': 'Ford (Mexico)', '1LN': 'Lincoln',
  '1G1': 'Chevrolet', '1GC': 'Chevrolet (truck)', '2G1': 'Chevrolet (Canada)', '3GN': 'Chevrolet (Mexico)',
  '1GT': 'GMC (truck)', '1GK': 'GMC', '1G6': 'Cadillac', '1GY': 'Cadillac',
  '1C3': 'Chrysler', '1C4': 'Chrysler/Jeep/Dodge', '1C6': 'Ram', '2C3': 'Chrysler (Canada)', '1J4': 'Jeep', '1B3': 'Dodge',
  '5YJ': 'Tesla', '7SA': 'Tesla', 'LRW': 'Tesla (China)', '7G2': 'Tesla (truck)',
};
const _wmi2 = <String, String>{
  'JT': 'Toyota', 'JN': 'Nissan', 'JH': 'Honda', 'KM': 'Hyundai', 'KN': 'Kia', 'WB': 'BMW',
  'WD': 'Mercedes-Benz', 'WV': 'Volkswagen', 'WA': 'Audi', 'SA': 'UK manufacturer', 'VF': 'French manufacturer',
  'ZF': 'Italian manufacturer', 'LS': 'Chinese manufacturer', 'LF': 'Chinese manufacturer',
};

/// One open recall for a car, keyed by VIN. Fields are populated from a
/// manufacturer or NHTSA-style lookup; Revline ships no recall data itself —
/// the values are filled in at runtime when a lookup source is configured.
class RecallInfo {
  const RecallInfo({
    required this.recallId,
    required this.component,
    required this.consequence,
    required this.remedy,
    required this.manufacturer,
    required this.reportDate,
    this.nhtsaCampaignNumber,
  });

  /// Recall/campaign identifier, e.g. "24V-123".
  final String recallId;
  /// Affected component or system.
  final String component;
  /// What can happen if the recall is not addressed.
  final String consequence;
  /// Remedy, e.g. "dealer replaces part X free of charge".
  final String remedy;
  /// Manufacturer that issued the recall.
  final String manufacturer;
  /// Date the recall was reported.
  final DateTime reportDate;
  /// NHTSA campaign number when the source is NHTSA (US).
  final String? nhtsaCampaignNumber;

  Map<String, Object?> toJson() => {
        'recallId': recallId,
        'component': component,
        'consequence': consequence,
        'remedy': remedy,
        'manufacturer': manufacturer,
        'reportDate': reportDate.toIso8601String(),
        if (nhtsaCampaignNumber != null) 'nhtsaCampaignNumber': nhtsaCampaignNumber,
      };

  factory RecallInfo.fromJson(Map<String, dynamic> j) => RecallInfo(
        recallId: (j['recallId'] ?? '') as String,
        component: (j['component'] ?? '') as String,
        consequence: (j['consequence'] ?? '') as String,
        remedy: (j['remedy'] ?? '') as String,
        manufacturer: (j['manufacturer'] ?? '') as String,
        reportDate: DateTime.tryParse(j['reportDate'] as String? ?? '') ?? DateTime.now(),
        nhtsaCampaignNumber: j['nhtsaCampaignNumber'] as String?,
      );
}
