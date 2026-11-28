import 'package:obd_core/obd_core.dart';
import 'package:revline/data/services/export/exporter_types.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Web preview: there is no folder to write a zip to.
class Exporter {
  Exporter({
    required DataFolder folder,
    required DebugLog log,
    required this._prefs,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const keepZips = keepExportZips;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  Future<ExportResult> exportDebugLogs(
    List<String> logPaths,
    Set<RedactKind> redact, {
    ExportCancel? cancel,
    void Function(double)? progress,
  }) => throw UnsupportedError('Export needs a device build');

  Future<ExportResult> exportAll({
    required Set<DataKind> include,
    ExportCancel? cancel,
    void Function(double)? progress,
  }) => throw UnsupportedError('Export needs a device build');

  Map<String, Object?> backupJson() => backupJsonFor(_prefs, _now());

  Future<void> prune() async {}
}
