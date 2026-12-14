import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../transport.dart';
import 'tp20_sim.dart';

/// A software ELM327 v2.2 on an ISO 15765-4 CAN 11/500 bus with a simulated
/// petrol turbo engine (ECM 7E8) and a transmission module (TCM 7E9).
///
/// It speaks the real text protocol, so demo mode exercises exactly the same
/// parser/session code as a physical adapter.
class DemoElm327 {
  DemoElm327({DateTime Function()? clock, this.startOdometerKm = 192015})
      : _clock = clock ?? DateTime.now {
    _t0 = _clock();
    _lastTick = _t0;
  }

  final DateTime Function() _clock;
  final double startOdometerKm;
  late final DateTime _t0;
  late DateTime _lastTick;

  // Adapter settings.
  bool echo = true;
  bool linefeeds = false;
  bool spaces = true;
  bool headers = false;

  /// Request header set with ATSH (7DF = functional OBD broadcast).
  String txHeader = '7DF';

  /// `ATCAF0`: raw CAN, one frame per command line (VW TP2.0 needs it).
  bool autoFormat = true;

  /// Receive filter from `ATCRA` or `ATCF` + `ATCM` (null = no filter).
  int? _filterId;
  int _filterMask = 0x7FF;

  /// `ATR0`: send without waiting for answers.
  bool responses = true;

  /// `ATV1`: raw frames go out with their own length. Off (the default), the
  /// ISO 15765 protocols pad every frame to 8 bytes, as the real chip does.
  bool variableDlc = false;

  /// `ATCFC1` (default): an ISO-TP flow control after every received frame
  /// whose first nibble is 1 (an ISO-TP first frame), also with `ATCAF0`.
  bool flowControl = true;

  /// Flow controls the chip would have put on the bus in raw mode (a TP2.0
  /// module can take one for a data frame). Not sent to the simulated bus.
  int flowControlsSent = 0;

  /// The demo car's older modules, reached over VW TP2.0 on raw CAN (demo
  /// identifiers). Tests can swap in other modules.
  Tp20SimBus tp20Bus = Tp20SimBus(demoTp20Modules());

  /// Simulated VW-group UDS control modules: request id → (response id, data).
  static const udsModules = <String, _DemoModule>{
    '7E0': _DemoModule('7E8', '06J906027DN', '8270', 'H13', 'MED17.5.2', '0100250A2D07600000', [(0x01, 0x71, 0x00, 0x09), (0x04, 0x20, 0x00, 0x08)]),
    '7E1': _DemoModule('7E9', '02E300051T', '4108', 'H01', 'GSG DQ250-6F', '0000000000000000', []),
    '713': _DemoModule('77D', '3AA614109AF', '0130', 'H03', 'ESP MK60EC1', '00A01E3C00620F', [(0xC1, 0x00, 0x87, 0x28)]),
    '715': _DemoModule('77F', '3AA959655', '0712', 'H05', 'AirbagVW10', '12341200001410', []),
    '714': _DemoModule('77E', '3AA920870B', '0207', 'H08', 'KOMBI', '0D1F0400E0', []),
    '710': _DemoModule('77A', '7N0907530', '1204', 'H07', 'J533 Gateway', '', []),
    '70E': _DemoModule('778', '3AA937049C', '0262', 'H52', 'BCM PQ46', '18A00A042C0D0480', [(0x90, 0x52, 0x13, 0x08)]),
    '752': _DemoModule('7BC', '3AA907801A', '0410', 'H11', 'EPB PQ46', '', []),
  };

  /// Demo-only: switch the simulated engine off so service functions can run.
  /// With the engine off the car coasts to a stop and RPM reads 0.
  bool engineRunning = true;

  /// Demo/test only: force the battery voltage ATRV reports (null = simulated).
  double? batteryVoltsOverride;

  // ── Clone quirks, for tests (all off = a well-behaved v2.2) ──

  /// Ignition off: the adapter answers AT commands, the car answers nothing
  /// ("SEARCHING..." then "UNABLE TO CONNECT").
  bool ignitionOn = true;

