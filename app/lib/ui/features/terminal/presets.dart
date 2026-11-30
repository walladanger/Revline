/// Hardcoded terminal presets: every ELM327 command the console offers, with
/// a one-line explanation of what it does, grouped for the UI, plus the VW
/// module header setups and the service-capture sequences.
///
/// Safety: [CommandKind.write], [CommandKind.session] and [CommandKind.security]
/// are "dangerous" — they can change state on the car. The console gates those
/// behind a one-time acknowledgement. Reads, adapter queries and header setups
/// are always allowed.
library;

enum CommandKind { read, write, session, security, adapter, moduleHeader }

/// One command the console can send, with a human explanation.
class TerminalCommand {
  const TerminalCommand(this.command, this.explanation, this.kind);

  final String command;
  final String explanation;
  final CommandKind kind;

  bool get dangerous =>
      kind == CommandKind.write ||
      kind == CommandKind.session ||
      kind == CommandKind.security;
}

/// A named set of [TerminalCommand]s shown under one heading.
class TerminalGroup {
  const TerminalGroup(this.name, this.commands);

  final String name;
  final List<TerminalCommand> commands;
}

/// A guided capture walk for one service slot: tap each step in order, and the
/// transcript records the whole session for `capture_to_procedure.py`.
class TerminalSequence {
  const TerminalSequence(this.id, this.title, this.steps);

  final String id;
  final String title;
  final List<TerminalCommand> steps;

  bool get dangerous => steps.any((s) => s.dangerous);
}

// ── command catalogue ────────────────────────────────────────────────────────

const _read = CommandKind.read;
const _write = CommandKind.write;
const _session = CommandKind.session;
const _adapter = CommandKind.adapter;
const _module = CommandKind.moduleHeader;

const terminalGroups = <TerminalGroup>[
  TerminalGroup('Identify', [
    TerminalCommand('ATI', 'Chip and firmware version', _adapter),
    TerminalCommand('AT@1', 'Device description (manufacturer string)', _adapter),
    TerminalCommand('AT@2', 'Device identifier (serial / version)', _adapter),
    TerminalCommand('ATDP', 'Describe the active protocol in words', _adapter),
    TerminalCommand('ATDPN', 'Active protocol as a number (A=auto, 6=CAN 11-bit)', _adapter),
  ]),
  TerminalGroup('Power', [
    TerminalCommand('ATRV', 'Battery voltage read by the adapter', _adapter),
  ]),
  TerminalGroup('Protocol', [
    TerminalCommand('ATSP0', 'Auto-detect the protocol', _adapter),
    TerminalCommand('ATSP3', 'ISO 9141-2 (K-line, 5-baud init)', _adapter),
    TerminalCommand('ATSP4', 'SAE J1850 PWM (Ford)', _adapter),
    TerminalCommand('ATSP5', 'SAE J1850 VPW (GM)', _adapter),
    TerminalCommand('ATSP6', 'ISO 15765-4 CAN, 11-bit, 500 kbps', _adapter),
    TerminalCommand('ATSP7', 'ISO 15765-4 CAN, 29-bit, 500 kbps', _adapter),
    TerminalCommand('ATSP8', 'ISO 15765-4 CAN, 11-bit, 250 kbps', _adapter),
    TerminalCommand('ATSP9', 'ISO 15765-4 CAN, 29-bit, 250 kbps', _adapter),
  ]),
  TerminalGroup('Echo & format', [
    TerminalCommand('ATE0', 'Echo off', _adapter),
    TerminalCommand('ATE1', 'Echo on', _adapter),
    TerminalCommand('ATL0', 'Linefeeds off', _adapter),
    TerminalCommand('ATL1', 'Linefeeds on', _adapter),
    TerminalCommand('ATS0', 'Spaces between bytes off', _adapter),
    TerminalCommand('ATS1', 'Spaces between bytes on', _adapter),
    TerminalCommand('ATH0', 'Headers off', _adapter),
    TerminalCommand('ATH1', 'Headers on (needed for captures)', _adapter),
    TerminalCommand('ATAL', 'Allow long (multi-line) responses', _adapter),
    TerminalCommand('ATCAF0', 'CAN auto-formatting off (raw frames)', _adapter),
    TerminalCommand('ATCAF1', 'CAN auto-formatting on', _adapter),
    TerminalCommand('ATCFC0', 'ISO-TP flow control off', _adapter),
    TerminalCommand('ATCFC1', 'ISO-TP flow control on', _adapter),
    TerminalCommand('ATR0', 'Do not wait for responses', _adapter),
    TerminalCommand('ATR1', 'Wait for responses', _adapter),
  ]),
  TerminalGroup('Adapter', [
    TerminalCommand('ATZ', 'Full reset (re-initialises the adapter)', _adapter),
    TerminalCommand('ATD', 'Reset to factory defaults', _adapter),
    TerminalCommand('ATWS', 'Warm start (soft reset, no full init)', _adapter),
    TerminalCommand('ATST', 'Self-test (OBDLink / ST chips)', _adapter),
  ]),
  TerminalGroup('Live data', [
    TerminalCommand('0100', 'Which PIDs 01–20 are supported', _read),
    TerminalCommand('0101', 'Monitor status since DTC clear', _read),
    TerminalCommand('0104', 'Calculated engine load (%)', _read),
    TerminalCommand('0105', 'Engine coolant temperature', _read),
    TerminalCommand('0106', 'Short-term fuel trim, bank 1', _read),
    TerminalCommand('0107', 'Long-term fuel trim, bank 1', _read),
    TerminalCommand('010B', 'Intake manifold absolute pressure', _read),
    TerminalCommand('010C', 'Engine RPM', _read),
    TerminalCommand('010D', 'Vehicle speed', _read),
    TerminalCommand('010E', 'Ignition timing advance', _read),
    TerminalCommand('010F', 'Intake air temperature', _read),
    TerminalCommand('0110', 'Mass air flow rate', _read),
    TerminalCommand('0111', 'Throttle position', _read),
    TerminalCommand('011C', 'OBD standard this car meets', _read),
    TerminalCommand('011F', 'Runtime since engine start', _read),
    TerminalCommand('0120', 'Which PIDs 21–40 are supported', _read),
    TerminalCommand('0121', 'Distance travelled with MIL on', _read),
    TerminalCommand('0131', 'Distance travelled since DTC clear', _read),
    TerminalCommand('0142', 'Control module voltage', _read),
    TerminalCommand('0146', 'Ambient air temperature', _read),
    TerminalCommand('0151', 'Time since engine start', _read),
  ]),
  TerminalGroup('Vehicle info', [
    TerminalCommand('0900', 'Which Mode 09 PIDs are supported', _read),
    TerminalCommand('0902', 'Vehicle Identification Number', _read),
    TerminalCommand('0904', 'Calibration ID', _read),
    TerminalCommand('0906', 'Calibration Verification Number', _read),
    TerminalCommand('090A', 'ECU name', _read),
    TerminalCommand('090D', 'In-use performance tracking', _read),
  ]),
  TerminalGroup('Fault codes', [
    TerminalCommand('03', 'Stored (confirmed) fault codes', _read),
    TerminalCommand('07', 'Pending fault codes', _read),
    TerminalCommand('0A', 'Permanent fault codes', _read),
    TerminalCommand('04', 'Clear fault codes (writes)', _write),
  ]),
  TerminalGroup('VW modules', [
    TerminalCommand('ATSH 7E0', 'Engine electronics (01) — set header', _module),
    TerminalCommand('ATSH 7E1', 'Transmission electronics (02) — set header', _module),
    TerminalCommand('ATSH 713', 'Brake electronics ABS/ESC (03) — set header', _module),
    TerminalCommand('ATSH 746', 'Climate control (08) — set header', _module),
    TerminalCommand('ATSH 70E', 'Central electrics (09) — set header', _module),
    TerminalCommand('ATSH 715', 'Airbag (15) — set header', _module),
    TerminalCommand('ATSH 70C', 'Steering column electronics (16) — set header', _module),
    TerminalCommand('ATSH 714', 'Instrument cluster (17) — set header', _module),
    TerminalCommand('ATSH 710', 'Diagnostic gateway (19) — set header', _module),
    TerminalCommand('ATSH 74A', 'Driver door (42) — set header', _module),
    TerminalCommand('ATSH 712', 'Power steering (44) — set header', _module),
    TerminalCommand('ATSH 74B', 'Passenger door (52) — set header', _module),
    TerminalCommand('ATSH 752', 'Parking brake EPB (53) — set header', _module),
    TerminalCommand('ATSH 773', 'Infotainment (5F) — set header', _module),
  ]),
];

