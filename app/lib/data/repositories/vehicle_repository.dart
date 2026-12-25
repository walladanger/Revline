import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../ui/core/units.dart';
import '../../version.dart';
import '../models/record_set.dart';
import '../models/terminal_traffic.dart';
import '../services/drives/drive_io.dart';
import '../services/log/debug_log.dart';
import '../services/platform/io_bits.dart';
import '../services/storage/data_folder.dart' show DataKind;

/// [waitingForCar]: the adapter answered and is set up, but the car did not
/// (ignition off, or the adapter is not fully seated). Revline keeps asking
/// in the background and moves on to [connected] as soon as the car answers.
enum ConnState { idle, connecting, waitingForCar, connected, reconnecting, failed }

/// How to (re)create a transport; kept so we can reconnect after a drop.
class TransportSpec {
  TransportSpec(this.label, this.create,
      {this.forceProtocol, this.isDongle = false, this.onAdapterReady, this.isSimulated});
  final String label;
  final ObdTransport Function() create;
  final ObdProtocol? forceProtocol;

  /// True for the native binary-framed dongle, which needs a [DongleClient]
  /// instead of an ELM327 [ObdClient].
  final bool isDongle;

  /// Explicit simulated/demo marker; when null it is inferred from the
  /// transport kind/name and label.
  final bool? isSimulated;

  /// Persist preferences only after the adapter has answered its handshake.
  final Future<void> Function(bool Function() isCurrent)? onAdapterReady;
}

/// Why [VehicleRepository.disconnect] was called, as written to the debug log
/// and the diagnostics events. Every caller passes one, so a disconnect in a
/// log always says who asked for it.
abstract final class DisconnectBy {
  /// The Disconnect button or ✕ in the top bar.
  static const topBar = 'Disconnect tapped (top bar)';

  /// The Disconnect button on Live while waiting for the car.
  static const waitingScreen = 'Disconnect tapped (waiting for the car)';

  /// A caller that didn't say (tests, future code paths).
  static const unspecified = 'requested';

  /// [VehicleRepository.connect] closing the old connection first.
  static String newConnection(String label) => 'new connection to $label';
}

/// Single source of truth for the car connection, live data, codes, logging.
class VehicleRepository extends ChangeNotifier {
  VehicleRepository();

  // Debug log areas (Settings → Debug log). The adapter traffic itself is
  // logged by obd_core (area `elm`).
  static final _conn = RevLog.of('connect');
  static final _rec = RevLog.of('record');
  static final _codesLog = RevLog.of('codes');
  static final _mods = RevLog.of('modules');
  static final _svc = RevLog.of('service');
  static final _term = RevLog.of('terminal');

  /// Since the current connect (or reconnect) began.
  final _connSw = Stopwatch();
  String get _connSecs => (_connSw.elapsedMilliseconds / 1000).toStringAsFixed(2);
  int _rows = 0;

  /// Sets [status] and logs it with the time since the connect began.
  void _step(String text) {
    status = text;
    _conn.fine(() => '$text (+${_connSw.elapsedMilliseconds} ms)');
    notifyListeners();
  }

  // ── connection ──
  ConnState state = ConnState.idle;
  String status = 'Not connected';
  String? error;
  ObdClient? _client;
  DongleClient? _dongleClient;
  ObdTransport? _pendingTransport;
  Future<void>? _pendingFinished;
  Future<void> _retiringConnections = Future.value();
  TransportSpec? _spec;
  AdapterInfo? info;
  int _gen = 0;
  int _attemptSeq = 0;
  int _attemptId = 0;
  HandshakeAttemptTracker? _handshake;

  /// Live redacted eight-stage handshake snapshot for the current/last attempt.
  HandshakeAttemptSnapshot? get handshake => _handshake?.snapshot;
  HandshakeAttemptSnapshot? get handshakeSnapshot => _handshake?.snapshot;
  int get handshakeAttemptId => _attemptId;

  bool _disposed = false;

  /// Successful automatic reconnections this session.
  int reconnects = 0;

  /// Attempt number of the reconnect currently in progress.
  int reconnectAttempt = 0;
  DateTime? droppedAt;
  static const reconnectWindow = Duration(minutes: 3);

  /// Gauges show last-known values, dimmed, while the link is being restored.
  bool get stale => state == ConnState.reconnecting;

  ObdClient? get client => _client;
  DongleClient? get dongleClient => _dongleClient;
  bool get isDongle => _dongleClient != null;
  bool get isConnected => state == ConnState.connected;

  /// The adapter is up (terminal, self-test work), with or without the car.
  bool get adapterReady => state == ConnState.connected || state == ConnState.waitingForCar;
  bool get waitingForCar => state == ConnState.waitingForCar;
  bool get terminalBus => info?.terminalOnly ?? false;

  /// How often the car is asked again while only the adapter answers.
  static Duration carRetryInterval = const Duration(seconds: 4);
  bool get isDemo => _client?.transport.kind == TransportKind.demo;
  String get adapterName =>
      _client?.transport.name ?? _dongleClient?.transport.name ?? _spec?.label ?? '';
  TransportKind? get transportKind =>
      _client?.transport.kind ?? _dongleClient?.transport.kind;

  /// Serial line speed the adapter answered at (USB, desktop Bluetooth
  /// serial ports); null for links without one (BLE, Wi-Fi, demo).
  int? get lineBaud {
    final t = _client?.transport ?? _dongleClient?.transport;
    return t is SerialObdTransport ? t.activeBaud : null;
  }
  Set<int> get supported => _client?.supportedPids ?? _dongleClient?.supportedPids ?? {};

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

  // ── computed values, trip, alarms ──
  final trip = TripComputer();
  final alarms = AlarmMonitor();
  List<AlarmRule> alarmRules = defaultAlarmRules;
  final silencedAlarms = <String>{};
  void Function(List<ActiveAlarm> fresh)? onAlarm;

  List<ActiveAlarm> get visibleAlarms =>
      [for (final a in alarms.active.values) if (!silencedAlarms.contains(a.rule.key)) a];

  void silenceAlarm(String key) {
    silencedAlarms.add(key);
    notifyListeners();
  }

  void setAlarmRules(List<AlarmRule> rules) {
    alarmRules = rules;
    notifyListeners();
  }

  void resetTrip() {
    trip.reset();
    for (final id in [CPid.tripDistance, CPid.tripFuel, CPid.tripEconomy]) {
      values.remove(id);
      lows.remove(id);
      highs.remove(id);
    }
    notifyListeners();
  }

  void resetAccel() {
    trip.accel.reset();
    notifyListeners();
  }

  // ── VW-group module scan (read-only UDS) ──
  List<ModuleResult>? moduleScan;
  DateTime? moduleScanAt;
  bool scanningModules = false;
  int scanDone = 0, scanTotal = 0;
  String scanStatus = '';
  String? scanError;

  SerialLink Function()? _reopenKLine;
  Future<void> Function()? _stopKLineMeasurements;

  bool canReadKLineMeasurements(ModuleResult module) =>
      _reopenKLine != null &&
      state == ConnState.idle &&
      !scanningModules &&
      module.present &&
      module.transport == 'K-line KW1281' &&
      (moduleScan?.contains(module) ?? false) &&
      isKw1281PilotModule(module.module.address, module.partNumber);

  Stream<List<Kw1281Measurement>> readKLineMeasurements(
    ModuleResult module, {
    KLineClock? clock,
  }) {
    final stop = Completer<void>();
    late final StreamController<List<Kw1281Measurement>> readings;
    late Future<void> run;

    Future<void> stopReading() {
      if (!stop.isCompleted) stop.complete();
      return run;
    }

    Future<void> read() async {
      if (!canReadKLineMeasurements(module) || _stopKLineMeasurements != null) {
        readings.addError(StateError('K-line measurements are unavailable.'));
        unawaited(readings.close());
        return;
      }
      _stopKLineMeasurements = stopReading;
      KLinePort? port;
      Kw1281Session? session;
      try {
        port = KLinePort(_reopenKLine!(), clock: clock);
        await port.open();
        if (stop.isCompleted) return;
        final init = await port.wake(int.parse(module.module.address, radix: 16));
        if (stop.isCompleted) return;
        if (init == null || !init.isKw1281) throw KLineException('No KW1281 response');
        final connected = Kw1281Session(port);
        await connected.connect();
        session = connected;
        if (!isKw1281PilotModule(module.module.address, connected.partAndComponent.part)) {
          throw KLineException('The responding module does not match the scan');
        }
        while (!stop.isCompleted) {
          final elapsed = Stopwatch()..start();
          final group = await connected.readGroup(kw1281PilotGroup);
          if (stop.isCompleted) break;
          readings.add(decodeKw1281PilotGroup(group));
          final delay = const Duration(seconds: 1) - elapsed.elapsed;
          if (delay > Duration.zero) {
            await Future.any([Future<void>.delayed(delay), stop.future]);
          }
        }
      } catch (error, stack) {
        if (!stop.isCompleted) readings.addError(error, stack);
      } finally {
        try {
          await session?.end();
        } catch (error) {
          _mods.fine('Ending live K-line session failed: $error');
        }
        try {
          await port?.close();
        } catch (error) {
          _mods.warning('Closing live K-line port failed: $error');
        }
        _stopKLineMeasurements = null;
        unawaited(readings.close());
      }
    }

    readings = StreamController(
      onListen: () => run = read(),
      onCancel: stopReading,
    );
    return readings.stream;
  }