  /// The next N non-empty commands get no answer at all, not even a prompt,
  /// like a clone that swallows the first ATZ after power-up.
  int muteReplies = 0;

  /// AT commands (without the "AT", e.g. "M0") this clone answers with `?`.
  final rejectAt = <String>{};

  /// Commands (e.g. "ATAL" or "0100") answered with STOPPED the first time.
  final stopOnce = <String>{};

  /// Every AT command the adapter received, in order (test inspection).
  final atLog = <String>[];

  /// Brown-out: the chip restarts on its own and forgets every setting.
  void simulateReset() {
    txHeader = '7DF';
    _rawDefaults();
    _sessions.clear();
    echo = true;
    linefeeds = false;
    spaces = true;
    headers = false;
  }

  // Simulated service state (demo identifiers, not real VW values).
  final _sessions = <String, int>{}; // module tx → active UDS session

  /// Test hook: the UDS session the simulated module at [tx] is in (1 = default).
  int udsSession(String tx) => _sessions[tx] ?? 1;
  int oilServiceKm = 640;
  int inspectionKm = 2150;
  String epbState = 'closed';
  List<int> batteryData = [0x01, 0x3C, 0x00]; // type 01, 60 Ah
  bool throttleAdapted = false;
  final _routineDone = <String>{};

  // Simulated vehicle state.
  double _speed = 0; // km/h
  double _distanceKm = 0;
  int _gear = 1;
  final _stored = <String>['P0171', 'P0420'];
  final _pending = <String>['P0301'];
  bool get _mil => _stored.isNotEmpty;

  static const vin = 'WVWBN7AN7EE512345';

  double get _t => _clock().difference(_t0).inMilliseconds / 1000;

  /// Throttle follows a repeating 40 s drive cycle: idle → pull → cruise → WOT → coast.
  double get throttle {
    if (!engineRunning) return 0;
    final p = _t % 40;
    final wobble = 2 * math.sin(_t * 1.7);
    if (p < 5) return 0;
    if (p < 12) return (55 + wobble).clamp(0, 100);
    if (p < 25) return (18 + wobble).clamp(0, 100);
    if (p < 30) return (88 + wobble).clamp(0, 100);
    return 0;
  }

  void _tick() {
    final now = _clock();
    final dt = now.difference(_lastTick).inMilliseconds / 1000;
    _lastTick = now;
    if (dt <= 0) return;
    final steps = (dt / 0.05).ceil().clamp(1, 2000);
    final h = dt / steps;
    for (var i = 0; i < steps; i++) {
      final accel = throttle * 0.11 - 0.012 * _speed - (throttle == 0 ? 1.6 : 0);
      _speed = (_speed + accel * h * 3.6).clamp(0, 230);
      _distanceKm += _speed * h / 3600;
    }
    const up = [0, 22, 42, 65, 90, 120];
    _gear = 1;
    for (var g = 1; g < up.length; g++) {
      if (_speed > up[g]) _gear = g + 1;
    }
  }

  double get rpm {
    if (!engineRunning) return 0;
    if (_speed < 3) return 780 + 20 * math.sin(_t * 3);
    const ratios = [0, 115.0, 64.0, 43.0, 33.0, 26.5, 22.0];
    return (_speed * ratios[_gear]).clamp(900, 6800);
  }

  double get coolant => 20 + 72 * (1 - math.exp(-_t / 90));
  double get load => (16 + throttle * 0.82).clamp(0, 100);
  double get mapKpa => throttle > 70 ? 100 + (throttle - 70) * 4 : 32 + throttle * 0.95;
  double get maf => rpm * load / 2200;
  double get odometer => startOdometerKm + _distanceKm;

