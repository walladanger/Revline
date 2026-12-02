import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/services/drives/drive_io.dart' show isDesktopPlatform, openFolder;
import '../../../data/services/export/exporter.dart';
import '../../../data/services/log/debug_log.dart';
import '../../../data/services/storage/data_folder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'deliver.dart';
import 'folder_choices.dart';

/// Opens Settings → Storage.
Future<void> openStorage(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(settings: const RouteSettings(name: 'Storage'), builder: (_) => const StorageView()),
);

extension DataKindText on DataKind {
  String get title => switch (this) {
    DataKind.drives => 'Drives',
    DataKind.csv => 'CSV logs',
    DataKind.debug => 'Debug logs',
    DataKind.exports => 'Exports',
    DataKind.packs => 'Data packs',
    DataKind.terminal => 'Terminal transcripts',
  };

  String get blurb => switch (this) {
    DataKind.drives => 'Recorded drives (.revline)',
    DataKind.csv => 'Sensor logs for spreadsheets',
    DataKind.debug => 'What the app did, for fault finding',
    DataKind.exports => 'Zips made by Export',
    DataKind.packs => 'Installed make-specific packs',
    DataKind.terminal => 'Raw ELM327 capture sessions',
  };
}

/// Switches the data folder to [target], moving the files with [move]: a
/// progress dialog while it runs, the open debug log follows, and a snack bar
/// says how it went. Used by Settings → Storage and the own-folder notice.
Future<MigrationReport> moveDataFolder(BuildContext context, String target, {required bool move}) async {
  final folder = context.read<DataFolder>();
  final debug = context.read<DebugLog>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = ValueNotifier<(int, int)>((0, 0));
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProgressDialog(title: move ? 'Moving files…' : 'Switching folder…', progress: progress),
  ));
  final current = debug.currentPath;
  final report = await folder.changeRoot(
    target,
    moveFiles: move,
    skip: {?current},
    onProgress: (done, total) => progress.value = (done, total),
  );
  if (report.failed.isEmpty) await debug.moveTo(folder.dir(DataKind.debug));
  navigator.pop();
  progress.dispose();
  RevLog.of('storage').info('change folder: $report');
  messenger?.showSnackBar(SnackBar(
    duration: const Duration(seconds: 6),
    content: Text(report.failed.isEmpty
        ? (move ? 'Folder changed: ${report.moved} files moved.' : 'Folder changed. Your old files stayed where they were.')
        : "Folder not changed: couldn't use ${report.failed.first}."),
  ));
  return report;
}

/// Settings → Storage: where the Revline folder is, what's in it, moving it,
/// and a full backup zip. Reads [DataFolder], [Exporter] and [DebugLog].
class StorageView extends StatefulWidget {
  const StorageView({super.key});

  @override
  State<StorageView> createState() => _StorageViewState();
}

class _StorageViewState extends State<StorageView> {
  late DataFolder _folder;
  Future<Map<DataKind, (int, int)>>? _usage;
  Future<int?>? _free;
  String? _root;

  void _refresh() {
    _root = _folder.root;
    _usage = _folder.usage();
    _free = _folder.freeBytes();
  }

