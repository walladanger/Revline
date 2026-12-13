import 'dart:async';

import 'package:obd_core/obd_core.dart';

import '../../../version.dart';
import '../../repositories/vehicle_repository.dart';
import 'capture_file.dart';
import 'debug_log.dart';

/// What one scan-and-record run produced.
class ScanCapture {
  const ScanCapture({
    required this.path,
    required this.found,
    required this.total,
    required this.tp20Found,
    required this.tp20Tried,
    required this.seconds,
    this.error,
  });

  final String path;
  final int found, total, tp20Found, tp20Tried;
  final double seconds;

  /// The scan's own failure (the capture file is still written).
  final String? error;
}

/// Settings → Debugging & logging → *TP2.0 scan & record* (PROD-040.18):
/// one read-only module scan (UDS, then VW TP2.0) with the debug log on
/// Verbose for the run, every log record of the run (each adapter command
/// and reply, TP2.0 channel steps, module results) written to its own
/// `tp20-scan-*.log` in the debug folder, then the log level put back.
///
/// The file uses the debug log's line format, so an export runs it through
/// the same redaction (a VIN split over frames included).
class ScanRecorder {
  ScanRecorder({required this.vehicle, required this.debug, required this.dir, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final VehicleRepository vehicle;
  final DebugLog debug;

  /// The debug folder (created if missing).
  final Future<String> Function() dir;
  final DateTime Function() _now;

  static final _log = RevLog.of('modules');
  bool _running = false;
  bool get running => _running;

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String fileName(DateTime t) =>
      'tp20-scan-${t.year}${_two(t.month)}${_two(t.day)}-${_two(t.hour)}${_two(t.minute)}${_two(t.second)}.log';

  /// One line per module for the capture and the log.
  static String resultLine(ModuleResult r) {
    final m = r.module;
    final b = StringBuffer('${m.address} ${m.name}: ');
    if (!r.present) {
      b.write('no answer');
    } else {
      b.write('found over ${r.transport}');
    }
    final tp = r.tp20;
    if (tp != null) b.write(' · TP2.0 0x${tp.logicalHex}');
    if (r.channel != null) b.write(' · ${r.channel}');
    if (r.partNumber != null) b.write(' · part ${r.partNumber}');
    if (r.present) {
      b.write(r.dtcs.isEmpty ? ' · no faults' : ' · faults ${r.dtcs.map((d) => d.code).join(', ')}');
    }
    if (r.note != null) b.write(' · ${r.note}');
    return b.toString();
  }

  /// Runs the scan and writes the capture. Needs a connected car.
  Future<ScanCapture> run() async {
    if (_running) throw StateError('A scan is already running');
    if (!vehicle.isConnected) throw StateError('Connect to the car first');
    _running = true;
    final started = _now();
    final path = '${await dir()}/${fileName(started)}';
    final lines = <String>[];
    final sub = Logger.root.onRecord.listen((r) => lines.add(RevLog.format(r)));
    final before = debug.level;
    if (before != DebugLevel.verbose) debug.setLevel(DebugLevel.verbose);
    final sw = Stopwatch()..start();
    try {
      _log.info('TP2.0 scan & record: start (Revline $appVersion, debug log was ${before.label}) → ${fileName(started)}');
      _log.info('diagnostics before the scan:\n${vehicle.diagnosticsReport().trimRight()}');
      await vehicle.scanModules();
      final res = vehicle.moduleScan ?? const <ModuleResult>[];
      for (final r in res) {
        _log.info('result ${resultLine(r)}');
      }
      final found = res.where((r) => r.present).length;
      final tp20Tried = res.where((r) => r.tp20 != null).length;
      final tp20Found = res.where((r) => r.present && r.transport == 'TP2.0').length;
      final error = vehicle.scanError;
      final secs = sw.elapsedMilliseconds / 1000;
      _log.info('TP2.0 scan & record: ${error ?? 'done'} · $found of ${res.length} answered · '
          'TP2.0 $tp20Found of $tp20Tried · ${secs.toStringAsFixed(1)} s');
      return ScanCapture(
        path: path,
        found: found,
        total: res.length,
        tp20Found: tp20Found,
        tp20Tried: tp20Tried,
        seconds: secs,
        error: error,
      );
    } finally {
      if (before != DebugLevel.verbose) debug.setLevel(before);
      // Let the last records reach the listener before it goes.
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      await writeCaptureFile(path, '${lines.join('\n')}\n');
      _running = false;
    }
  }
}