  /// Process one command line (without CR). Returns the text to send back,
  /// not including the final prompt.
  String handle(String rawCmd) {
    _tick();
    final cmd = rawCmd.toUpperCase().replaceAll(' ', '');
    final eol = linefeeds ? '\r\n' : '\r';
    final echoed = echo ? '$rawCmd$eol' : '';
    if (cmd.isEmpty) return echoed;
    if (cmd.startsWith('AT')) atLog.add(cmd);
    if (stopOnce.remove(cmd)) return '${echoed}STOPPED$eol';
    if (cmd.startsWith('AT')) {
      if (rejectAt.contains(cmd.substring(2))) return '$echoed?$eol';
      return echoed + _at(cmd.substring(2)) + eol;
    }
    if (cmd.startsWith('ST')) return '$echoed?$eol'; // not an STN chip
    if (!RegExp(r'^[0-9A-F]+$').hasMatch(cmd) || cmd.length < 2) return '$echoed?$eol';
    if (!ignitionOn) return '${echoed}SEARCHING...${eol}UNABLE TO CONNECT$eol';
    if (!autoFormat) {
      final lines = _raw(cmd);
      if (!responses) return echoed;
      if (lines.isEmpty) return '${echoed}NO DATA$eol';
      return echoed + lines.join(eol) + eol;
    }
    final frames = _obd(cmd);
    if (frames.isEmpty) return '${echoed}NO DATA$eol';
    return echoed + frames.join(eol) + eol;
  }

  void _rawDefaults() {
    autoFormat = true;
    _filterId = null;
    _filterMask = 0x7FF;
    responses = true;
    variableDlc = false;
    flowControl = true;
  }

  /// One raw CAN frame (ATCAF0): the TP2.0 modules answer; lines as an
  /// ELM327 prints them, filtered like ATCRA / ATCF+ATCM.
  List<String> _raw(String cmd) {
    if (cmd.length.isOdd || cmd.length > 16) return const [];
    final data = [for (var i = 0; i < cmd.length; i += 2) int.parse(cmd.substring(i, i + 2), radix: 16)];
    if (!variableDlc) data.addAll(List.filled(8 - data.length, 0x00));
    final id = int.tryParse(txHeader, radix: 16) ?? 0x7DF;
    final out = <String>[];
    for (final f in tp20Bus.send(CanFrame(id, data))) {
      if (_filterId != null && (f.id & _filterMask) != (_filterId! & _filterMask)) continue;
      if (flowControl && f.data.isNotEmpty && f.data[0] >> 4 == 1) flowControlsSent++;
      final hex = [for (final b in f.data) b.toRadixString(16).toUpperCase().padLeft(2, '0')];
      final idText = f.id.toRadixString(16).toUpperCase().padLeft(3, '0');
      if (!headers) {
        out.add(hex.join(spaces ? ' ' : ''));
      } else {
        out.add(spaces ? '$idText ${hex.join(' ')}' : '$idText${hex.join()}');
      }
    }
    return out;
  }

  String _at(String c) {
    if (c.startsWith('SH')) {
      txHeader = c.substring(2);
      return 'OK';
    }
    if (c.startsWith('CRA')) {
      final v = c.substring(3);
      if (v.isEmpty) {
        _filterId = null;
      } else if (v.contains('X')) {
        _filterId = int.parse(v.replaceAll('X', '0'), radix: 16);
        _filterMask = int.parse([for (final ch in v.split('')) ch == 'X' ? '0' : 'F'].join(), radix: 16) & 0x7FF;
      } else {
        _filterId = int.parse(v, radix: 16);
        _filterMask = 0x7FF;
      }
      return 'OK';
    }
    if (c.startsWith('CF') && c.length > 2 && !c.startsWith('CFC')) {
      _filterId = int.tryParse(c.substring(2), radix: 16);
      return 'OK';
    }
    if (c.startsWith('CM') && c.length > 2) {
      _filterMask = (int.tryParse(c.substring(2), radix: 16) ?? 0x7FF) & 0x7FF;
      return 'OK';
    }
    switch (c) {
      case 'CAF0':
        autoFormat = false;
      case 'CAF1':
        autoFormat = true;
      case 'V0':
        variableDlc = false;
      case 'V1':
        variableDlc = true;
      case 'CFC0':
        flowControl = false;
      case 'CFC1':
        flowControl = true;
      case 'R0':
        responses = false;
      case 'R1':
        responses = true;
      case 'AR':
        _filterId = null;
        _filterMask = 0x7FF;
      case 'Z':
        txHeader = '7DF';
        _rawDefaults();
        _sessions.clear();
        echo = true;
        linefeeds = false;
        spaces = true;
        headers = false;
        return '\rELM327 v2.2';
      case 'WS':
        return 'ELM327 v2.2';
      case 'D': // all settings back to defaults (echo on, spaces on, headers off)
        _rawDefaults();
        echo = true;
        spaces = true;
        headers = false;
        linefeeds = false;
      case 'I':
        return 'ELM327 v2.2';
      case '@1':
        return 'EFI Demo ECU';
      case 'IGN':
        return ignitionOn && rpm > 0 ? 'ON' : 'OFF';
      case 'RV':
        if (batteryVoltsOverride != null) return '${batteryVoltsOverride!.toStringAsFixed(1)}V';
        return '${rpm > 500 ? (14.0 + 0.1 * math.sin(_t)).toStringAsFixed(1) : '12.6'}V';
      case 'DP':
        return 'AUTO, ISO 15765-4 (CAN 11/500)';
      case 'DPN':
        return 'A6';
      case 'E0':
        echo = false;
      case 'E1':
        echo = true;
      case 'L0':
        linefeeds = false;
      case 'L1':
        linefeeds = true;
      case 'S0':
        spaces = false;
      case 'S1':
        spaces = true;
      case 'H0':
        headers = false;
      case 'H1':
        headers = true;
      default:
        break; // ATAT1, ATSP0, ATST.., ATCAF1 ... all accepted
    }
    return 'OK';
  }

