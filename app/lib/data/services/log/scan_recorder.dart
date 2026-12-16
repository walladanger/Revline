import 'dart:async';

import 'package:obd_core/obd_core.dart';

import '../../../version.dart';
import '../../repositories/vehicle_repository.dart';
import 'capture_file.dart';
import 'debug_log.dart';
import 'log_store.dart';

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

  /// Platform-native join (the debug log's rule): `/` would not match the
  /// paths `listSync` reports on Windows.
  static String _join(String dir, String name) => dir.endsWith(logPathSeparator)
      ? '$dir$name'
      : '$dir$logPathSeparator$name';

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

  /// Runs the scan and writes the capture. Needs a connected car on CAN and
  /// no other module scan running. A capture that can't be written is
  /// reported in [ScanCapture.error]; the log level and [running] are always
  /// put back.
  Future<ScanCapture> run() async {
    if (_running || vehicle.scanningModules) throw StateError('A module scan is already running');
    if (!vehicle.isConnected) throw StateError('Connect to the car first');
    if (!(vehicle.info?.protocol.isCan ?? false)) {
      throw StateError('The module scan needs a CAN car (this one isn\'t on CAN)');
    }
    _running = true;
    final started = _now();
    final lines = <String>[];
    StreamSubscription<LogRecord>? sub;
    final before = debug.level;
    String? path;
    String? writeError;
    try {
      path = _join(await dir(), fileName(started));
      sub = Logger.root.onRecord.listen((r) {
        try {
          lines.add(RevLog.format(r));
        } catch (_) {
          lines.add('(a log record could not be formatted)');
        }
      });
      if (before != DebugLevel.verbose) debug.setLevel(DebugLevel.verbose);
      final sw = Stopwatch()..start();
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
      final secs = sw.elapsedMilliseconds / 1000;
      _log.info('TP2.0 scan & record: ${vehicle.scanError ?? 'done'} · $found of ${res.length} answered · '
          'TP2.0 $tp20Found of $tp20Tried · ${secs.toStringAsFixed(1)} s');
      final done = await _finish(sub, path, lines, before);
      sub = null;
      writeError = done;
      return ScanCapture(
        path: path,
        found: found,
        total: res.length,
        tp20Found: tp20Found,
        tp20Tried: tp20Tried,
        seconds: secs,
        error: [?vehicle.scanError, if (writeError != null) 'Capture not saved: $writeError'].join(' · ').ifEmptyNull,
      );
    } finally {
      // Failure paths: put everything back; keep what was captured.
      if (sub != null) await _finish(sub, path, lines, before);
      if (debug.level != before && before != DebugLevel.verbose) debug.setLevel(before);
      _running = false;
    }
  }

  /// Captures kept in the debug folder (they sit outside the debug log's
  /// size cap and Clear); older ones are deleted after each run.
  static const keep = 20;

  Future<void> _prune(String justWritten) async {
    try {
      // Both separators: the capture path is platform-native (see [_join]).
      final dirPath = justWritten.substring(0, justWritten.lastIndexOf(RegExp(r'[\\/]')));
      final files = await listCaptureFiles(dirPath);
      for (final f in files.skip(keep)) {
        if (f.path != justWritten) await deleteCaptureFile(f.path);
      }
    } catch (e) {
      _log.fine('TP2.0 scan & record: pruning old captures failed: $e');
    }
  }

  /// Restores the level, stops listening and writes the capture; returns the
  /// write error, if any.
  Future<String?> _finish(StreamSubscription<LogRecord> sub, String? path, List<String> lines, DebugLevel before) async {
    if (before != DebugLevel.verbose) debug.setLevel(before);
    // Let the last records reach the listener before it goes.
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    if (path == null) return 'no folder';
    try {
      await writeCaptureFile(path, '${lines.join('\n')}\n');
      await _prune(path);
      return null;
    } catch (e) {
      _log.warning('TP2.0 scan & record: capture not saved to $path', e);
      return '$e';
    }
  }
}

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}