  Future<void> scanModules() async {
    if (scanningModules || _stopKLineMeasurements != null) return;
    _reopenKLine = null;
    scanningModules = true;
    scanError = null;
    scanDone = 0;
    scanTotal = vagScanAddresses().length;
    scanStatus = 'Starting…';
    _event('module scan start');
    notifyListeners();
    final sw = Stopwatch()..start();
    _mods.info('module scan: $scanTotal addresses');
    try {
      void onProgress(int done, int total, ModuleResult r) {
        _mods.fine(() => '${r.module.address} ${r.module.name}: ${r.present ? 'found (${r.transport})' : 'no answer'}');
        scanDone = done;
        scanTotal = total;
        scanStatus = '${r.module.address} ${r.module.name}: ${r.present ? 'found${r.transport == 'UDS' ? '' : ' (${r.transport})'}' : 'no answer'}';
        notifyListeners();
      }

      final d = _dongleClient;
      if (d != null) {
        moduleScan = await _dongleExclusive(d, (d) => d.scanModules(onProgress: onProgress));
      } else {
        moduleScan = await exclusive((c) {
          // 29-bit CAN cars (Honda, many GM/Toyota/Hyundai) use normal-fixed
          // addressing (18DA<ecu>F1): the brand-agnostic scan, with Honda's
          // module list when the VIN says Honda/Acura. 11-bit cars keep the
          // VAG UDS + TP2.0 scan.
          if (c.session.protocol.is29Bit) {
            return scanGenericUdsModules(
              c.session,
              options: GenericScanOptions(targets: isHondaVin(vin) ? hondaUdsTargets : genericObd29Targets),
              onProgress: onProgress,
            );
          }
          return scanUdsModules(c.session, onProgress: onProgress);
        });
      }
      moduleScanAt = DateTime.now();
      final found = moduleScan!.where((r) => r.present).length;
      _event('module scan done: $found/${moduleScan!.length} found');
      _snap(SnapKind.modules, encodeModules(moduleScan!));
      _mods.info('module scan: ${moduleScan!.where((r) => r.present).length} found in '
          '${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
    } on NotCanBusException catch (e) {
      // Not a failure: an older K-line / J1850 car has no CAN modules.
      scanError = e.message;
      moduleScan = null;
      _event('module scan skipped: not a CAN car (${e.protocol.code})');
      _mods.info('module scan skipped: ${e.protocol.description} is not CAN');
    } catch (e, st) {
      scanError = 'Scan failed: $e';
      _event('module scan failed: $e');
      _mods.warning('module scan failed', e, st);
    } finally {
      scanningModules = false;
      notifyListeners();
    }
  }

  /// Module scan through a K-line (KKL 409.1) cable on [link]: no ELM327,
  /// each address woken at 5 baud (KW1281 or KWP2000). Read-only. Only while
  /// no adapter is connected, so the cable isn't in use twice.
  Future<void> scanModulesKLine(
    SerialLink link, {
    KLineClock? clock,
    SerialLink Function()? reopen,
  }) async {
    if (scanningModules || state != ConnState.idle || _stopKLineMeasurements != null) return;
    _reopenKLine = null;
    scanningModules = true;
    scanError = null;
    scanDone = 0;
    scanTotal = klineScanAddresses().length;
    scanStatus = 'Opening the K-line cable…';
    notifyListeners();
    _mods.info('K-line module scan: $scanTotal addresses');
    final port = KLinePort(link, clock: clock);
    try {
      await port.open();
      moduleScan = await scanKLineModules(port, onProgress: (done, total, r) {
        _mods.fine(() => '${r.module.address} ${r.module.name}: ${r.present ? 'found (${r.transport})' : 'no answer'}');
        scanDone = done;
        scanTotal = total;
        scanStatus = '${r.module.address} ${r.module.name}: ${r.present ? 'found (${r.transport})' : 'no answer'}';
        notifyListeners();
      });
      _reopenKLine = reopen;
      moduleScanAt = DateTime.now();
      _snap(SnapKind.modules, encodeModules(moduleScan!));
      _mods.info('K-line module scan: ${moduleScan!.where((r) => r.present).length} found');
    } on UnsupportedError catch (e) {
      scanError = 'This cable or port can\'t hold the line low (break), so it can\'t wake K-line modules: ${e.message}';
      _mods.warning('K-line scan: no break support (${e.message})');
    } catch (e, st) {
      scanError = 'K-line scan failed: $e';
      _mods.warning('K-line scan failed', e, st);
    } finally {
      try {
        await port.close();
      } catch (_) {}
      scanningModules = false;
      notifyListeners();
    }
  }

  // ── service functions (writes: EPB, service reset, battery …) ──
  ServiceConditions? serviceConditions;
  bool checkingConditions = false;
  ServiceFunction? runningService;
  final serviceLog = <ServiceLogLine>[];
  ServiceRun? lastServiceRun;
  String? lastServiceSlot;
  String? serviceError;

  /// Demo car only: the simulated engine (service functions need it off).
  bool get demoEngineRunning {
    final t = _client?.transport;
    return t is DemoTransport ? t.elm.engineRunning : false;
  }

  void setDemoEngine(bool running) {
    final t = _client?.transport;
    if (t is! DemoTransport) return;
    t.elm.engineRunning = running;
    serviceConditions = null;
    notifyListeners();
  }

  Future<void> checkServiceConditions() async {
    if (checkingConditions || runningService != null || !isConnected) return;
    checkingConditions = true;
    notifyListeners();
    try {
      serviceConditions = await exclusive((c) => readServiceConditions(c.session));
    } catch (_) {
      serviceConditions = null;
    } finally {
      checkingConditions = false;
      notifyListeners();
    }
  }

  /// Run [fn] with the adapter to itself. The core re-reads the conditions and
  /// refuses to write anything unless every gate passes.
  Future<ServiceRun?> runService(ServiceFunction fn) async {
    if (runningService != null || !isConnected) return null;
    runningService = fn;
    lastServiceSlot = fn.slot;
    lastServiceRun = null;
    serviceError = null;
    serviceLog.clear();
    notifyListeners();
    _svc.info('service function ${fn.slot} "${fn.title}": start');
    try {
      final run = await exclusive((c) => runServiceFunction(c.session, fn, onLog: (l) {
            _svc.fine(() => '${l.kind.name}: ${l.text}');
            serviceLog.add(l);
            notifyListeners();
          }));
      lastServiceRun = run;
      serviceConditions = run.conditions;
      _svc.info('service function ${fn.slot}: '
          '${run.blocked ? 'blocked by its checks, nothing written' : run.success ? 'done' : 'did not finish'}');
      return run;
    } catch (e, st) {
      serviceError = e is StateError ? e.message : 'Service function failed: $e';
      _svc.warning('service function ${fn.slot} failed', e, st);
      return null;
    } finally {
      runningService = null;
      notifyListeners();
    }
  }

  /// Read-only check of a captured draft procedure: results per slot.
  final draftChecks = <String, List<ReplayResult>>{};
  String? checkingDraftSlot;

  Future<void> checkDraftReads(ServiceFunction fn) async {
    if (checkingDraftSlot != null || runningService != null || !isConnected) return;
    checkingDraftSlot = fn.slot;
    draftChecks[fn.slot] = [];
    notifyListeners();
    try {
      await exclusive((c) => replayReads(c.session, fn, onResult: (r) {
            draftChecks[fn.slot]!.add(r);
            notifyListeners();
          }));
    } catch (_) {
      // Partial results stay visible.
    } finally {
      checkingDraftSlot = null;
      notifyListeners();
    }
  }

  /// Read long coding (DID 0x0600) from a specific VAG module. Dongle only.
  Future<List<int>?> readLongCoding({int tx = 0x7E0, int rx = 0x7E8}) async {
    final c = _dongleClient;
    if (c == null) return null;
    return _dongleExclusive(c, (d) => d.readLongCoding(tx: tx, rx: rx));
  }

  /// Write long coding to a specific VAG module. Dongle only.
  ///
  /// Gated in obd_core like a service function (ignition on, engine off,
  /// stationary, battery ≥ 12.0 V, read fresh): throws [WriteRefused] with
  /// the failed checks, and nothing is sent, when they are not met.
  Future<bool> writeLongCoding(List<int> bytes, {int tx = 0x7E0, int rx = 0x7E8}) async {
    final c = _dongleClient;
    if (c == null) return false;
    return _dongleExclusive(c, (d) => d.writeLongCoding(bytes, tx: tx, rx: rx));
  }

  /// Read VAG fault memory from a specific module. Dongle only.
  Future<List<UdsDtc>?> readVagDtcs({int tx = 0x7E0, int rx = 0x7E8}) async {
    final c = _dongleClient;
    if (c == null) return null;
    return _dongleExclusive(c, (d) => d.readVagDtcs(tx: tx, rx: rx));
  }

  /// Clear VAG fault memory on a specific module. Dongle only.
  Future<bool> clearVagDtcs({int tx = 0x7E0, int rx = 0x7E8}) async {
    final c = _dongleClient;
    if (c == null) return false;
    return _dongleExclusive(c, (d) => d.clearVagDtcs(tx: tx, rx: rx));
  }

  // ── pack live values (manufacturer `22` DIDs from an installed pack) ──
  /// Last reading per pack row, keyed by [packLiveKey]. Kept until the next connect.
  final packLive = <String, BrandLiveReading>{};

  /// When each group was last read.
  final packLiveAt = <String, DateTime>{};

  /// The group being read now (one at a time; live polling pauses meanwhile).
  String? packLiveGroup;
  String? packLiveError;

  /// Read one group of pack rows with the adapter to itself. Read-only: only
  /// `22` and, for rows that ask for it, `10 03` … `10 01` (see `readBrandLive`).
  Future<void> readPackLive(String group, List<BrandLivePid> rows) async {
    if (packLiveGroup != null || !isConnected || rows.isEmpty) return;
    if (isDongle) {
      packLiveError = 'Pack values need an ELM327-type adapter.';
      notifyListeners();
      return;
    }
    packLiveGroup = group;
    packLiveError = null;
    notifyListeners();
    _event('pack live read: $group (${rows.length})');
    try {
      final out = await exclusive((c) => readBrandLive(c.session, rows));
      for (final r in out) {
        packLive[packLiveKey(r.pid)] = r;
      }
      packLiveAt[group] = DateTime.now();
      _mods.info('pack live $group: ${out.where((r) => r.ok).length}/${out.length} read');
    } catch (e) {
      packLiveError = e is StateError ? e.message : 'Read failed: $e';
      _mods.warning('pack live $group failed: $e');
    } finally {
      packLiveGroup = null;
      notifyListeners();
    }
  }

  // ── exclusive access (adapter self-test, module scans, VAG work) ──
  /// Callers holding the poll loop; it waits while any is active, so two
  /// overlapping holders cannot release each other's pause.
  int _holds = 0;
  bool get _hold => _holds > 0;
  bool _cycleRunning = false;

  Future<T> _held<T>(Future<T> Function() fn) async {
    _holds++;
    try {
      while (_cycleRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return await fn();
    } finally {
      _holds--;
    }
  }

  /// Pause polling and give [fn] the adapter to itself.
  Future<T> exclusive<T>(Future<T> Function(ObdClient c) fn) async {
    if (terminalBus) throw StateError('Use Terminal with this CAN profile.');
    final c = _client;
    if (c == null) throw StateError('Not connected');
    return _held(() => fn(c));
  }

  /// Same for the native dongle: VAG work switches its protocol and CAN ids,
  /// and a live-data poll in between would switch them back mid-job.
  Future<T> _dongleExclusive<T>(DongleClient d, Future<T> Function(DongleClient d) fn) =>
      _held(() => fn(d));

  // ── codes / vehicle ──
  List<Dtc> dtcs = [];
  bool dtcsLoaded = false;
  bool busy = false;
  MonitorStatus? monitors;
  FreezeFrame? freezeFrame;
  String? vin, ecuName, calId;

  /// The VIN, engine computer and readiness have been asked for on this
  /// connection (any of them may still be null: older cars don't report all).
  bool identityRead = false;

  // ── terminal ──
  final traffic = <TrafficEntry>[];
  StreamSubscription<TrafficEntry>? _trafficSub;

  /// Raw capture session: `> command` then the reply, line by line, in the
  /// format `capture_to_procedure.py` reads. Manual commands only.
  final _transcript = StringBuffer();
  String get transcript => _transcript.toString();

  // ── logging: one drive = one CSV (display units) + one .revline session (metric) ──
  LogSink? _log;
  String? logPath;
  DateTime? logStarted;
  List<PidDef> _logPids = [];
  Units units = const Units(UnitSystem.metric);
  bool get logging => _log != null;
  int get logRows => _log?.rows ?? 0;

  SessionWriter? _session;
  LineSink? _sessionSink;

  /// The `.revline` file of the current (or last) drive.
  String? sessionPath;

  /// Why the session file could not be written (the CSV still is).
  String? sessionError;

  /// Where `.revline` files go; the drive library sets this. Default: Documents/Revline/drives.
  Future<String> Function()? drivesDir;

  /// Where the recording CSV goes (the data folder's csv/). Default: Documents/Revline/logs.
  Future<String> Function()? csvDir;

  /// Where the terminal transcript goes (the data folder's terminal/).
  Future<String> Function()? terminalDir;

  /// A new recording file that can't be opened: reports the error and returns the
  /// folder to open it in instead (`DataFolder.fallbackFor`). Null = the error stands.
  Future<String> Function(DataKind kind, Object error)? onWriteFailure;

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

  bool _guessSimulated(TransportSpec spec, [ObdTransport? transport]) {
    if (spec.isSimulated == true) return true;
    if (spec.isSimulated == false) return false;
    if (transport?.kind == TransportKind.demo) return true;
    final text = '${spec.label} ${transport?.name ?? ''}'.toLowerCase();
    return RegExp(r'(^|[^a-z])(demo|sim|simulated?|simulator)([^a-z]|$)').hasMatch(text);
  }

  /// A remote simulator (for example the desktop LAN TCP endpoint joined from
  /// Android) identifies itself from the synthetic ELM firmware/description.
  bool _adapterLooksSimulated(AdapterInfo info) {
    final text = '${info.version} ${info.description}'.toLowerCase();
    return text.contains('simulator') || text.contains('synthetic');
  }

  void _applyStage(int gen, HandshakeStageEvent event) {
    if (gen != _gen || event.attemptId != _attemptId) return;
    final tracker = _handshake;
    if (tracker == null || !tracker.apply(event)) return;
    notifyListeners();
  }

  void _emitLocal(
    int gen,
    HandshakeStageId stage,
    HandshakeStageStatus? status, {
    String? summary,
    String? error,
    String? recovery,
    HandshakeEvidenceDirection? direction,
    String? evidence,
    Iterable<String> unsupportedOptional = const [],
    String? attemptedProtocol,
    String? confirmedProtocol,
  }) {
    _applyStage(
      gen,
      HandshakeStageEvent(
        attemptId: _attemptId,
        stage: stage,
        status: status,
        summary: summary,
        error: error,
        recovery: recovery,
        evidence: direction != null && evidence != null
            ? HandshakeEvidenceLine(direction, evidence)
            : null,
        unsupportedOptional: unsupportedOptional,
        attemptedProtocol: attemptedProtocol,
        confirmedProtocol: confirmedProtocol,
      ),
    );
  }

  /// Records an adapter-selection failure (for example a missing remembered
  /// adapter/port) as stage 1 of a fenced attempt.
  void recordDiscoveryFailure(String reason) {
    if (_client != null || _dongleClient != null || _pendingTransport != null) {
      error = reason;
      notifyListeners();
      return;
    }
    final gen = ++_gen;
    _attemptId = ++_attemptSeq;
    _handshake = HandshakeAttemptTracker(attemptId: _attemptId, isSimulated: false);
    _emitLocal(
      gen,
      HandshakeStageId.discoverAdapter,
      HandshakeStageStatus.failed,
      summary: 'Adapter or port was not found.',
      error: reason,
      recovery: 'Connect or pair the adapter, or pick it again in the adapter list, then retry.',
    );
    state = ConnState.failed;
    error = reason;
    status = 'Connection failed';
    _event('adapter discovery failed: $reason');
    notifyListeners();
  }

  /// Progress text from a transport while it connects (e.g. the baud probe).
  void reportProgress(String text) {
    if (state != ConnState.connecting && state != ConnState.reconnecting) return;
    if (_handshake != null) {
      _emitLocal(_gen, HandshakeStageId.establishTransport, HandshakeStageStatus.running, summary: text);
    }
    _step(text);
  }

  Future<void> connect(TransportSpec spec) async {
    final closingGen = _gen + 1;
    await disconnect(keepError: false, reason: DisconnectBy.newConnection(spec.label));
    if (_gen != closingGen) return;
    // A new connection may be a different car: forget the last one's identity
    // and codes (they stay readable after a disconnect until now).
    vin = null;
    ecuName = null;
    calId = null;
    monitors = null;
    freezeFrame = null;
    dtcs = [];
    dtcsLoaded = false;
    _reopenKLine = null;
    moduleScan = null;
    moduleScanAt = null;
    packLive.clear();
    packLiveAt.clear();
    packLiveError = null;
    identityRead = false;
    // The adapter may be a different one too: its protocol and firmware
    // mustn't show against the new one if this connect fails.
    info = null;
    _lastKind = null;
    _spec = spec;
    _event('connect ${spec.label}${spec.isDongle ? ' (dongle)' : ''}');
    reconnects = 0;
    reconnectAttempt = 0;
    droppedAt = null;
    _conn.info('connect: ${spec.label}'
        '${spec.forceProtocol == null ? '' : ', forced protocol ${spec.forceProtocol!.name}'}'
        '${spec.isDongle ? ' (native dongle)' : ''}');
    await _open(isReconnect: false);
  }

  String _transportRecovery(TransportKind? kind) => switch (kind) {
        TransportKind.ble || TransportKind.bluetoothClassic =>
          'Keep the adapter powered and in range; check Bluetooth pairing/permissions, then retry.',
        TransportKind.wifi => 'Check you are joined to the adapter Wi-Fi network and the address/port, then retry.',
        TransportKind.usb => 'Check the USB cable/adapter is plugged in and permitted, then retry.',
        TransportKind.demo => 'Restart the demo connection.',
        null => 'Check the adapter connection and retry.',
      };

  bool _markVehicleReady(int gen) {
    final snap = _handshake?.snapshot;
    final ecu = snap?.stage(HandshakeStageId.validateEcuResponse).status;
    final caps = snap?.stage(HandshakeStageId.identifyVehicleCapabilities).status;
    if (ecu != HandshakeStageStatus.passed || caps != HandshakeStageStatus.passed) {
      _emitLocal(
        gen,
        HandshakeStageId.vehicleReady,
        HandshakeStageStatus.failed,
        summary: 'Vehicle is not ready for diagnostics.',
        error: 'Requires a validated ECU response (${ecu?.name ?? 'pending'}) and capability discovery (${caps?.name ?? 'pending'}).',
        recovery: 'Turn the ignition on, check the adapter is fully seated, then retry.',
      );
      return false;
    }
    _emitLocal(
      gen,
      HandshakeStageId.vehicleReady,
      HandshakeStageStatus.running,
      summary: 'Validated ECU response and capabilities; preparing diagnostics…',
      confirmedProtocol: snap?.confirmedProtocol,
    );
    _emitLocal(
      gen,
      HandshakeStageId.vehicleReady,
      HandshakeStageStatus.passed,
      summary: 'Vehicle connected — diagnostics ready${snap?.isSimulated == true ? ' (SIMULATED / DEMO)' : ''}.',
      confirmedProtocol: snap?.confirmedProtocol,
      direction: HandshakeEvidenceDirection.info,
      evidence: snap?.confirmedProtocol == null ? 'Validated ECU response + capability discovery' : 'Confirmed protocol: ${snap!.confirmedProtocol}',
    );
    return true;
  }

  Future<void> _open({required bool isReconnect}) async {
    final spec = _spec!;
    final gen = ++_gen;
    _attemptId = ++_attemptSeq;
    _handshake = HandshakeAttemptTracker(
      attemptId: _attemptId,
      isSimulated: _guessSimulated(spec),
      isReconnect: isReconnect,
    );
    state = isReconnect ? ConnState.reconnecting : ConnState.connecting;
    _connSw
      ..reset()
      ..start();
    error = null;
    _step(isReconnect ? 'Reconnecting to ${spec.label}…' : 'Connecting to ${spec.label}…');
    await _trafficSub?.cancel();
    await _retiringConnections;
    if (gen != _gen) return;
    if (isReconnect) {
      _emitLocal(gen, HandshakeStageId.discoverAdapter, HandshakeStageStatus.passed,
          summary: 'Revalidating adapter selection: ${spec.label}${_handshake!.isSimulated ? ' (SIMULATED / DEMO)' : ''}');
    } else {
      _emitLocal(gen, HandshakeStageId.discoverAdapter, HandshakeStageStatus.running,
          summary: 'Selecting diagnostic adapter: ${spec.label}…');
    }
    if (gen != _gen) return;
    if (spec.isDongle) {
      await _openDongle(spec, gen, isReconnect);
      return;
    }
    final ObdTransport transport;
    try {
      transport = spec.create();
    } catch (e) {
      _emitLocal(
        gen,
        HandshakeStageId.discoverAdapter,
        HandshakeStageStatus.failed,
        summary: 'Adapter or port could not be selected.',
        error: '$e',
        recovery: 'Check the adapter is paired/plugged in, pick it again from the list, then retry.',
      );
      state = ConnState.failed;
      error = _friendly(e);
      status = 'Connection failed';
      _event('adapter discovery failed: ${_friendly(e)}');
      notifyListeners();
      return;
    }
    _handshake!.markSimulated(_guessSimulated(spec, transport));
    _emitLocal(
      gen,
      HandshakeStageId.discoverAdapter,
      HandshakeStageStatus.passed,
      summary: 'Adapter selected: ${spec.label} (${transport.kind.label})${_handshake!.isSimulated ? ' — SIMULATED / DEMO' : ''}',
      direction: HandshakeEvidenceDirection.info,
      evidence: 'Selected ${spec.label} via ${transport.kind.label}',
    );
    final client = ObdClient(transport);
    _pendingTransport = client.transport;
    final finished = Completer<void>();
    _pendingFinished = finished.future;
    var adopted = false;
    var cleanedUp = false;
    final trafficSub = client.session.traffic.listen((e) {
      if (gen != _gen) return;
      traffic.add(e);
      _recordTraffic(e);
      // Polling fills the buffer in seconds; typed commands must outlive it.
      trimTraffic(traffic);
    });
    _trafficSub = trafficSub;
    Future<void> cleanup() async {
      if (cleanedUp) return;
      cleanedUp = true;
      // Do not block radio cleanup on stream cancellation; the generation
      // fence already drops any late traffic event from this attempt.
      unawaited(trafficSub.cancel().then((_) {}, onError: (Object _) {}));
      await _closeConnection(client.disconnect);
      if (identical(_trafficSub, trafficSub)) _trafficSub = null;
    }
    try {
      _emitLocal(
        gen,
        HandshakeStageId.establishTransport,
        HandshakeStageStatus.running,
        summary: 'Establishing ${transport.kind.label} transport (${transport.name})${_handshake!.isSimulated ? ' — SIMULATED / DEMO' : ''}…',
      );
      try {
        await client.transport.connect();
      } catch (e) {
        _emitLocal(
          gen,
          HandshakeStageId.establishTransport,
          HandshakeStageStatus.failed,
          summary: '${transport.kind.label} transport connection failed.',
          error: _friendly(e),
          recovery: _transportRecovery(transport.kind),
        );
        rethrow;
      }
      if (gen != _gen) return;
      _emitLocal(
        gen,
        HandshakeStageId.establishTransport,
        HandshakeStageStatus.passed,
        summary: '${transport.kind.label} transport connected (${transport.name})${_handshake!.isSimulated ? ' — SIMULATED / DEMO' : ''}.',
        direction: HandshakeEvidenceDirection.info,
        evidence: 'Connected ${transport.kind.name} transport ${transport.name}',
      );
      _step('Initialising adapter…');
      if (gen != _gen) return;
      final adapterInfo = await client.session.initialize(
        forceProtocol: spec.forceProtocol,
        onStage: (event) => _applyStage(gen, event),
        attemptId: _attemptId,
      );
      if (gen != _gen) return;
      if (_adapterLooksSimulated(adapterInfo) && _handshake != null && !_handshake!.isSimulated) {
        _handshake!.markSimulated(true);
        notifyListeners();
      }
      await _rememberAdapter(spec, gen);
      if (gen != _gen) return;
      info = adapterInfo;
      if (!info!.carConnected) {
        // The adapter is fine; the car is asleep. Not a failure any more.
        _client = client;
        adopted = true;
        _pendingTransport = null;
        _lastKind = client.transport.kind;
        voltage = info?.voltage;
        state = ConnState.waitingForCar;
        if (terminalBus) {
          _emitLocal(gen, HandshakeStageId.identifyVehicleCapabilities, HandshakeStageStatus.skipped,
              summary: 'Terminal-only secondary-bus profile: capability discovery is disabled.');
          _emitLocal(gen, HandshakeStageId.vehicleReady, HandshakeStageStatus.skipped,
              summary: 'Terminal-only profile never claims a vehicle-ready OBD-II connection.');
        }
        status = terminalBus
            ? '${adapterInfo.protocolText} · Terminal ready'
            : 'Adapter connected · turn the ignition on';
        _conn.info('adapter up after $_connSecs s (${info?.version ?? 'unknown version'}), $status');
        _logEvent(status);
        _countReconnect(isReconnect);
        notifyListeners();
        client.transport.done.then((_) => _onDropped(gen));
        if (!terminalBus) unawaited(_waitForCar(gen, client));
        return;
      }
      _step('Finding supported sensors…');
      if (gen != _gen) return;
      _emitLocal(
        gen,
        HandshakeStageId.identifyVehicleCapabilities,
        HandshakeStageStatus.running,
        summary: 'Reading supported PIDs and vehicle identity (read-only)…',
      );
      try {
        client.supportedPids = await client.discoverSupportedPids();
      } catch (e) {
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.failed,
          summary: 'Capability discovery failed.',
          error: _friendly(e),
          recovery: 'Check the ECU answers Mode 01, keep the ignition on, and retry.',
        );
        rethrow;
      }
      if (gen != _gen) return;
      _emitLocal(
        gen,
        HandshakeStageId.identifyVehicleCapabilities,
        HandshakeStageStatus.passed,
        summary: '${client.supportedPids.length} supported PIDs discovered (read-only; VIN optional).',
        direction: HandshakeEvidenceDirection.info,
        evidence: 'Read-only capability probes: 0100/0120/0140/0160/0180/01A0/01C0 + optional 0902/090A/0904/0101',
      );
      _client = client;
      adopted = true;
      _pendingTransport = null;
      _lastKind = client.transport.kind;
      if (!_markVehicleReady(gen)) {
        state = ConnState.failed;
        error = 'Vehicle validation incomplete.';
        status = 'Connection failed';
        notifyListeners();
        return;
      }
      _carUp(client, gen, readIdentity: !isReconnect);
      _countReconnect(isReconnect);
      notifyListeners();
      client.transport.done.then((_) => _onDropped(gen));
    } catch (e, st) {
      await cleanup();
      if (gen != _gen) return;
      if (isReconnect) {
        _conn.info('reconnect attempt $reconnectAttempt failed after $_connSecs s: $e');
        _scheduleReconnect(gen);
        return;
      }
      state = ConnState.failed;
      error = _friendly(e);
      status = 'Connection failed';
      _event('connect failed: ${_friendly(e)}');
      _conn.warning('failed after $_connSecs s: $error ($e)', null, st);
      notifyListeners();
    } finally {
      if (!adopted) await cleanup();
      if (identical(_pendingTransport, client.transport)) _pendingTransport = null;
      if (identical(_pendingFinished, finished.future)) _pendingFinished = null;
      finished.complete();
    }
  }

  /// Retry a failed or adapter-only connection with a fresh attempt id.
  Future<void> retry() async {
    final spec = _spec;
    if (spec == null) return;
    if (state != ConnState.failed && state != ConnState.waitingForCar) return;
    await connect(spec);
  }

  Future<void> _closeConnection(Future<void> Function() close) async {
    try {
      await close();
    } catch (e) {
      _conn.fine('connection cleanup: $e');
    }
  }

  Future<void> _rememberAdapter(TransportSpec spec, int gen) async {
    try {
      await spec.onAdapterReady?.call(() => gen == _gen && (_pendingTransport?.isConnected ?? false));
    } catch (e) {
      // A preferences write must not turn a working adapter into a failed link.
      _conn.warning('could not save adapter preferences: $e');
    }
  }

  void _countReconnect(bool isReconnect) {
    if (!isReconnect) return;
    reconnects++;
    final secs = droppedAt == null ? 0 : DateTime.now().difference(droppedAt!).inMilliseconds / 1000;
    _logEvent('reconnected after ${secs.toStringAsFixed(1)} s (attempt $reconnectAttempt)');
    _conn.info('reconnected after ${secs.toStringAsFixed(1)} s (attempt $reconnectAttempt)');
    droppedAt = null;
    reconnectAttempt = 0;
  }

  /// The car answered: start polling.
  void _carUp(ObdClient client, int gen, {required bool readIdentity}) {
    info = client.session.info;
    voltage = info?.voltage ?? voltage;
    _lastKind = client.transport.kind;
    state = ConnState.connected;
    status = info?.protocolText.replaceFirst('AUTO, ', '') ?? 'Connected';
    _event('connected: ${info?.protocolText ?? ''}');
    _conn.info('connected to $adapterName (${transportKind?.name ?? '?'}) in $_connSecs s, $status, '
        '${client.supportedPids.length} sensors${info?.version == null ? '' : ', ${info!.version}'}');
    if (readIdentity) unawaited(_readIdentity(handshakeGen: gen, handshakeAttempt: _attemptId));
    unawaited(_loop(gen));
  }

  /// Keep asking the car while only the adapter answers (ignition off).
  Future<void> _waitForCar(int gen, ObdClient client) async {
    while (gen == _gen && state == ConnState.waitingForCar && client.transport.isConnected) {
      await Future<void>.delayed(carRetryInterval);
      if (gen != _gen || state != ConnState.waitingForCar) return;
      if (_hold) continue;
      _cycleRunning = true;
      var ok = false;
      try {
        ok = await client.waitForCar(
          onStage: (event) => _applyStage(gen, event),
          attemptId: _attemptId,
        );
        if (!ok) voltage = await client.session.readVoltage() ?? voltage;
      } on ElmException catch (_) {
        if (client.session.consecutiveTimeouts >= 3) {
          _cycleRunning = false;
          _dropReason = 'the adapter stopped answering while waiting for the car (3 timeouts in a row)';
          unawaited(client.transport.disconnect()); // → _onDropped → reconnect loop
          return;
        }
      } finally {
        _cycleRunning = false;
      }
      if (gen != _gen || state != ConnState.waitingForCar) return;
      if (ok) {
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.passed,
          summary: '${client.supportedPids.length} supported PIDs discovered after vehicle wake-up (read-only).',
          direction: HandshakeEvidenceDirection.info,
          evidence: 'Vehicle answered Mode 01 PID 00; capability discovery completed',
        );
        if (!_markVehicleReady(gen)) {
          notifyListeners();
          return;
        }
        _conn.info('car answering');
        _logEvent('car answering');
        _carUp(client, gen, readIdentity: true);
      }
      notifyListeners();
      if (ok) return;
    }
  }

