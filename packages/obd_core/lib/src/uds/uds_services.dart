/// UDS (ISO 14229-1) service and negative-response reference tables, plus the
/// common VW-group diagnostic identifiers. Written from the public standard
/// facts (service byte → name, NRC byte → meaning), clean-room — not copied
/// from any decompiled app. Used by the module scan and the UDS terminal.
library;

/// Diagnostic service identifiers (SID). The positive response echoes
/// `sid + 0x40`; a negative response is `7F <sid> <nrc>`.
class UdsService {
  const UdsService(this.sid, this.name, {this.needsSession = true});
  final int sid;
  final String name;

  /// False for the always-available diagnostic-session / tester-present /
  /// ECU-reset services (usable before entering an extended session).
  final bool needsSession;

  String get hex => sid.toRadixString(16).toUpperCase().padLeft(2, '0');
  int get positiveSid => sid + 0x40;
}

const udsServices = <int, UdsService>{
  0x01: UdsService(0x01, 'Universal online session', needsSession: false),
  0x02: UdsService(0x02, 'Speed measurement', needsSession: false),
  0x03: UdsService(0x03, 'Execute stored routine', needsSession: false),
  0x04: UdsService(0x04, 'Clear diagnostic information', needsSession: false),
  0x05: UdsService(0x05, 'Enable condition in specified memory address', needsSession: false),
  0x06: UdsService(0x06, 'Pre-programming', needsSession: false),
  0x07: UdsService(0x07, 'Restart routine', needsSession: false),
  0x08: UdsService(0x08, 'Read received message', needsSession: false),
  0x09: UdsService(0x09, 'Identify', needsSession: false),
  0x0A: UdsService(0x0A, 'Periodic data download', needsSession: false),
  0x0B: UdsService(0x0B, 'Communication control'),
  0x0C: UdsService(0x0C, 'Clear and download'),
  0x0D: UdsService(0x0D, 'Periodic data upload'),
  0x0E: UdsService(0x0E, 'Information download'),
  0x0F: UdsService(0x0F, 'Information upload'),
  0x10: UdsService(0x10, 'Diagnostic session control', needsSession: false),
  0x11: UdsService(0x11, 'ECU reset', needsSession: false),
  0x21: UdsService(0x21, 'Read data by periodical identifier'),
  0x22: UdsService(0x22, 'Read data by identifier'),
  0x23: UdsService(0x23, 'Read memory by address'),
  0x24: UdsService(0x24, 'Read scaling data by identifier'),
  0x25: UdsService(0x25, 'Authentication'),
  0x26: UdsService(0x26, 'Read data by periodical identifier'),
  0x27: UdsService(0x27, 'Security access'),
  0x28: UdsService(0x28, 'Communication control'),
  0x29: UdsService(0x29, 'Authentication'),
  0x2A: UdsService(0x2A, 'Read data by periodical identifier'),
  0x2C: UdsService(0x2C, 'Dynamically define data identifier'),
  0x2D: UdsService(0x2D, 'Read memory by length'),
  0x2E: UdsService(0x2E, 'Write data by identifier'),
  0x2F: UdsService(0x2F, 'Input output control by identifier'),
  0x30: UdsService(0x30, 'Input output control by identifier'),
  0x31: UdsService(0x31, 'Routine control'),
  0x34: UdsService(0x34, 'Request download'),
  0x35: UdsService(0x35, 'Transfer data'),
  0x36: UdsService(0x36, 'Request transfer exit'),
  0x37: UdsService(0x37, 'Request file transfer'),
  0x38: UdsService(0x38, 'Request download'),
  0x39: UdsService(0x39, 'Write memory by address'),
  0x3A: UdsService(0x3A, 'Read scaling data by periodic identifier'),
  0x3B: UdsService(0x3B, 'Write data by mirror'),
  0x3C: UdsService(0x3C, 'Reserve'),
  0x3D: UdsService(0x3D, 'Read IPSC extended data identifier'),
  0x3E: UdsService(0x3E, 'Tester present', needsSession: false),
  0x80: UdsService(0x80, 'Control DTC setting'),
  0x81: UdsService(0x81, 'Start routine of simple routines for reading'),
  0x82: UdsService(0x82, 'Start routine'),
  0x83: UdsService(0x83, 'Routine feedback'),
  0x84: UdsService(0x84, 'Stop routine'),
  0x85: UdsService(0x85, 'Control operation DTC'),
  0x86: UdsService(0x86, 'Response on event'),
  0x87: UdsService(0x87, 'Link control'),
  0x88: UdsService(0x88, 'Read DTC information'),
  0x89: UdsService(0x89, 'Read vehicle information'),
  0x8A: UdsService(0x8A, 'Write DTC information'),
  0x8B: UdsService(0x8B, 'Show current data by identifier'),
  0x8C: UdsService(0x8C, 'Show stored data by identifier'),
  0x8D: UdsService(0x8D, 'Show scaling data by identifier'),
  0x8F: UdsService(0x8F, 'Reset memory for read data by identifier'),
};