  Future<void> _changeFolder() async {
    final target = await showDialog<String>(context: context, builder: (_) => _PickFolderDialog(folder: _folder));
    if (target == null || !mounted) return;
    if (target == _folder.root) return;
    final move = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Move your files?'),
        content: Text(
          'New folder: $target\n\n'
          'Move files copies drives, CSV logs, debug logs, exports and packs there, checks each copy, '
          'then removes the originals. Start empty leaves them where they are.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(
            key: const ValueKey('storage:startEmpty'),
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Start empty'),
          ),
          FilledButton(
            key: const ValueKey('storage:move'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Move files'),
          ),
        ],
      ),
    );
    if (move == null || !mounted) return;
    await moveDataFolder(context, target, move: move);
    if (mounted) setState(_refresh);
  }

  Future<void> _exportAll() async {
    final usage = await (_usage ?? _folder.usage());
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ExportAllSheet(usage: usage),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final f = _folder = context.watch<DataFolder>();
    if (_root != f.root) _refresh(); // first build, or moved
    return Scaffold(
      appBar: AppBar(title: const Text('Storage')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        if (f.fallbackReason != null) ...[
          RevCard(
            key: const ValueKey('storage:fallback'),
            highlight: t.warn,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.warning_amber_rounded, color: t.warn),
              const SizedBox(width: 12),
              Expanded(child: Text(f.fallbackReason!, style: TextStyle(color: t.text, height: 1.4))),
            ]),
          ),
          const SizedBox(height: 4),
        ],
        const SectionLabel('Revline folder'),
        RevCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(f.root, style: TextStyle(color: t.text, fontSize: 14, height: 1.35)),
            const SizedBox(height: 6),
            FutureBuilder<int?>(
              future: _free,
              builder: (_, s) => Text(
                s.data == null ? ' ' : '${formatBytes(s.data!)} free on this drive',
                style: TextStyle(color: t.muted, fontSize: 12.5),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: f.root));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Path copied')));
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy path'),
              ),
              if (isDesktopPlatform)
                TextButton.icon(
                  onPressed: () => openFolder(f.root),
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: const Text('Show folder'),
                ),
              TextButton.icon(
                key: const ValueKey('storage:change'),
                onPressed: _changeFolder,
                icon: const Icon(Icons.drive_file_move_outline, size: 18),
                label: const Text('Change folder…'),
              ),
            ]),
          ]),
        ),
        const SectionLabel('What’s in it'),
        FutureBuilder<Map<DataKind, (int, int)>>(
          future: _usage,
          builder: (_, s) => RevCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final k in DataKind.values)
                ListTile(
                  dense: true,
                  title: Text(k.title, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                  subtitle: Text(k.blurb, style: TextStyle(color: t.muted)),
                  trailing: Text(
                    s.data == null
                        ? '…'
                        : '${formatBytes(s.data![k]!.$1)} · ${s.data![k]!.$2} file${s.data![k]!.$2 == 1 ? '' : 's'}',
                    style: TextStyle(color: t.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
            ]),
          ),
        ),
        const SectionLabel('Backup'),
        RevCard(
          child: Row(children: [
            Expanded(
              child: Text(
                'One zip with your drives, CSV logs, debug logs, packs and settings. Not redacted — it’s for you.',
                style: TextStyle(color: t.muted, height: 1.4),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              key: const ValueKey('storage:exportAll'),
              onPressed: _exportAll,
              child: const Text('Export all data…'),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Picks the new Revline folder: the platform's choices plus, on desktop,
/// *Choose a folder…*. Pops the chosen root.
class _PickFolderDialog extends StatefulWidget {
  const _PickFolderDialog({required this.folder});
  final DataFolder folder;

  @override
  State<_PickFolderDialog> createState() => _PickFolderDialogState();
}

class _PickFolderDialogState extends State<_PickFolderDialog> {
  late final Future<List<FolderChoice>> _choices = widget.folder.choices();
  late String? _selected = widget.folder.root;

  Future<void> _pick() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Use this folder');
    if (dir == null || !mounted) return;
    setState(() => _selected = widget.folder.rootFor(dir));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change folder'),
    content: SizedBox(
      width: 520,
      child: FutureBuilder<List<FolderChoice>>(
        future: _choices,
        builder: (_, s) => s.data == null
            ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: FolderChoiceList(
                  choices: s.data!,
                  selected: _selected,
                  onSelect: (p) => setState(() => _selected = p),
                  onPick: _pick,
                ),
              ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        key: const ValueKey('storage:useFolder'),
        onPressed: _selected == null || _selected == widget.folder.root ? null : () => Navigator.pop(context, _selected),
        child: const Text('Use this folder'),
      ),
    ],
  );
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.progress});
  final String title;
  final ValueNotifier<(int, int)> progress;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      title: Text(title),
      content: ValueListenableBuilder<(int, int)>(
        valueListenable: progress,
        builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: v.$2 == 0 ? null : v.$1 / v.$2),
          const SizedBox(height: 10),
          Text(v.$2 == 0 ? ' ' : '${v.$1} of ${v.$2} files'),
        ]),
      ),
    ),
  );
}

/// *Export all data…*: ticks per folder with sizes, the not-redacted note,
/// progress with Cancel, then [deliverExport].
class ExportAllSheet extends StatefulWidget {
  const ExportAllSheet({super.key, required this.usage});
  final Map<DataKind, (int, int)> usage;

  @override
  State<ExportAllSheet> createState() => _ExportAllSheetState();
}

class _ExportAllSheetState extends State<ExportAllSheet> {
  static const _kinds = [DataKind.drives, DataKind.csv, DataKind.debug, DataKind.packs, DataKind.terminal];
  final Set<DataKind> _include = {..._kinds};
  ExportCancel? _cancel;
  double? _progress;
  String? _error;

  Future<void> _run() async {
    final exporter = context.read<Exporter>();
    final cancel = _cancel = ExportCancel();
    setState(() {
      _progress = 0;
      _error = null;
    });
    try {
      final r = await exporter.exportAll(
        include: {..._include},
        cancel: cancel,
        progress: (v) {
          if (mounted) setState(() => _progress = v);
        },
      );
      if (!mounted) return;
      final nav = Navigator.of(context);
      final ctx = nav.context;
      nav.pop();
      if (ctx.mounted) await deliverExport(ctx, r);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _cancel = null;
        _error = cancel.cancelled ? 'Cancelled.' : 'Export failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final running = _progress != null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Export all data', style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'A personal backup: the files as they are plus your settings. It is not redacted, so it holds '
            'your VIN, adapter IDs and folder paths. To send logs to someone, use Settings → Debug log → Export.',
            style: TextStyle(color: t.muted, height: 1.4),
          ),
          const SizedBox(height: 8),
          for (final k in _kinds)
            CheckboxListTile(
              key: ValueKey('exportAll:${k.name}'),
              contentPadding: EdgeInsets.zero,
              value: _include.contains(k),
              onChanged: running
                  ? null
                  : (v) => setState(() => v == true ? _include.add(k) : _include.remove(k)),
              title: Text(k.title),
              secondary: Text(
                formatBytes(widget.usage[k]?.$1 ?? 0),
                style: TextStyle(color: t.muted, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
          if (_error != null) Text(_error!, style: TextStyle(color: t.danger)),
          if (running) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _progress == 0 ? null : _progress),
          ],
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(
              onPressed: running ? () => _cancel?.cancelled = true : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('exportAll:go'),
              onPressed: running || _include.isEmpty ? null : _run,
              child: const Text('Export'),
            ),
          ]),
        ]),
      ),
    );
  }
}
