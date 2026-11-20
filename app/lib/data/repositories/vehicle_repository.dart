import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../ui/core/units.dart';
import '../services/platform/io_bits.dart';

enum ConnState { idle, connecting, connected, reconnecting, failed }

/// How to (re)create a transport; kept so we can reconnect after a drop.
class TransportSpec {
  TransportSpec(this.label, this.create, {this.forceProtocol});
  final String label;
  final ObdTransport Function() create;
  final ObdProtocol? forceProtocol;
}

/// Single source of truth for the car connection, live data, codes, logging.
class VehicleRepository extends ChangeNotifier {
  VehicleRepository();

  // ── connection ──
  ConnState state = ConnState.idle;
  String status = 'Not connected';
  String? error;
  ObdClient? _client;
  TransportSpec? _spec;
  AdapterInfo? info;
  int _gen = 0;
  int reconnects = 0;

  ObdClient? get client => _client;
  bool get isConnected => state == ConnState.connected;
  bool get isDemo => _client?.transport.kind == TransportKind.demo;
  String get adapterName => _client?.transport.name ?? _spec?.label ?? '';
  TransportKind? get transportKind => _client?.transport.kind;
  Set<int> get supported => _client?.supportedPids ?? {};

  // ── live data ──
  final values = <int, double>{};
  final lows = <int, double>{};
  final highs = <int, double>{};
  double? voltage;
  double hz = 0;
  Set<int> _watched = {0x0C, 0x0D, 0x05};
  bool allSensors = false;
  DateTime? _lastSpeedAt;
  void Function(double km)? onDrivenKm;
  void Function(Map<String, Object?> frame)? onFrame;

  // ── codes / vehicle ──
  List<Dtc> dtcs = [];
  bool dtcsLoaded = false;
  bool busy = false;
  MonitorStatus? monitors;
  FreezeFrame? freezeFrame;
  String? vin, ecuName, calId;

  // ── terminal ──
  final traffic = <TrafficEntry>[];
  StreamSubscription<TrafficEntry>? _trafficSub;

  // ── logging ──
  LogSink? _log;
  String? logPath;
  DateTime? logStarted;
  List<PidDef> _logPids = [];
  Units units = const Units(UnitSystem.metric);
  bool get logging => _log != null;
  int get logRows => _log?.rows ?? 0;

  void setWatched(Iterable<int> pids) {
    _watched = {...pids};
  }

  void setAllSensors(bool v) {
    allSensors = v;
    notifyListeners();
  }

  void resetMinMax([int? pid]) {
    if (pid == null) {
      lows.clear();
      highs.clear();
    } else {
      lows.remove(pid);
      highs.remove(pid);
    }
    notifyListeners();
  }

  Future<void> connect(TransportSpec spec) async {
    await disconnect(keepError: false);
    _spec = spec;
    reconnects = 0;
    await _open(isReconnect: false);
  }

  Future<void> _open({required bool isReconnect}) async {
    final spec = _spec!;
    final gen = ++_gen;
    state = isReconnect ? ConnState.reconnecting : ConnState.connecting;
    status = isReconnect ? 'Reconnecting to ${spec.label}…' : 'Connecting to ${spec.label}…';
    error = null;
    notifyListeners();
    await _trafficSub?.cancel();
    final client = ObdClient(spec.create());
    _trafficSub = client.session.traffic.listen((e) {
      traffic.add(e);
      if (traffic.length > 600) traffic.removeRange(0, traffic.length - 500);
    });
    try {
      await client.transport.connect();
      status = 'Initialising adapter…';
      notifyListeners();
      info = await client.session.initialize(forceProtocol: spec.forceProtocol);
      status = 'Finding supported sensors…';
      notifyListeners();
      client.supportedPids = await client.discoverSupportedPids();
      if (gen != _gen) return;
      _client = client;
      voltage = info?.voltage;
      state = ConnState.connected;
      status = info?.protocolText.replaceFirst('AUTO, ', '') ?? 'Connected';
      notifyListeners();
      client.transport.done.then((_) => _onDropped(gen));
      if (!isReconnect) unawaited(_readIdentity());
      unawaited(_loop(gen));
    } catch (e) {
      try {
        await client.transport.disconnect();
      } catch (_) {}
      if (gen != _gen) return;
      state = ConnState.failed;
      error = _friendly(e);
      status = 'Connection failed';
      notifyListeners();
    }
  }