/// Look up a service by SID; null for unknown.
UdsService? udsService(int sid) => udsServices[sid];

/// ISO 14229-1 negative response codes (NRC).
const udsNrcs = <int, String>{
  0x00: 'General reject',
  0x10: 'General reject',
  0x11: 'Service not supported',
  0x12: 'Sub-function not supported in active diagnostic session',
  0x13: 'Incorrect message length or invalid format',
  0x14: 'Response too long',
  0x15: 'Response too long',
  0x21: 'Busy (repeat request)',
  0x22: 'Conditions not correct or sequence not complete',
  0x23: 'Request sequence error',
  0x24: 'Request sequence error',
  0x25: 'Frequency not correct',
  0x26: 'Failure prevents execution of service',
  0x31: 'Request out of range',
  0x33: 'Security access denied',
  0x34: 'Authentication required',
  0x35: 'Invalid key',
  0x36: 'Exceed number of attempts',
  0x37: 'Required time delay not expired',
  0x38: 'Secure data transmission required',
  0x3F: 'Reserved by specific standard',
  0x41: 'No message received / sub-function not active',
  0x42: 'General programming failure',
  0x43: 'Programming failure',
  0x50: 'Software type / data set combination mismatch',
  0x51: 'Inappropriate access type',
  0x52: 'Software type / dependency mismatch',
  0x53: 'Invalid address',
  0x54: 'Data size error',
  0x55: 'Flash download error',
  0x56: 'Image not available or transfer damaged',
  0x57: 'No transaction active',
  0x58: 'Lost synchronization',
  0x59: 'Unverified software',
  0x5A: 'Encrypted data upload error',
  0x5B: 'Unsupported access mode for requested operation',
  0x5C: 'File is not compatible with requested function',
  0x5D: 'Invalid file reference',
  0x60: 'Encrypted download error',
  0x70: 'Upload to client tool not completed',
  0x71: 'Supervision relation does not exist anymore',
  0x72: 'General programming failure',
  0x73: 'Wrong block sequence counter',
  0x74: 'Request transfer exit failure',
  0x75: 'Transfer suspended',
  0x76: 'Transfer data size error',
  0x77: 'Request sequence timeout',
  0x78: 'Request in progress',
  0x7D: 'Sub-function not supported in active session',
  0x7E: 'Instant response too long',
  0x7F: 'Run-time limit exceeded',
  0x81: 'Request transferred too large for device',
  0x82: 'Sub-function not supported in active component',
  0x83: 'Runtime error',
  0x84: 'Request in sequence error',
  0x85: 'Breakpoint',
  0x90: 'Data stream not supported',
  0x91: 'Data stream not supported',
  0x92: 'Data stream not supported',
  0x93: 'Write wrong config',
  0x94: 'Wrong config',
  0x95: 'Engine is running',
  0x96: 'Voltage is too low',
  0x97: 'Resource temporarily not available',
  0x98: 'Data compression not supported',
  0x99: 'Decompression not supported',
  0x9A: 'Decryption not supported',
  0xA0: 'Service requires authentication and the authentication condition is not met',
  0xA1: 'Refused authentication',
  0xA2: 'Invalid certificate / exchange key',
  0xA3: 'Ownership mismatch',
  0xA4: 'Certificate invalid',
  0xA5: 'Certificate expired',
  0xA6: 'Certificate signature check fail',
  0xA7: 'Certificate revoked',
  0xA8: 'Certificate not yet valid',
  0xA9: 'Certificate verification failed due to an incorrect chain length',
  0xAA: 'Denied',
  0xAB: 'Denied',
  0xAC: 'Denied',
  0xAD: 'Authentication required',
  0xAE: 'Access denied',
  0xAF: 'Authentication required',
  0xB0: 'Authentication required',
  0xE0: 'Binary transfer data mismatched format',
  0xE1: 'Request download not accepted',
  0xE2: 'Negative response from transport side',
  0xF0: 'Manual',
  0xFF: 'Unknown',
};