/// Service-capture walks: tap each step in order, then Save transcript and feed
/// it to `capture_to_procedure.py --slot <id>`. Byte sequences are the current
/// placeholders to confirm against the car before marking verified.
const terminalSequences = <TerminalSequence>[
  TerminalSequence('oil_reset', 'Oil service reset', [
    TerminalCommand('ATSH 714', 'Set header for the instrument cluster (17)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('2E22030000', 'Reset the oil-service reminder', _write),
    TerminalCommand('222203', 'Read back distance to next oil service', _read),
  ]),
  TerminalSequence('inspection_reset', 'Inspection reset', [
    TerminalCommand('ATSH 714', 'Set header for the instrument cluster (17)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('2E22040000', 'Reset the inspection reminder', _write),
    TerminalCommand('222204', 'Read back distance to next inspection', _read),
  ]),
  TerminalSequence('epb_open', 'EPB — retract for pad change', [
    TerminalCommand('ATSH 752', 'Set header for the parking brake (53)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('31010320', 'Start "pistons back for pad change" routine', _write),
    TerminalCommand('31030320', 'Read the routine result', _read),
  ]),
  TerminalSequence('epb_close', 'EPB — close (normal operation)', [
    TerminalCommand('ATSH 752', 'Set header for the parking brake (53)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('31010321', 'Start "close after pad change" routine', _write),
    TerminalCommand('31030321', 'Read the routine result', _read),
  ]),
  TerminalSequence('battery_register', 'Battery registration', [
    TerminalCommand('ATSH 710', 'Set header for the diagnostic gateway (19)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('2E04F2014600', 'Register the new battery (adaptation write)', _write),
    TerminalCommand('2204F2', 'Read back the battery data', _read),
  ]),
  TerminalSequence('throttle_adapt', 'Throttle body adaptation', [
    TerminalCommand('ATSH 7E0', 'Set header for the engine electronics (01)', _module),
    TerminalCommand('1003', 'Open extended diagnostic session', _session),
    TerminalCommand('31010060', 'Start throttle adaptation', _write),
    TerminalCommand('31030060', 'Read the adaptation result', _read),
  ]),
];