  /// Returns formatted lines for the request, or [] for NO DATA.
  List<String> _obd(String cmd) {
    final mode = cmd.substring(0, 2);
    final uds = udsModules[txHeader];
    if (txHeader != '7DF' && const {'10', '22', '19', '2E', '31', '3E'}.contains(mode)) {
      if (uds == null) return const []; // nothing at this address
      return _udsReply(uds, cmd);
    }
    var rest = cmd.substring(2);
    // Optional trailing "expected responses" digit (e.g. 010C1).
    if (mode == '01' && rest.length.isOdd) rest = rest.substring(0, rest.length - 1);
    switch (mode) {
      case '01':
        return _mode01(rest);
      case '02':
        return _mode02(rest);
      case '03':
        return [_frame('7E8', _dtcPayload(0x43, _stored))];
      case '07':
        return [_frame('7E8', _dtcPayload(0x47, _pending))];
      case '0A':
        return [_frame('7E8', [0x4A, 0x00])];
      case '04':
        _stored.clear();
        _pending.clear();
        return [_frame('7E8', [0x44])];
      case '09':
        return _mode09(rest);
      default:
        return const [];
    }
  }

  static const supported = <int>{
    0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11,
    0x13, 0x14, 0x15, 0x1C, 0x1F, 0x20, 0x21, 0x2F, 0x30, 0x31, 0x33, 0x3C, 0x40,
    0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x49, 0x4A, 0x4C, 0x51, 0x5C, 0x60, 0x62, 0x80, 0xA0, 0xA6,
  };

  List<int> _bitmask(int base) {
    final out = [0, 0, 0, 0];
    for (var i = 1; i <= 32; i++) {
      if (supported.contains(base + i)) out[(i - 1) ~/ 8] |= 0x80 >> ((i - 1) % 8);
    }
    return out;
  }