  String _friendly(Object e) {
    final s = e.toString();
    if (e is ElmException) {
      return switch (e.kind) {
        ElmErrorKind.unableToConnect => 'The adapter is talking but the car is not answering. Is the ignition on?',
        ElmErrorKind.busInit => 'Bus init failed. Ignition on? Try forcing a protocol.',
        ElmErrorKind.canError => 'CAN error. Check the adapter is fully seated, or force a protocol.',
        ElmErrorKind.timeout => 'The adapter stopped answering. Power-cycle it and try again.',
        _ => 'Adapter error: ${e.raw.isEmpty ? e.kind.name : e.raw}',
      };
    }
    return s.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
  }

  void _onDropped(int gen) {
    if (gen != _gen || state != ConnState.connected) return;
    _client = null;
    if (reconnects < 3 && _spec != null) {
      reconnects++;
      Future<void>.delayed(Duration(milliseconds: 800 * reconnects), () {
        if (gen == _gen) _open(isReconnect: true);
      });
    } else {
      state = ConnState.failed;
      error = 'Lost connection to the adapter.';
      notifyListeners();
    }
  }

  Future<void> disconnect({bool keepError = true}) async {
    _gen++;
    final c = _client;
    _client = null;
    await _trafficSub?.cancel();
    if (c != null) {
      try {
        await c.disconnect();
      } catch (_) {}
    }
    if (logging) await stopLog();
    state = ConnState.idle;
    status = 'Not connected';
    if (!keepError) error = null;
    values.clear();
    hz = 0;
    voltage = null;
    notifyListeners();
  }

  static const _fast = {0x0C, 0x0D, 0x11, 0x04, 0x0B, 0x10, 0x0E, 0x45, 0x49, 0x4C, 0x06, 0x14, 0x44, 0x62, 0x47, 0x5A};

  List<PidDef> _pollSet() {
    final sup = supported;
    final ids = <int>{..._watched, if (allSensors) ...sup, ..._logPids.map((p) => p.pid), 0x0D};
    return [
      for (final p in pidTable)
        if (ids.contains(p.pid) && (sup.isEmpty || sup.contains(p.pid))) p,
    ];
  }

