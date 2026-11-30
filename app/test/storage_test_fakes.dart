import 'package:obd_core/obd_core.dart';
import 'package:revline/data/services/export/exporter.dart';
import 'package:revline/data/services/log/debug_log.dart';
import 'package:revline/data/services/storage/data_folder.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A [DataFolder] that touches no disk: fixed choices, records changes.
class FakeFolder extends DataFolder {
  FakeFolder(super.prefs, {List<FolderChoice>? choices, bool chosen = false, this.fallback})
    : _list = choices ?? const [],
      _chosen = chosen; // ignore: prefer_initializing_formals

  final List<FolderChoice> _list;
  String _root = '/home/u/Documents/Revline';
  bool _chosen;
  final String? fallback;
  String? chosenRoot;
  (String, bool)? changed;
  Set<String>? skipped;

  @override
  String get root => _root;
  @override
  bool get chosen => _chosen;
  @override
  String? get fallbackReason => fallback;
  @override
  Future<List<FolderChoice>> choices() async => _list;
  @override
  Future<String> ensure(DataKind k) async => dir(k);

  @override
  Future<void> choose(String root) async {
    chosenRoot = _root = root;
    _chosen = true;
    notifyListeners();
  }

  @override
  Future<MigrationReport> changeRoot(
    String newRoot, {
    required bool moveFiles,
    Set<String> skip = const {},
    void Function(int done, int total)? onProgress,
  }) async {
    changed = (newRoot, moveFiles);
    skipped = skip;
    onProgress?.call(1, 1);
    _root = newRoot;
    notifyListeners();
    return MigrationReport(moved: moveFiles ? 3 : 0);
  }

  @override
  Future<Map<DataKind, (int, int)>> usage() async => {
    for (final k in DataKind.values) k: ((k.index + 1) << 20, k.index + 1),
  };

  @override
  Future<int?> freeBytes() async => 40 << 30;
}

/// An [Exporter] that records what it was asked for.
class FakeExporter extends Exporter {
  FakeExporter(DataFolder folder, DebugLog log, SharedPreferences prefs)
    : super(folder: folder, log: log, prefs: prefs);

  Set<DataKind>? allInclude;
  List<String>? debugPaths;
  Set<RedactKind>? debugRedact;

  static const _result = ExportResult(path: '/tmp/revline-test.zip', bytes: 2048, files: 3);

  @override
  Future<ExportResult> exportAll({
    required Set<DataKind> include,
    ExportCancel? cancel,
    void Function(double)? progress,
  }) async {
    allInclude = include;
    return _result;
  }

  @override
  Future<ExportResult> exportDebugLogs(
    List<String> logPaths,
    Set<RedactKind> redact, {
    ExportCancel? cancel,
    void Function(double)? progress,
  }) async {
    debugPaths = logPaths;
    debugRedact = redact;
    return _result;
  }
}

/// A [DebugLog] with fixed files and ring; records [clear].
class FakeLog extends DebugLog {
  FakeLog({this.fileList = const [], this.lines = const [], this.path});

  List<LogFileInfo> fileList;
  List<LogLine> lines;
  final String? path;
  int clears = 0;

  @override
  List<LogLine> get recent => lines;
  @override
  String? get currentPath => path;
  @override
  Future<List<LogFileInfo>> files() async => fileList;
  @override
  Future<void> clear() async {
    clears++;
    fileList = [for (final f in fileList) if (f.current) f];
  }
  @override
  Future<void> moveTo(String newDebugDir) async {}
}