  List<int>? _pidData(int pid) {
    int u8(double v) => v.round().clamp(0, 255);
    List<int> u16(double v) {
      final x = v.round().clamp(0, 65535);
      return [x >> 8, x & 0xFF];
    }

    if (pid % 0x20 == 0) return supported.contains(pid) || pid == 0 ? _bitmask(pid) : null;
    if (!supported.contains(pid)) return null;
    final o2 = 0.45 + 0.4 * math.sin(_t * 6.3);
    return switch (pid) {
      0x01 => [(_mil ? 0x80 : 0) | _stored.length, 0x07, 0xE5, 0x00 | (_t < 20 ? 0x21 : 0x00)],
      0x03 => [coolant > 70 ? 0x02 : 0x01, 0x00],
      0x04 => [u8(load * 2.55)],
      0x05 => [u8(coolant + 40)],
      0x06 => [u8(128 + (2.5 * math.sin(_t * 0.9)) * 1.28)],
      0x07 => [u8(128 + 4.7 * 1.28)],
      0x0B => [u8(mapKpa)],
      0x0C => u16(rpm * 4),
      0x0D => [u8(_speed)],
      0x0E => [u8((14 + 18 * (1 - load / 100) + 64) * 2)],
      0x0F => [u8(29 + throttle * 0.08 + 40)],
      0x10 => u16(maf * 100),
      0x11 => [u8(throttle * 2.55)],
      0x13 => [0x03],
      0x14 => [u8(o2 * 200), u8(128 + 3)],
      0x15 => [u8(0.68 * 200), 0xFF],
      0x1C => [0x01],
      0x1F => u16(_t),
      0x21 => u16(0),
      0x2F => [u8(62 * 2.55)],
      0x30 => [12],
      0x31 => u16(843 + _distanceKm),
      0x33 => [101],
      0x3C => u16((380 + load * 4.2 + 40) * 10),
      0x41 => [0x00, 0x07, 0xE5, 0x00],
      0x42 => u16((rpm > 500 ? 14.05 : 12.6) * 1000),
      0x43 => u16(load * 0.9 * 255 / 100),
      0x44 => u16((throttle > 80 ? 0.86 : 1.0) * 32768),
      0x45 => [u8(throttle * 2.55)],
      0x46 => [u8(21 + 40)],
      0x47 => [u8((throttle * 0.95 + 4) * 2.55)],
      0x49 => [u8((throttle * 0.8 + 14) * 2.55)],
      0x4A => [u8((throttle * 0.4 + 7) * 2.55)],
      0x4C => [u8(throttle * 2.55)],
      0x51 => [0x01],
      0x5C => [u8(coolant * 0.97 + 40)],
      0x62 => [u8(throttle * 0.9 + 125)],
      0xA6 => () {
          final x = (odometer * 10).round();
          return [(x >> 24) & 0xFF, (x >> 16) & 0xFF, (x >> 8) & 0xFF, x & 0xFF];
        }(),
      _ => null,
    };
  }

  List<String> _mode01(String rest) {
    if (rest.isEmpty || rest.length.isOdd) return const [];
    final pids = <int>[for (var i = 0; i < rest.length; i += 2) int.parse(rest.substring(i, i + 2), radix: 16)];
    if (pids.length > 6) return const [];
    final payload = <int>[0x41];
    for (final pid in pids) {
      final d = _pidData(pid);
      if (d == null) continue;
      payload..add(pid)..addAll(d);
    }
    if (payload.length == 1) return const [];
    final out = _isoTp('7E8', payload);
    // The transmission answers the first supported-PIDs request too, like a real car.
    if (pids.length == 1 && pids.first == 0x00) {
      out.addAll(_isoTp('7E9', [0x41, 0x00, 0x98, 0x18, 0x80, 0x01]));
    }
    return out;
  }

  List<String> _mode02(String rest) {
    if (rest.length < 4) return const [];
    final pid = int.parse(rest.substring(0, 2), radix: 16);
    if (pid == 0x02) return [_frame('7E8', [0x42, 0x02, 0x00, 0x01, 0x71])];
    final frozen = <int, List<int>>{
      0x00: [0x7E, 0x1F, 0x80, 0x00],
      0x04: [0x9E],
      0x05: [0x80],
      0x06: [0xA4],
      0x07: [0x8A],
      0x0C: [0x0B, 0xB8],
      0x0D: [0x3C],
      0x0F: [0x40],
      0x11: [0x30],
    }[pid];
    if (frozen == null) return const [];
    return [_frame('7E8', [0x42, pid, 0x00, ...frozen])];
  }

  List<String> _mode09(String rest) {
    switch (rest) {
      case '00':
        return [_frame('7E8', [0x49, 0x00, 0x55, 0x40, 0x00, 0x00])];
      case '02':
        return _isoTp('7E8', [0x49, 0x02, 0x01, ...ascii.encode(vin)]);
      case '04':
        return _isoTp('7E8', [0x49, 0x04, 0x01, ...ascii.encode('06J906027DN \u0000\u0000\u0000\u0000')]);
      case '0A':
        return _isoTp('7E8', [0x49, 0x0A, 0x01, ...ascii.encode('ECM\u0000-EngineControl\u0000')]);
      default:
        return const [];
    }
  }