  Future<void> _loop(int gen) async {
    var cycle = 0;
    var lastVolt = DateTime.now();
    var slowCursor = 0;
    while (gen == _gen && _client != null && _client!.transport.isConnected) {
      final client = _client!;
      final sw = Stopwatch()..start();
      final set = _pollSet();
      final fast = set.where((p) => _fast.contains(p.pid)).toList();
      final slow = set.where((p) => !_fast.contains(p.pid)).toList();
      final due = <PidDef>[...fast];
      if (slow.isNotEmpty) {
        // Everything slow is read on the first cycle, then 3 per cycle round-robin.
        final n = cycle == 0 ? slow.length : 3;
        for (var i = 0; i < n && i < slow.length; i++) {
          due.add(slow[(slowCursor + i) % slow.length]);
        }
        slowCursor = (slowCursor + n) % slow.length;
      }
      try {
        final r = await client.readPids(due);
        final now = DateTime.now();
        for (final e in r.entries) {
          final v = e.value.value;
          values[e.key] = v;
          lows[e.key] = lows[e.key] == null ? v : (v < lows[e.key]! ? v : lows[e.key]!);
          highs[e.key] = highs[e.key] == null ? v : (v > highs[e.key]! ? v : highs[e.key]!);
        }
        final spd = r[0x0D]?.value;
        if (spd != null) {
          if (_lastSpeedAt != null) {
            final dt = now.difference(_lastSpeedAt!).inMilliseconds / 3600000;
            if (dt > 0 && dt < 0.0014) onDrivenKm?.call(spd * dt);
          }
          _lastSpeedAt = now;
        }
        if (now.difference(lastVolt).inSeconds >= 5) {
          lastVolt = now;
          voltage = await client.session.readVoltage() ?? voltage;
        }
      } on ElmException catch (e) {
        if (client.session.consecutiveTimeouts >= 3) {
          await client.transport.disconnect();
          break;
        }
        if (!e.isBenign) await Future<void>.delayed(const Duration(milliseconds: 150));
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      sw.stop();
      if (gen != _gen) break;
      final ms = sw.elapsedMilliseconds.clamp(1, 100000);
      hz = hz == 0 ? 1000 / ms : hz * 0.8 + (1000 / ms) * 0.2;
      _writeLogRow();
      onFrame?.call({
        't': 'frame',
        'at': DateTime.now().millisecondsSinceEpoch,
        'v': {for (final e in values.entries) e.key.toRadixString(16).padLeft(2, '0').toUpperCase(): e.value},
        'volt': voltage,
        'hz': hz,
      });
      notifyListeners();
      cycle++;
      // Leave a little air for user commands (codes/terminal) between cycles.
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> _readIdentity() async {
    final c = _client;
    if (c == null) return;
    try {
      vin = await c.readVin();
      ecuName = await c.readEcuName();
      calId = await c.readCalibrationId();
      monitors = await c.readMonitorStatus();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> refreshIdentity() => _readIdentity();

  Future<void> readCodes() async {
    final c = _client;
    if (c == null) return;
    busy = true;
    notifyListeners();
    try {
      dtcs = await c.readDtcs();
      monitors = await c.readMonitorStatus();
      freezeFrame = dtcs.isEmpty
          ? null
          : await c.readFreezeFrame([for (final id in [0x0C, 0x0D, 0x05, 0x04, 0x06, 0x07, 0x0F, 0x11]) pidById[id]!]);
      dtcsLoaded = true;
    } catch (e) {
      error = _friendly(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> clearCodes() async {
    final c = _client;
    if (c == null) return false;
    busy = true;
    notifyListeners();
    try {
      final ok = await c.clearDtcs();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      busy = false;
      await readCodes();
      return ok;
    } catch (e) {
      error = _friendly(e);
      busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<double?> readOdometer() async {
    final c = _client;
    if (c == null || !supported.contains(0xA6)) return null;
    final r = await c.readPids([pidById[0xA6]!]);
    return r[0xA6]?.value;
  }

  Future<String> sendRaw(String cmd) async {
    final c = _client;
    if (c == null) return '(not connected)';
    return c.session.sendRaw(cmd.trim().toUpperCase(), timeout: const Duration(seconds: 6));
  }

  // ── CSV logging ──
  Future<void> startLog(List<PidDef> pids, Units u) async {
    if (logging) return;
    units = u;
    _logPids = pids;
    final sink = createLogSink();
    final ts = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'revline_${ts.year}${two(ts.month)}${two(ts.day)}_${two(ts.hour)}${two(ts.minute)}${two(ts.second)}.csv';
    logPath = await sink.open(name, [
      'time_s',
      for (final p in pids) '${p.label} (${u.unit(p)})',
      'voltage (V)',
    ]);
    _log = sink;
    logStarted = ts;
    notifyListeners();
  }

  void _writeLogRow() {
    final sink = _log;
    if (sink == null) return;
    final t = DateTime.now().difference(logStarted!).inMilliseconds / 1000;
    sink.row([
      t.toStringAsFixed(3),
      for (final p in _logPids) values[p.pid] == null ? '' : units.convert(p, values[p.pid]!).toStringAsFixed(units.decimals(p) + 1),
      voltage?.toStringAsFixed(2) ?? '',
    ]);
  }

  Future<String?> stopLog() async {
    final sink = _log;
    _log = null;
    _logPids = [];
    final path = await sink?.close();
    notifyListeners();
    return path ?? logPath;
  }

  @override
  void dispose() {
    disconnect();
    super.dispose();
  }
}