  void _dongleCarUp(DongleClient client, int gen, {required bool readIdentity}) {
    _dongleClient = client;
    _lastKind = client.transport.kind;
    state = ConnState.connected;
    status = 'Connected (native dongle)';
    _event('connected (native dongle)');
    _conn.info('native adapter connected in $_connSecs s, '
        '${client.supportedPids.length} sensors');
    if (readIdentity) unawaited(_readIdentity(handshakeGen: gen, handshakeAttempt: _attemptId));
    unawaited(_loop(gen));
  }

  Future<void> _openDongle(TransportSpec spec, int gen, bool isReconnect) async {
    final DongleClient client;
    try {
      client = DongleClient(spec.create());
    } catch (e) {
      _emitLocal(
        gen,
        HandshakeStageId.discoverAdapter,
        HandshakeStageStatus.failed,
        summary: 'Native dongle or port could not be selected.',
        error: '$e',
        recovery: 'Check the dongle is paired/plugged in, pick it again, then retry.',
      );
      state = ConnState.failed;
      error = _friendly(e);
      status = 'Connection failed';
      _event('adapter discovery failed: ${_friendly(e)}');
      notifyListeners();
      return;
    }
    _handshake!.markSimulated(_guessSimulated(spec, client.transport));
    _emitLocal(
      gen,
      HandshakeStageId.discoverAdapter,
      HandshakeStageStatus.passed,
      summary: 'Adapter selected: ${spec.label} (${client.transport.kind.label})${_handshake!.isSimulated ? ' — SIMULATED / DEMO' : ''}',
      direction: HandshakeEvidenceDirection.info,
      evidence: 'Selected native dongle ${spec.label} via ${client.transport.kind.label}',
    );
    _pendingTransport = client.transport;
    final finished = Completer<void>();
    _pendingFinished = finished.future;
    var adopted = false;
    var cleanedUp = false;
    Future<void> cleanup() async {
      if (cleanedUp) return;
      cleanedUp = true;
      await _closeConnection(client.disconnect);
    }
    try {
      await client.connect(
        protocol: DongleProtocol.isoTpObd2,
        onStage: (event) => _applyStage(gen, event),
        attemptId: _attemptId,
      );
      if (gen != _gen) return;
      await _rememberAdapter(spec, gen);
      if (gen != _gen) return;
      _step('Finding supported sensors…');
      if (gen != _gen) return;
      // Sensor discovery needs a valid Mode 01 PID 00 answer. A failure here
      // must not turn the dongle's protocol ACK into a failed connection.
      try {
        client.supportedPids = await client.discoverSupportedPids(
          onStage: (event) => _applyStage(gen, event),
          attemptId: _attemptId,
        );
      } catch (_) {
        client.supportedPids = {};
      }
      if (gen != _gen) return;
      _dongleClient = client;
      adopted = true;
      _pendingTransport = null;
      _lastKind = client.transport.kind;
      if (client.carConnected) {
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.running,
          summary: 'Reading supported PIDs and vehicle identity (read-only)…',
        );
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.passed,
          summary: '${client.supportedPids.length} supported PIDs discovered (read-only; VIN optional).',
          direction: HandshakeEvidenceDirection.info,
          evidence: 'Read-only capability probes over native dongle; 0902/090A/0904/0101 optional',
        );
        final ready = _markVehicleReady(gen);
        if (ready) _dongleCarUp(client, gen, readIdentity: !isReconnect);
        if (isReconnect) {
          reconnects++;
          droppedAt = null;
          reconnectAttempt = 0;
        }
        notifyListeners();
        client.transport.done.then((_) => _onDropped(gen));
        if (!ready) {
          state = ConnState.failed;
          error = 'Vehicle validation incomplete.';
          status = 'Connection failed';
          notifyListeners();
        }
        return;
      }
      state = ConnState.waitingForCar;
      status = 'Adapter connected · turn the ignition on';
      _event('native adapter up, car not answering');
      _conn.info('native adapter ready in $_connSecs s, car: silent, '
          '${client.supportedPids.length} sensors');
      if (isReconnect) {
        reconnects++;
        droppedAt = null;
        reconnectAttempt = 0;
      }
      notifyListeners();
      client.transport.done.then((_) => _onDropped(gen));
      unawaited(_waitForDongleCar(gen, client));
    } catch (e, st) {
      await cleanup();
      if (gen != _gen) return;
      if (isReconnect) {
        _conn.info('reconnect attempt $reconnectAttempt failed after $_connSecs s: $e');
        _scheduleReconnect(gen);
        return;
      }
      state = ConnState.failed;
      error = _friendly(e);
      status = 'Connection failed';
      _event('connect failed: ${_friendly(e)}');
      _conn.warning('failed after $_connSecs s: $error ($e)', null, st);
      notifyListeners();
    } finally {
      if (!adopted) await cleanup();
      if (identical(_pendingTransport, client.transport)) _pendingTransport = null;
      if (identical(_pendingFinished, finished.future)) _pendingFinished = null;
      finished.complete();
    }
  }

  Future<void> _waitForDongleCar(int gen, DongleClient client) async {
    while (gen == _gen && state == ConnState.waitingForCar && client.transport.isConnected) {
      await Future<void>.delayed(carRetryInterval);
      if (gen != _gen || state != ConnState.waitingForCar) return;
      if (_hold) continue;
      _cycleRunning = true;
      try {
        client.supportedPids = await client.discoverSupportedPids(
          onStage: (event) => _applyStage(gen, event),
          attemptId: _attemptId,
        );
      } on DongleException catch (e) {
        _conn.fine('waiting for native vehicle: $e');
      } finally {
        _cycleRunning = false;
      }
      if (gen != _gen || state != ConnState.waitingForCar) return;
      if (client.session.consecutiveTimeouts >= 3) {
        _dropReason = 'the native dongle stopped answering while waiting for the car';
        await client.transport.disconnect();
        return;
      }
      if (client.carConnected) {
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.running,
          summary: 'Reading supported PIDs and vehicle identity (read-only)…',
        );
        _emitLocal(
          gen,
          HandshakeStageId.identifyVehicleCapabilities,
          HandshakeStageStatus.passed,
          summary: '${client.supportedPids.length} supported PIDs discovered after vehicle wake-up (read-only).',
          direction: HandshakeEvidenceDirection.info,
          evidence: 'Vehicle answered Mode 01 PID 00; capability discovery completed',
        );
        if (_markVehicleReady(gen)) {
          _logEvent('car answering (native dongle)');
          _dongleCarUp(client, gen, readIdentity: true);
        }
        notifyListeners();
        return;
      }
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

  /// Set just before Revline closes a link it gave up on, so [_onDropped]
  /// can say why; null means the adapter side closed it.
  String? _dropReason;

  void _onDropped(int gen) {
    if (gen != _gen || (state != ConnState.connected && state != ConnState.waitingForCar)) return;
    final why = _dropReason ??
        (_client?.session.closedAfterLostPrompt == true
            ? 'the adapter prompt did not return after a timeout'
            : 'the adapter connection closed (out of range, powered off, or the system dropped it)');
    _dropReason = null;
    _client = null;
    _dongleClient = null;
    droppedAt = DateTime.now();
    reconnectAttempt = 0;
    _markAll({...lastOutcome.keys, for (final p in _logPids) p.pid}, ReadOutcome.timeout);
    _conn.warning('link lost: $why');
    _event('link lost: $why');
    // The drive file keeps the plain marker (the viewer labels it).
    _writeLogRow(event: 'link lost');
    _scheduleReconnect(gen);
  }

  /// Keep trying with back-off (1, 2, 3, 5, 8, 13 s …) for [reconnectWindow].
  /// The CSV log stays open throughout, so one drive = one file.
  void _scheduleReconnect(int gen) {
    if (gen != _gen || _spec == null) return;
    final since = DateTime.now().difference(droppedAt ?? DateTime.now());
    if (since > reconnectWindow) {
      state = ConnState.failed;
      error = 'Lost the adapter and could not get it back within ${reconnectWindow.inMinutes} minutes.';
      status = 'Connection lost';
      _conn.warning('gave up reconnecting after ${reconnectWindow.inMinutes} min');
      _logEvent('gave up reconnecting');
      notifyListeners();
      return;
    }
    reconnectAttempt++;
    state = ConnState.reconnecting;
    status = 'Link lost — reconnecting (attempt $reconnectAttempt)…';
    notifyListeners();
    const steps = [1, 2, 3, 5, 8, 13];
    final wait = Duration(seconds: steps[math.min(reconnectAttempt - 1, steps.length - 1)]);
    _conn.info('reconnect attempt $reconnectAttempt in ${wait.inSeconds} s');
    Future<void>.delayed(wait, () {
      if (gen == _gen && state == ConnState.reconnecting) _open(isReconnect: true);
    });
  }

  /// Close the connection (and the recording, if one is running). [reason]
  /// says who asked; see [DisconnectBy].
  Future<void> disconnect({bool keepError = true, String reason = DisconnectBy.unspecified}) async {
    if (state != ConnState.idle) {
      _conn.info('disconnect (was ${state.name}): $reason${logging ? ', recording stops' : ''}');
      _event('disconnect: $reason');
    }
    _dropReason = null;
    final gen = ++_gen;
    final stopMeasurements = _stopKLineMeasurements;
    if (stopMeasurements != null) {
      await stopMeasurements();
      if (gen != _gen) return;
    }
    final c = _client;
    final d = _dongleClient;
    final pending = _pendingTransport;
    final pendingFinished = _pendingFinished;
    _pendingFinished = null;
    final trafficSub = _trafficSub;
    _pendingTransport = null;
    _trafficSub = null;
    _client = null;
    _dongleClient = null;
    Future<void> close() async {
      if (trafficSub != null) {
        // Never block closing the radio on stream cancellation; late traffic
        // is ignored by the generation fence above.
        unawaited(trafficSub.cancel().then((_) {}, onError: (Object _) {}));
      }
      if (pending != null) await _closeConnection(pending.disconnect);
      if (c != null) await _closeConnection(c.disconnect);
      if (d != null) await _closeConnection(d.disconnect);
    }
    final closing = close();
    // Register active closes before yielding too: a second Disconnect/Connect
    // must not lose sight of a socket that is still closing by device id.
    _retiringConnections = Future.wait<void>([
      _retiringConnections, closing, ?pendingFinished,
    ]).then((_) {});
    await closing;
    if (gen != _gen) return;
    if (logging) await stopLog();
    if (gen != _gen) return;
    alarms.clear();
    silencedAlarms.clear();
    droppedAt = null;
    reconnectAttempt = 0;
    state = ConnState.idle;
    status = 'Not connected';
    if (!keepError) error = null;
    values.clear();
    hz = 0;
    voltage = null;
    if (!_disposed) notifyListeners();
  }

  static const _fast = fastPids;

  /// (fast, slow) PIDs a poll cycle works through if [logPids] were being
  /// recorded: the gauges watched, alarms, trip inputs and so on count too.
  (int, int) pollShapeFor(List<PidDef> logPids) {
    final keep = _logPids;
    _logPids = [...keep, ...logPids];
    try {
      final set = _pollSet().where((p) => p.pid <= 0xFF).toList();
      final fast = set.where((p) => _fast.contains(p.pid)).length;
      return (fast, set.length - fast);
    } finally {
      _logPids = keep;
    }
  }

  List<PidDef> _pollSet() {
    final sup = supported;
    final ids = <int>{
      ..._watched,
      if (allSensors) ...sup,
      if (allSensors) ...availableComputed(sup).map((p) => p.pid),
      ..._logPids.map((p) => p.pid),
      0x0D,
      for (final r in alarmRules)
        if (r.enabled) r.pid,
    };
    // Real inputs for any computed value on screen, plus the trip computer (always on).
    ids.addAll(inputsFor([...ids.where(isComputedPid), CPid.tripFuel, CPid.tripDistance], sup));
    return [
      for (final p in pidTable)
        if (ids.contains(p.pid) && (sup.isEmpty || sup.contains(p.pid))) p,
    ];
  }

  /// The link live data is read through: the native dongle when one is
  /// connected, otherwise the ELM327 client.
  bool get _pollLinkUp =>
      _dongleClient?.transport.isConnected ?? _client?.transport.isConnected ?? false;

  /// Battery voltage: ATRV on an ELM327; PID 0x42 on the dongle (it has no
  /// AT layer), when the car supports it.
  Future<double?> _readVolts(ObdClient? elm, DongleClient? dongle) async {
    if (dongle != null) {
      if (!dongle.supportedPids.contains(0x42)) return null;
      return (await dongle.readPids([pidById[0x42]!]))[0x42]?.value;
    }
    return elm?.session.readVoltage();
  }

  Future<void> _loop(int gen) async {
    var cycle = 0;
    // Every 10 s at Detailed: rate, cycles, timeouts and the slowest cycle.
    final statSw = Stopwatch()..start();
    var statCycles = 0, statTimeouts = 0, slowestMs = 0;
    String? lastError;
    _conn.info('polling ${_pollSet().length} PIDs');
    // The ELM bring-up has just read ATRV; the dongle has no reading yet.
    var lastVolt = _dongleClient != null ? DateTime(2000) : DateTime.now();
    var slowCursor = 0;
    while (gen == _gen && _pollLinkUp) {
      if (_hold) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      _cycleRunning = true;
      final dongle = _dongleClient;
      final elm = dongle == null ? _client : null;
      if (dongle == null && elm == null) {
        _cycleRunning = false;
        break;
      }
      final sw = Stopwatch()..start();
      final set = _pollSet();
      final fast = set.where((p) => _fast.contains(p.pid)).toList();
      final slow = set.where((p) => !_fast.contains(p.pid)).toList();
      final due = <PidDef>[...fast];
      if (slow.isNotEmpty) {
        // Everything slow is read on the first cycle, then 3 per cycle round-robin.
        final n = cycle == 0 ? slow.length : math.max(1, slowPerCycle);
        for (var i = 0; i < n && i < slow.length; i++) {
          due.add(slow[(slowCursor + i) % slow.length]);
        }
        slowCursor = (slowCursor + n) % slow.length;
      }
      try {
        _cycleTimeouts = 0;
        final r = dongle != null ? await dongle.readPids(due) : await elm!.readPids(due);
        final now = DateTime.now();
        _markRead([for (final p in due) if (p.pid <= 0xFF) p.pid], r.keys, now);
        for (final e in r.entries) {
          final v = e.value.value;
          values[e.key] = v;
          lows[e.key] = lows[e.key] == null ? v : (v < lows[e.key]! ? v : lows[e.key]!);
          highs[e.key] = highs[e.key] == null ? v : (v > highs[e.key]! ? v : highs[e.key]!);
        }
        // Computed values (fuel, economy, boost, trip) and alarms.
        for (final e in trip.update(values, now).entries) {
          final v = e.value;
          lastOkAt[e.key] = now;
          lastOutcome[e.key] = ReadOutcome.ok;
          values[e.key] = v;
          lows[e.key] = lows[e.key] == null ? v : math.min(v, lows[e.key]!);
          highs[e.key] = highs[e.key] == null ? v : math.max(v, highs[e.key]!);
        }
        // A failed read must interrupt a pending alarm for that PID. Other
        // signals may be scheduled for a later polling cycle.
        final alarmValues = Map<int, double>.of(values);
        for (final p in due) {
          if (!r.containsKey(p.pid)) alarmValues.remove(p.pid);
        }
        final fresh = alarms.check(alarmRules, alarmValues, now);
        silencedAlarms.retainWhere(alarms.active.containsKey);
        if (logging) {
          for (final a in fresh) {
            final name = pidById[a.rule.pid]?.label ?? 'PID ${a.rule.pid}';
            _logEvent('Alarm: $name ${a.high ? 'above' : 'below'} threshold');
          }
        }
        if (fresh.isNotEmpty) onAlarm?.call(fresh);
        final spd = r[0x0D]?.value;
        if (spd != null) {
          if (_lastSpeedAt != null) {
            final dt = now.difference(_lastSpeedAt!).inMilliseconds / 3600000;
            if (dt > 0 && dt < 0.0014) onDrivenKm?.call(spd * dt);
          }
          _lastSpeedAt = now;
        }
        if (now.difference(lastVolt) >= voltEvery) {
          lastVolt = now;
          voltage = await _readVolts(elm, dongle) ?? voltage;
        }
        // The dongle client skips unanswered PIDs instead of throwing, so a
        // dongle that stays connected over BLE but went silent shows up here.
        if (dongle != null && dongle.session.consecutiveTimeouts >= 3) {
          _dropReason = 'the dongle stopped answering (3 timeouts in a row)';
          await dongle.transport.disconnect(); // → _onDropped → reconnect loop
          break;
        }
      } on ElmException catch (e) {
        if (e.kind == ElmErrorKind.timeout) {
          statTimeouts++;
          _cycleTimeouts++;
          _linkTimeouts++;
          _markAll([for (final p in due) p.pid], ReadOutcome.timeout);
        }
        _conn.finer(() => 'cycle $cycle: $e');
        if (elm != null && elm.session.consecutiveTimeouts >= 3) {
          _conn.info('3 timeouts in a row: closing the link');
          _dropReason = 'the adapter stopped answering live data (3 timeouts in a row)';
          await elm.transport.disconnect();
          break;
        }
        if (!e.isBenign) await Future<void>.delayed(const Duration(milliseconds: 150));
      } catch (e, st) {
        // Logged once per distinct error, so a repeating fault doesn't flood.
        if ('$e' != lastError) _conn.warning('poll cycle failed', e, st);
        lastError = '$e';
        await Future<void>.delayed(const Duration(milliseconds: 200));
      } finally {
        _cycleRunning = false;
      }
      sw.stop();
      if (gen != _gen) break;
      final ms = sw.elapsedMilliseconds.clamp(1, 100000);
      hz = hz == 0 ? 1000 / ms : hz * 0.8 + (1000 / ms) * 0.2;
      _conn.finer(() => 'cycle $cycle: ${due.length} PIDs in $ms ms');
      statCycles++;
      if (ms > slowestMs) slowestMs = ms;
      _linkCycles++;
      if (ms > _linkSlowestMs) _linkSlowestMs = ms;
      if (statSw.elapsed >= const Duration(seconds: 10)) {
        _conn.fine('${hz.toStringAsFixed(1)} Hz, $statCycles cycles, $statTimeouts timeouts, slowest $slowestMs ms');
        statSw
          ..reset()
          ..start();
        statCycles = statTimeouts = slowestMs = 0;
      }
      _writeLogRow(timeouts: _cycleTimeouts);
      _linkSnapshot();
      checkAutoStart(speed: values[0x0D]);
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
    _conn.info('stopped polling after $cycle cycles');
  }

  Future<void> _readIdentity({int? handshakeGen, int? handshakeAttempt}) async {
    if (terminalBus) return;
    try {
      if (_dongleClient != null) {
        final c = _dongleClient!;
        vin = await c.readVin();
        ecuName = await c.readEcuName();
        calId = await c.readCalibrationId();
        monitors = await c.readMonitorStatus();
      } else {
        final c = _client;
        if (c == null) return;
        vin = await c.readVin();
        ecuName = await c.readEcuName();
        calId = await c.readCalibrationId();
        monitors = await c.readMonitorStatus();
      }
    } catch (e) {
      _codesLog.info('identity read stopped: $e');
    }
    final v = vin;
    // Hidden on export when the user ticks VIN (Settings → Debug log).
    if (v != null && v.isNotEmpty) DebugLog.instance.redactor.note(RedactKind.vin, v);
    _codesLog.info('identity: VIN ${v ?? '-'}, ECU ${ecuName ?? '-'}, calibration ${calId ?? '-'}'
        '${monitors == null ? '' : ', MIL ${monitors!.milOn ? 'on' : 'off'}'}');
    identityRead = true;
    final gen = handshakeGen ?? _gen;
    final attempt = handshakeAttempt ?? _attemptId;
    if (gen == _gen && attempt == _attemptId) {
      final unsupported = <String>[
        if ((vin ?? '').trim().isEmpty) 'VIN (0902 optional)',
        if ((ecuName ?? '').trim().isEmpty) 'ECU name (090A optional)',
        if ((calId ?? '').trim().isEmpty) 'Calibration ID (0904 optional)',
        if (monitors == null) 'Monitor status (0101 optional)',
      ];
      _emitLocal(
        gen,
        HandshakeStageId.identifyVehicleCapabilities,
        HandshakeStageStatus.passed,
        summary: 'Read-only identity probes finished${v == null || v.isEmpty ? '; VIN unavailable (optional)' : '; VIN read (redacted in diagnostics)'}.',
        direction: HandshakeEvidenceDirection.info,
        evidence: 'Read-only probes: 0902 VIN ${v == null || v.isEmpty ? 'unavailable' : '<redacted>'}, 090A ECU name, 0904 calibration ID, 0101 monitor status',
        unsupportedOptional: unsupported,
      );
    }
    _snapIdentity();
    if (monitors != null) _snap(SnapKind.readiness, encodeReadiness(monitors!));
    notifyListeners();
  }

  Future<void> refreshIdentity() => _readIdentity();

  Future<void> readCodes() async {
    if (terminalBus || (_client == null && _dongleClient == null)) return;
    busy = true;
    notifyListeners();
    try {
      if (_dongleClient != null) {
        final c = _dongleClient!;
        dtcs = await c.readDtcs();
        monitors = await c.readMonitorStatus();
        freezeFrame = null;
      } else {
        final c = _client!;
        dtcs = await c.readDtcs();
        monitors = await c.readMonitorStatus();
        freezeFrame = dtcs.isEmpty
            ? null
            : await c.readFreezeFrame([for (final id in [0x0C, 0x0D, 0x05, 0x04, 0x06, 0x07, 0x0F, 0x11]) pidById[id]!]);
      }
      dtcsLoaded = true;
      _snapCodes();
      _codesLog.info('read codes: ${dtcs.length}${dtcs.isEmpty ? '' : ' (${dtcs.map((d) => d.code).join(', ')})'}'
          '${freezeFrame == null ? '' : ', freeze frame'}');
    } catch (e, st) {
      error = _friendly(e);
      _codesLog.warning('read codes failed: $error', e, st);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> clearCodes() async {
    if (terminalBus || (_client == null && _dongleClient == null)) return false;
    busy = true;
    notifyListeners();
    try {
      _codesLog.info('clear codes: asked');
      final ok = _dongleClient != null ? await _dongleClient!.clearDtcs() : await _client!.clearDtcs();
      _codesLog.info('clear codes: ${ok ? 'the car confirmed' : 'not confirmed'}');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      busy = false;
      await readCodes();
      return ok;
    } catch (e, st) {
      error = _friendly(e);
      _codesLog.warning('clear codes failed: $error', e, st);
      busy = false;
      notifyListeners();
      return false;
    }
  }

  Future<double?> readOdometer() async {
    if (!supported.contains(0xA6)) return null;
    if (_dongleClient != null) {
      return (await _dongleClient!.readPids([pidById[0xA6]!]))[0xA6]?.value;
    }
    final c = _client;
    if (c == null) return null;
    return (await c.readPids([pidById[0xA6]!]))[0xA6]?.value;
  }

  Future<String> sendRaw(String cmd) async {
    final up = cmd.trim().toUpperCase();
    _transcript.write('> $up\n');
    if (_dongleClient != null) {
      _transcript.write('(binary dongle has no AT terminal)\n');
      return '(binary dongle has no AT terminal)';
    }
    final c = _client;
    if (c == null) {
      _transcript.write('(not connected)\n');
      return '(not connected)';
    }
    final polling = isConnected;
    final sw = Stopwatch()..start();
    final resp = await c.session.sendRaw(up, timeout: const Duration(seconds: 6), manual: true);
    final body = resp.trimRight();
    if (body.isNotEmpty) _transcript.write('$body\n');
    // Typed commands are few and can change the adapter under live data, so
    // they're logged at Basic (the reply's bytes only at Verbose, via `elm`).
    final summary = terminalReplySummary(up, body);
    _term.info('$up → $summary, ${sw.elapsedMilliseconds} ms${polling ? ' (live data running)' : ''}');
    _event('terminal: $up → $summary');
    return resp;
  }

  /// Clears the capture buffer (the on-screen traffic is untouched).
  void clearTranscript() {
    _transcript.clear();
    notifyListeners();
  }

  /// Writes the capture buffer to `terminal-<stamp>.txt` in the terminal folder
  /// and returns the path (null when nothing was captured).
  Future<String?> saveTranscript() async {
    final text = _transcript.toString();
    if (text.trim().isEmpty) return null;
    final dir = terminalDir;
    final name = 'terminal-${_transcriptStamp(DateTime.now())}.txt';
    final sink = createLineSink();
    String path;
    try {
      path = await sink.open('${await (dir?.call() ?? defaultDrivesDir())}$pathSeparator$name');
    } catch (e) {
      final retry = onWriteFailure;
      if (retry == null) rethrow;
      path = await sink.open('${await retry(DataKind.terminal, e)}$pathSeparator$name');
    }
    // One line per transcript line (the buffer already holds the newlines).
    for (final l in text.split('\n')) {
      sink.line(l);
    }
    await sink.close();
    return path;
  }

  static String _transcriptStamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  // ── recording ──
  bool _starting = false;

  Future<void> startLog(List<PidDef> pids, Units u, {bool system = false}) async {
    if (logging || _starting) return;
    _starting = true;
    try {
      if (benchmarking) {
        _benchCancel = true;
        while (benchmarking) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
      await _startLog(pids, u, system);
      if (readAtStart && logging) {
        // Read-only: codes + freeze frame, then identity and readiness. Both
        // land in the drive as snapshots at the moment they're read.
        unawaited(() async {
          try {
            await readCodes();
            await refreshIdentity();
          } catch (e) {
            _rec.warning('read at start failed: $e');
          }
        }());
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _startLog(List<PidDef> pids, Units u, bool system) async {
    units = u;
    _logPids = pids;
    _system = system;
    _recCsvQ = csvQualityCols;
    _recStale = staleAfter;
    _lastTx = null;
    _lastLinkSnap = null;
    _linkCycles = _linkTimeouts = _linkSlowestMs = 0;
    _quality = QualityTracker(thresholds);
    markerCount = 0;
    lastQualityLow = null;
    lastSummary = null;
    final sink = createLogSink();
    final ts = DateTime.now();
    final base = sessionBaseName(ts);
    final header = [
      'time_s',
      for (final p in pids) ...['${p.label} (${u.unit(p)})', if (_recCsvQ) '${p.label} q'],
      'voltage (V)',
      'event',
    ];
    try {
      logPath = await sink.open('$base.csv', header, dir: await csvDir?.call());
    } catch (e) {
      final retry = onWriteFailure;
      if (retry == null) rethrow;
      logPath = await sink.open('$base.csv', header, dir: await retry(DataKind.csv, e));
    }
    logStarted = ts;
    await _openSession(ts, base, pids);
    // Rows start only once both files are open, so they hold the same samples.
    _rows = 0;
    _log = sink;
    _rec.info('start: ${pids.length} channels → $logPath + ${sessionPath ?? '(no drive file: $sessionError)'}');
    _event('recording started: ${pids.length} channels');
    _quietSince = null;
    _guard?.cancel();
    _guard = Timer.periodic(autoStopCheckEvery, (_) => _checkGuard());
    notifyListeners();
  }

  Future<void> _openSession(DateTime ts, String base, List<PidDef> pids) async {
    sessionPath = null;
    sessionError = null;
    try {
      final sink = createLineSink();
      final name = '$base$sessionExtension';
      try {
        sessionPath = await sink.open('${await (drivesDir?.call() ?? defaultDrivesDir())}$pathSeparator$name');
      } catch (e) {
        final retry = onWriteFailure;
        if (retry == null) rethrow;
        sessionPath = await sink.open('${await retry(DataKind.drives, e)}$pathSeparator$name');
      }
      _sessionSink = sink;
      _session = SessionWriter(
        sink.line,
        SessionHeader(
          started: ts,
          app: appVersion,
          source: kIsWeb ? 'web' : defaultTargetPlatform.name,
          car: SessionCar(vin: vin, ecu: ecuName, calId: calId),
          adapter: SessionAdapter(
            name: adapterName,
            kind: transportKind?.name ?? '',
            version: info?.version ?? '',
            protocol: info?.protocolText.replaceFirst('AUTO, ', '') ?? '',
          ),
          demo: isDemo,
          channels: [for (final p in pids) SessionChannel.forPid(p), SessionChannel.voltage],
          staleAfterMs: _recStale.inMilliseconds,
          system: _system,
        ),
      );
      // What was already read this connection goes in at the start.
      _snapIdentity();
      if (dtcsLoaded) _snapCodes();
      if (!dtcsLoaded && monitors != null) _snap(SnapKind.readiness, encodeReadiness(monitors!));
      if (moduleScan != null) _snap(SnapKind.modules, encodeModules(moduleScan!));
    } catch (e) {
      _session = null;
      _sessionSink = null;
      sessionPath = null;
      sessionError = 'Could not write the drive file: $e';
      _rec.warning(sessionError);
    }
  }

  double get _logSeconds => logStarted == null ? 0 : DateTime.now().difference(logStarted!).inMilliseconds / 1000;

  void _snap(String kind, Map<String, Object?> data) => _session?.snapshot(_logSeconds, kind, data);

  void _snapIdentity() {
    if ((vin ?? '').isEmpty && (ecuName ?? '').isEmpty && (calId ?? '').isEmpty) return;
    _snap(SnapKind.identity, encodeIdentity(vin: vin, ecu: ecuName, calId: calId));
  }

  void _snapCodes() {
    _snap(SnapKind.codes, encodeCodes(dtcs));
    if (freezeFrame != null) _snap(SnapKind.freeze, encodeFreeze(freezeFrame!));
    if (monitors != null) _snap(SnapKind.readiness, encodeReadiness(monitors!));
  }

  void _writeLogRow({String event = '', int timeouts = 0}) {
    final sink = _log;
    if (sink == null) return;
    final t = _logSeconds;
    final blank = event.isNotEmpty;
    _rows++;
    final now = DateTime.now();
    final q = blank
        ? const <CellQuality>[]
        : [
            for (final p in _logPids)
              values[p.pid] == null
                  ? CellQuality.noData
                  : cellQuality(lastOk: lastOkAt[p.pid], last: lastOutcome[p.pid], now: now, staleAfter: _recStale),
          ];
    String cell(int i) {
      final p = _logPids[i];
      if (blank || q[i] != CellQuality.fresh) return '';
      return units.convert(p, values[p.pid]!).toStringAsFixed(units.decimals(p) + 1);
    }

    sink.row([
      t.toStringAsFixed(3),
      for (var i = 0; i < _logPids.length; i++) ...[cell(i), if (_recCsvQ) blank ? '' : q[i].csv],
      blank ? '' : voltage?.toStringAsFixed(2) ?? '',
      event,
    ]);
    if (blank) {
      _session?.event(t, event);
      return;
    }
    _session?.sample(
      t,
      [for (var i = 0; i < _logPids.length; i++) q[i] == CellQuality.fresh ? values[_logPids[i].pid] : null, voltage],
      // Voltage is read on its own schedule; it isn't marked.
      quality: [...q, CellQuality.fresh],
    );
    final change = _quality?.add(t, q, timeouts: timeouts);
    if (change != null) {
      _logEvent(change.event);
      if (change is QualityLow) {
        lastQualityLow = change;
        lastQualityWorst = _quality!.worstChannels([for (final p in _logPids) p.label]);
        _rec.info(change.event);
        onQualityLow?.call(change, lastQualityWorst);
      } else {
        _rec.info(change.event);
      }
      notifyListeners();
    }
  }

  /// A marker row with no values (link lost, reconnected …).
  void _logEvent(String event) {
    _event(event);
    _writeLogRow(event: event);
  }

  // ── always-on diagnostics log ──
  final _events = <(DateTime, String)>[];
  static const _maxEvents = 300;

  /// Link type of the last connection, kept after a disconnect so the
  /// diagnostics can say what the last session used.
  TransportKind? _lastKind;

  void _event(String message) {
    _events.add((DateTime.now(), message));
    if (_events.length > _maxEvents) {
      _events.removeRange(0, _events.length - _maxEvents);
    }
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// `HH:MM:SS` for today, `MM-DD HH:MM:SS` for an earlier day.
  static String _eventTime(DateTime t, DateTime now) {
    final hms = '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
    final today = t.year == now.year && t.month == now.month && t.day == now.day;
    return today ? hms : '${_two(t.month)}-${_two(t.day)} $hms';
  }

  /// A copyable snapshot of connection + scan state and the recent event log.
  ///
  /// While nothing is connected, what is known about the last connection
  /// (adapter, protocol, firmware, VIN, module scan) is grouped under
  /// "last session", so it doesn't read as live.
  String diagnosticsReport() {
    final now = DateTime.now();
    final b = StringBuffer('Revline diagnostics\n');
    b.writeln('app: Revline $appVersion (${kIsWeb ? 'web' : defaultTargetPlatform.name})');
    b.writeln('captured: ${now.year}-${_two(now.month)}-${_two(now.day)} ${_eventTime(now, now)}');
    b.writeln('state: ${state.name}');
    b.writeln('status: $status');
    if (error != null) b.writeln('error: $error');
    final live = state != ConnState.idle && state != ConnState.failed;
    final spec = _spec;
    var pad = '';
    if (live) {
      b.writeln('transport: ${(transportKind ?? _lastKind)?.name ?? 'none'}');
    } else {
      b.writeln('transport: none');
      if (spec != null) {
        b.writeln('last session (not connected now):');
        pad = '  ';
        b.writeln('${pad}link: ${_lastKind?.name ?? '-'}');
      }
    }
    b.writeln('${pad}dongle: ${(spec?.isDongle ?? false) ? 'yes' : 'no'}');
    b.writeln('${pad}adapter: ${adapterName.isEmpty ? '-' : adapterName}');
    if (info != null) {
      b.writeln('${pad}protocol: ${info!.protocolText}');
      b.writeln('${pad}firmware: ${info!.version}');
    }
    b.writeln('${pad}vin: ${vin ?? '-'}');
    final ms = moduleScan;
    if (ms != null) {
      final found = ms.where((r) => r.present).length;
      b.writeln('${pad}module scan: $found/${ms.length} found');
      for (final r in ms) {
        b.writeln('$pad  ${r.module.address.padLeft(2, '0')} ${r.module.name}: '
            '${r.present ? 'part ${r.partNumber ?? '?'}' : 'no answer'}');
      }
    } else {
      b.writeln('${pad}module scan: not run');
    }
    b.writeln('events:');
    for (final (t, e) in _events) {
      b.writeln('  ${_eventTime(t, now)}  $e');
    }
    return b.toString();
  }

  // ── data quality & system data (PROD-040.47) ──

  /// Slow (round-robin) sensors read per poll cycle.
  int slowPerCycle = 3;

  /// How often battery voltage is read.
  Duration voltEvery = const Duration(seconds: 5);

  /// A recorded value older than this is stale.
  Duration staleAfter = const Duration(seconds: 2);
  QualityThresholds thresholds = const QualityThresholds();

  /// CSV: a quality column after each sensor.
  bool csvQualityCols = true;

  /// System data recordings: link stats this often.
  Duration linkEvery = const Duration(seconds: 10);

  /// A low-quality spell started (the UI shows the warning).
  void Function(QualityLow low, List<String> worst)? onQualityLow;

  /// Last good read and last outcome of each PID this connection.
  final Map<int, DateTime> lastOkAt = {};
  final Map<int, ReadOutcome> lastOutcome = {};

  QualityTracker? _quality;
  QualityLow? lastQualityLow;

  /// Slowest sensors (labels) when [lastQualityLow] started.
  List<String> lastQualityWorst = const [];

  /// The last recording was made with System data.
  bool lastWasSystem = false;
  bool get qualityLow => _quality?.low ?? false;

  /// Quality of the last recording, set when it stops.
  QualitySummary? lastSummary;

  bool _system = false;

  // Fixed for the recording when it starts: the CSV header and the drive's
  // staleAfterMs must match every row, whatever Settings does meanwhile.
  bool _recCsvQ = true;
  Duration _recStale = const Duration(seconds: 2);
  DateTime? _lastTx, _lastLinkSnap;
  var _linkCycles = 0, _linkTimeouts = 0, _linkSlowestMs = 0, _cycleTimeouts = 0;

  /// How trustworthy [pid]'s value is right now.
  CellQuality qualityOf(int pid) =>
      cellQuality(lastOk: lastOkAt[pid], last: lastOutcome[pid], now: DateTime.now(), staleAfter: staleAfter);

  void _markRead(Iterable<int> asked, Iterable<int> answered, DateTime now) {
    final got = answered.toSet();
    for (final pid in asked) {
      if (got.contains(pid)) {
        lastOkAt[pid] = now;
        lastOutcome[pid] = ReadOutcome.ok;
      } else {
        lastOutcome[pid] = ReadOutcome.noData;
      }
    }
  }

  void _markAll(Iterable<int> pids, ReadOutcome o) {
    for (final pid in pids) {
      lastOutcome[pid] = o;
    }
  }

  /// One adapter message into a System data drive.
  void _recordTraffic(TrafficEntry e) {
    final w = _session;
    if (w == null || !_system || logStarted == null) return;
    final s = e.at.difference(logStarted!).inMicroseconds / 1e6;
    if (s < 0) return;
    switch (e.dir) {
      case TrafficDir.tx:
        _lastTx = e.at;
        w.traffic(s, '>', e.text);
      case TrafficDir.rx:
        final tx = _lastTx;
        w.traffic(s, '<', e.text, ms: tx == null ? null : e.at.difference(tx).inMilliseconds);
      case TrafficDir.info:
      case TrafficDir.error:
        w.traffic(s, '!', e.text);
    }
  }

  void _linkSnapshot() {
    if (!_system || _session == null) return;
    final now = DateTime.now();
    final last = _lastLinkSnap ?? logStarted ?? now;
    if (now.difference(last) < linkEvery) return;
    _lastLinkSnap = now;
    _snap('link', {
      'hz': double.parse(hz.toStringAsFixed(2)),
      'cycles': _linkCycles,
      'timeouts': _linkTimeouts,
      'slowestMs': _linkSlowestMs,
      if (voltage != null) 'volt': voltage,
    });
    _linkCycles = _linkTimeouts = _linkSlowestMs = 0;
  }

  // ── adapter benchmark (PROD-040.47) ──
  bool benchmarking = false;
  bool _benchCancel = false;

  /// "benchmark stopped", "Stop recording first" … for the UI.
  String? benchmarkNote;

  /// Benchmarks are kept per adapter (never per VIN).
  String get currentAdapterKey => adapterKey(
        name: adapterName,
        kind: transportKind?.name ?? '',
        version: _dongleClient != null ? 'native' : info?.version ?? '',
      );

  /// Hold live data and measure how fast this adapter reads 1, 4, 16 …
  /// sensors. Read-only (Mode 01). Null when it can't run or was stopped.
  Future<BenchResult?> runBench({required List<int> counts, required Duration perStep, required bool quick}) async {
    if (logging) {
      benchmarkNote = 'Stop recording first';
      notifyListeners();
      return null;
    }
    final elm = _client;
    final dongle = _dongleClient;
    if (benchmarking || (elm == null && dongle == null) || state != ConnState.connected || terminalBus) {
      benchmarkNote = 'Connect to the car first';
      notifyListeners();
      return null;
    }
    final gen = _gen;
    final sup = supported;
    final order = [...fastPids.where(sup.contains), ...sup.where((p) => !fastPids.contains(p)).toList()..sort()];
    final pids = [for (final id in order) ?pidById[id]];
    final key = currentAdapterKey;
    final car = () {
      final info = decodeVin(vin ?? '');
      return [
        if (info.manufacturer.isNotEmpty && info.manufacturer != 'Unknown') info.manufacturer,
        if (info.modelYear != null) '${info.modelYear}',
      ].join(' ');
    }();
    bool stopped() => _benchCancel || gen != _gen || !_pollLinkUp;
    benchmarking = true;
    _benchCancel = false;
    benchmarkNote = null;
    notifyListeners();
    BenchResult? r;
    try {
      r = await _held(() => runBenchmark(
            read: (ps) {
              if (stopped()) throw const _BenchStopped();
              return dongle != null ? dongle.readPids(ps) : elm!.readPids(ps);
            },
            supportedFast: pids,
            counts: counts,
            perStep: perStep,
            adapterKey: key,
            car: car,
            quick: quick,
            demo: isDemo,
            cancelled: stopped,
          ));
    } catch (e) {
      r = null;
      if (!stopped()) _conn.warning('benchmark failed: $e');
    } finally {
      benchmarking = false;
      _benchCancel = false;
    }
    benchmarkNote = r == null ? 'benchmark stopped' : null;
    if (r != null) _conn.info('benchmark: ${r.line}');
    notifyListeners();
    return r;
  }

  // ── forgotten-recording guard ──
  // A recording left running (Warwick, 2026-12-01: "was definitely NOT meant
  // to be left on all night") stops on its own once the drive is over.

  /// Settings → Behaviour → *Stop recording when the engine is off*.
  bool autoStopRecording = true;

  /// How long the car must stay quiet: engine off and not moving, or the car
  /// or adapter not answering.
  Duration autoStopQuiet = const Duration(minutes: 5);

  /// The demo car's engine never stops: its recordings stop after this long
  /// with Revline off screen.
  Duration demoOffScreenStop = const Duration(minutes: 10);

  Duration autoStopCheckEvery = const Duration(seconds: 10);

  /// Settings → Recording → Stop after (null = off). Checked with the guard.
  Duration? stopAfter;

  /// Read fresh codes, freeze frame and readiness when a recording starts.
  bool readAtStart = false;

  /// Start recording when the car moves; [onAutoStart] does the starting.
  bool startWhenMoving = false;
  Future<void> Function()? onAutoStart;

  /// After a stop, the car must be still this long before moving starts
  /// another recording (so stopping mid-drive doesn't restart at once).
  Duration stillToRearm = const Duration(seconds: 30);
  bool _armed = true;
  DateTime? _stillSince;

  /// Markers dropped in this recording.
  int markerCount = 0;

  /// A numbered marker ("marker 3") in the drive and CSV, now.
  void addMarker() {
    if (!logging) return;
    markerCount++;
    _writeLogRow(event: 'marker $markerCount');
    _rec.info('marker $markerCount');
    notifyListeners();
  }

  /// Called with each speed reading: start a recording when the car moves.
  void checkAutoStart({required double? speed}) {
    final now = DateTime.now();
    final moving = speed != null && speed > 0.5;
    if (logging || _starting) {
      _armed = false;
      _stillSince = null;
      return;
    }
    if (!moving) {
      final since = _stillSince ??= now;
      if (!_armed && now.difference(since) >= stillToRearm) _armed = true;
      return;
    }
    _stillSince = null;
    if (!startWhenMoving || !_armed || onAutoStart == null || benchmarking || state != ConnState.connected) return;
    _armed = false;
    _rec.info('starting: the car moved');
    unawaited(onAutoStart!());
  }

  Timer? _guard;
  DateTime? _quietSince;
  bool _onScreen = true;
  DateTime? _offScreenSince;

  /// Why the last recording stopped on its own, until the UI takes it.
  String? autoStopNote;

  /// Hands [autoStopNote] to the UI once.
  String? takeAutoStopNote() {
    final n = autoStopNote;
    autoStopNote = null;
    return n;
  }

  /// Revline came on screen or went off it (app lifecycle).
  void setOnScreen(bool on) {
    if (on == _onScreen) return;
    _onScreen = on;
    _offScreenSince = on ? null : DateTime.now();
  }

  /// Why the car counts as quiet right now, or null while it's in use.
  String? get _quietReason {
    if (state == ConnState.reconnecting) return 'the adapter link was lost';
    if (state == ConnState.waitingForCar) return 'the car stopped answering';
    if (state != ConnState.connected) return null;
    final speed = values[0x0D];
    if (speed != null && speed > 0.5) return null;
    final rpm = values[0x0C];
    if (rpm != null) return rpm < 50 ? 'the engine was off' : null;
    // No rpm on this car: a charging alternator means the engine runs.
    final v = voltage;
    return v != null && v < 13.2 ? 'the engine was off (battery ${v.toStringAsFixed(1)} V)' : null;
  }

  void _checkGuard() {
    final limit = stopAfter;
    final started = logStarted;
    if (logging && limit != null && started != null && DateTime.now().difference(started) >= limit) {
      unawaited(_autoStop('Stop after is set to ${_span(limit)}', 'time'));
      return;
    }
    if (!logging || !autoStopRecording) {
      _quietSince = null;
      return;
    }
    final now = DateTime.now();
    if (_lastKind == TransportKind.demo) {
      final off = _offScreenSince;
      if (!_onScreen && off != null && now.difference(off) >= demoOffScreenStop) {
        unawaited(_autoStop('demo car, Revline off screen for ${_span(demoOffScreenStop)}', 'demo off screen'));
      }
      return;
    }
    final why = _quietReason;
    if (why == null) {
      _quietSince = null;
      return;
    }
    final since = _quietSince ??= now;
    if (now.difference(since) >= autoStopQuiet) {
      unawaited(_autoStop('$why for ${_span(autoStopQuiet)}', 'car quiet'));
    }
  }

  static String _span(Duration d) => d.inMinutes >= 1 ? '${d.inMinutes} min' : '${d.inSeconds} s';

  Future<void> _autoStop(String why, String marker) async {
    if (!logging) return;
    _guard?.cancel();
    _guard = null;
    _rec.info('stopped automatically: $why');
    _event('recording stopped automatically: $why');
    _writeLogRow(event: 'auto stop: $marker');
    await stopLog();
    autoStopNote = 'Recording stopped on its own: $why.';
    notifyListeners();
  }

  /// Stop recording; returns the CSV path ([sessionPath] has the drive file).
  Future<String?> stopLog() async {
    // Nothing recording (a second Stop): keep what the last drive was, so
    // sharing it still warns when it holds System data.
    if (_log == null && _session == null) return logPath;
    _guard?.cancel();
    _guard = null;
    _quietSince = null;
    final sink = _log;
    final t = _logSeconds;
    if (sink != null) {
      _rec.info('stop: $_rows rows in ${t.toStringAsFixed(1)} s');
      _event('recording stopped: $_rows rows in ${t.toStringAsFixed(1)} s');
    }
    final summary = _quality?.summary([for (final p in _logPids) p.pid.toRadixString(16).padLeft(2, '0').toUpperCase()]);
    lastSummary = summary;
    _quality = null;
    _log = null;
    _logPids = [];
    final path = await sink?.close();
    _session?.end(t, summary);
    lastWasSystem = _system;
    _system = false;
    _session = null;
    final ss = _sessionSink;
    _sessionSink = null;
    try {
      await ss?.close();
    } catch (_) {}
    if (!_disposed) notifyListeners();
    return path ?? logPath;
  }

  @override
  void dispose() {
    // Socket and recording cleanup may finish after the notifier is disposed.
    _disposed = true;
    unawaited(disconnect());
    super.dispose();
  }
}

/// Stable key of a pack live row: its id, else module + DID + name.
String packLiveKey(BrandLivePid p) => p.id ?? '${p.tx ?? 0}:${p.did}:${p.name}';

class _BenchStopped implements Exception {
  const _BenchStopped();
}