  List<String> _udsReply(_DemoModule m, String cmd) {
    List<int> ascii(String s) => s.codeUnits;
    List<int> hex(String s) => [for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
    List<int> u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];
    List<String> neg(int sid, int nrc) => _isoTp(m.rx, [0x7F, sid, nrc]);
    final extended = (_sessions[txHeader] ?? 1) == 3;
    final parked = rpm < 50 && _speed < 1;
    if (cmd.startsWith('3E')) return _isoTp(m.rx, [0x7E, 0x00]);
    if (cmd.startsWith('10')) {
      if (cmd.length < 4) return neg(0x10, 0x13);
      final sub = int.parse(cmd.substring(2, 4), radix: 16);
      if (sub != 1 && sub != 3) return neg(0x10, 0x12);
      _sessions[txHeader] = sub;
      return _isoTp(m.rx, [0x50, sub, 0x00, 0x32, 0x01, 0xF4]);
    }
    if (cmd.startsWith('2E')) {
      if (cmd.length < 8) return neg(0x2E, 0x13);
      if (!extended) return neg(0x2E, 0x7F);
      if (!parked) return neg(0x2E, 0x22);
      final did = cmd.substring(2, 6);
      final body = hex(cmd.substring(6));
      switch ((txHeader, did)) {
        case ('714', '2203'):
          oilServiceKm = 15000;
        case ('714', '2204'):
          inspectionKm = 30000;
        case ('710', '04F2'):
          if (body.length != 3) return neg(0x2E, 0x13);
          batteryData = body;
        default:
          return neg(0x2E, 0x31);
      }
      return _isoTp(m.rx, [0x6E, ...hex(did)]);
    }
    if (cmd.startsWith('31')) {
      if (cmd.length < 8) return neg(0x31, 0x13);
      if (!extended) return neg(0x31, 0x7F);
      final sub = cmd.substring(2, 4);
      final rid = cmd.substring(4, 8);
      final key = '$txHeader:$rid';
      final known = const {'752:0320', '752:0321', '7E0:0060'}.contains(key);
      if (!known) return neg(0x31, 0x31);
      if (sub == '03') {
        if (!_routineDone.contains(key)) return neg(0x31, 0x24);
        return _isoTp(m.rx, [0x71, 0x03, ...hex(rid), 0x00]); // 00 = completed OK
      }
      if (sub != '01') return neg(0x31, 0x12);
      if (!parked) return neg(0x31, 0x22);
      switch (key) {
        case '752:0320':
          epbState = 'open';
        case '752:0321':
          epbState = 'closed';
        case '7E0:0060':
          throttleAdapted = true;
      }
      _routineDone.add(key);
      // The motors take a moment: answer "response pending" first, like a real module.
      return [...neg(0x31, 0x78), ..._isoTp(m.rx, [0x71, 0x01, ...hex(rid)])];
    }
    if (cmd.startsWith('19')) {
      return _isoTp(m.rx, [0x59, 0x02, 0xFF, for (final d in m.dtcs) ...[d.$1, d.$2, d.$3, d.$4]]);
    }
    final id = cmd.substring(2);
    final data = switch (id) {
      'F187' => ascii(m.part),
      'F189' => ascii(m.sw),
      'F191' => ascii(m.hw),
      'F197' => ascii(m.name),
      '0600' => m.coding.isEmpty ? null : hex(m.coding),
      '2203' when txHeader == '714' => u16(oilServiceKm),
      '2204' when txHeader == '714' => u16(inspectionKm),
      '04F2' when txHeader == '710' => batteryData,
      // Engine oil temperature, (A*256+B-2731)/10 °C: only in the extended
      // session, like many VAG measuring values. 0x0E2F = 90.0 °C.
      '11BE' when txHeader == '7E0' && extended => const [0x0E, 0x2F],
      _ => null,
    };
    if (data == null) return _isoTp(m.rx, [0x7F, 0x22, 0x31]); // requestOutOfRange
    return _isoTp(m.rx, [0x62, int.parse(id.substring(0, 2), radix: 16), int.parse(id.substring(2), radix: 16), ...data]);
  }