/// Friendly NRC text; falls back to the raw byte.
String udsNrcText(int nrc) =>
    udsNrcs[nrc] ?? 'NRC 0x${nrc.toRadixString(16).toUpperCase().padLeft(2, '0')}';

/// Common VW-group ReadDataByIdentifier DIDs (ISO 14229 + VW-specific).
const udsDidNames = <int, String>{
  0xF100: 'Vehicle identification (VIN)',
  0xF110: 'ECU serial number',
  0xF120: 'VIN / data identifier',
  0xF150: 'Brake equipment information',
  0xF151: 'Clutch equipment information',
  0xF152: 'Gearbox equipment information',
  0xF153: 'Engine equipment information',
  0xF15A: 'Homologation number',
  0xF15B: 'Homologation number',
  0xF15E: 'Homologation number',
  0xF160: 'Binary data storage',
  0xF161: 'Binary data storage',
  0xF16A: 'Binary data storage',
  0xF180: 'Boot software identification',
  0xF181: 'Application software identification',
  0xF187: 'Part number (spare part)',
  0xF188: 'ECU hardware identification',
  0xF189: 'ECU software identification',
  0xF18A: 'ECU software identification',
  0xF18B: 'ECU software identification',
  0xF18C: 'ECU hardware identification',
  0xF190: 'VIN / data identifier',
  0xF191: 'System name (ECU designation)',
  0xF192: 'ECU manufacturing date',
  0xF193: 'ECU manufacturing date',
  0xF195: 'Software version data identifier',
  0xF197: 'System name (short)',
  0xF1A4: 'ECU hardware identification',
  0xF1A5: 'ECU software identification',
  0xF1AA: 'ECU hardware identification',
  0xF1AB: 'ECU hardware identification',
  0xF1AC: 'ECU hardware identification',
  0xF1CA: 'Battery installation',
  0xF1CB: 'Engine oil grade',
  0x0600: 'VW long coding',
  0x0604: 'Adaptation values',
  0x0605: 'Coding',
  0x0606: 'Adaptation',
  0x0615: 'Coding',
  0xF001: 'Flash status',
  0xF002: 'Flash status',
};

/// Friendly DID name; falls back to the raw DID.
String udsDidName(int did) =>
    udsDidNames[did] ?? 'DID 0x${did.toRadixString(16).toUpperCase().padLeft(4, '0')}';

/// Reset types for service 0x11.
const udsResetTypes = <int, String>{
  0x01: 'Hard reset',
  0x02: 'Key-off/on reset',
  0x03: 'Soft reset',
  0x04: 'Enable rapid power shutdown',
};

/// Session types for service 0x10.
const udsSessionTypes = <int, String>{
  0x01: 'Default session',
  0x02: 'Programming session',
  0x03: 'Extended diagnostic session',
};

/// Sub-function (parameter) names for service 0x27 SecurityAccess. The
/// request-seed sub-function is odd (01, 03, …); sending the key is the next
/// even value (02, 04, …).
String udsSecurityLevelText(int level) => level.isOdd
    ? 'requestSeed (level 0x${level.toRadixString(16).toUpperCase()})'
    : 'sendKey (level 0x${(level - 1).toRadixString(16).toUpperCase()})';