  List<int> _dtcPayload(int sid, List<String> codes) {
    final out = <int>[sid, codes.length];
    for (final c in codes) {
      final type = 'PCBU'.indexOf(c[0]);
      final a = (type << 6) | (int.parse(c[1]) << 4) | int.parse(c[2], radix: 16);
      out..add(a)..add(int.parse(c.substring(3), radix: 16));
    }
    return out;
  }

  String _hex(List<int> b) => b
      .map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(spaces ? ' ' : '');

  /// Single frame (payload ≤ 7 bytes).
  String _frame(String id, List<int> payload) {
    if (!headers) return _hex(payload);
    final data = [payload.length, ...payload];
    while (data.length < 8) {
      data.add(0xAA);
    }
    return spaces ? '$id ${_hex(data)}' : '$id${_hex(data)}';
  }

  /// ISO-TP segmentation, formatted the way an ELM327 prints it.
  List<String> _isoTp(String id, List<int> payload) {
    if (payload.length <= 7) return [_frame(id, payload)];
    final lines = <String>[];
    if (!headers) {
      // CAN auto-format display: length line then "n: " segments.
      lines.add(payload.length.toRadixString(16).padLeft(3, '0').toUpperCase());
      lines.add('0: ${_hex(payload.sublist(0, 6))}');
      var seq = 1;
      for (var i = 6; i < payload.length; i += 7) {
        final end = math.min(i + 7, payload.length);
        lines.add('${(seq % 16).toRadixString(16).toUpperCase()}: ${_hex(payload.sublist(i, end))}');
        seq++;
      }
      return lines;
    }
    String row(List<int> d) {
      final data = [...d];
      while (data.length < 8) {
        data.add(0xAA);
      }
      return spaces ? '$id ${_hex(data)}' : '$id${_hex(data)}';
    }

    lines.add(row([0x10 | (payload.length >> 8), payload.length & 0xFF, ...payload.sublist(0, 6)]));
    var seq = 1;
    for (var i = 6; i < payload.length; i += 7) {
      final end = math.min(i + 7, payload.length);
      lines.add(row([0x20 | (seq & 0x0F), ...payload.sublist(i, end)]));
      seq++;
    }
    return lines;
  }
}

/// In-memory transport backed by [DemoElm327], with realistic latency.
class DemoTransport implements ObdTransport {
  DemoTransport({DemoElm327? elm, this.latency = const Duration(milliseconds: 35)})
      : elm = elm ?? DemoElm327();

  final DemoElm327 elm;
  final Duration latency;
  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  final _line = StringBuffer();
  bool _connected = false;

  @override
  TransportKind get kind => TransportKind.demo;
  @override
  String get name => 'Demo car';
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _connected = true;
  }

  @override
  Future<void> write(Uint8List data) async {
    for (final b in data) {
      if (b == 0x0D) {
        final cmd = _line.toString();
        _line.clear();
        if (cmd.trim().isNotEmpty && elm.muteReplies > 0) {
          elm.muteReplies--;
          continue;
        }
        final reply = elm.handle(cmd);
        final wait = cmd.toUpperCase().startsWith('ATZ') ? latency * 6 : latency;
        Future<void>.delayed(wait, () {
          if (!_connected) return;
          _in.add(Uint8List.fromList(ascii.encode('$reply\r>')));
        });
      } else if (b != 0x0A) {
        _line.writeCharCode(b);
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }
}


class _DemoModule {
  const _DemoModule(this.rx, this.part, this.sw, this.hw, this.name, this.coding, this.dtcs);
  final String rx;
  final String part;
  final String sw;
  final String hw;
  final String name;
  final String coding;

  /// (DTC high, DTC mid, failure type, status) — e.g. 01 71 00 = P0171.
  final List<(int, int, int, int)> dtcs;
}
