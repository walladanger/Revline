import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/export/exporter.dart';
import '../../../data/services/log/debug_log.dart';
import '../../core/tokens.dart';
import '../storage/deliver.dart';

/// Lists the log files, then opens the export sheet over [context].
Future<void> showDebugExport(BuildContext context, DebugLog log) async {
  final files = await log.files();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DebugExportSheet(files: files),
  );
}

/// Which log files go into the zip (the current and previous runs are ticked
/// to start with) and whether personal details are hidden: one switch, plus
/// a tick per kind (VIN, adapter IDs, network, folder paths). Both are
/// remembered. The Link pairing code is always removed.
class DebugExportSheet extends StatefulWidget {
  const DebugExportSheet({super.key, required this.files});
  final List<LogFileInfo> files;

  /// The runs ticked at first: the current run and the one before it.
  static Set<String> defaultPaths(List<LogFileInfo> files) {
    final runs = <String>[];
    for (final f in files) {
      if (!runs.contains(f.run)) runs.add(f.run);
    }
    final current = files.where((f) => f.current).map((f) => f.run).firstOrNull;
    final keep = <String>{};
    if (current != null) {
      keep.add(current);
      final i = runs.indexOf(current);
      if (i + 1 < runs.length) keep.add(runs[i + 1]); // newest first
    } else {
      keep.addAll(runs.take(2));
    }
    return {for (final f in files) if (keep.contains(f.run)) f.path};
  }

  @override
  State<DebugExportSheet> createState() => _DebugExportSheetState();
}

class _DebugExportSheetState extends State<DebugExportSheet> {
  late final Set<String> _paths = DebugExportSheet.defaultPaths(widget.files);
  late bool _hide;
  late Set<RedactKind> _kinds;
  ExportCancel? _cancel;
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsRepository>();
    _hide = s.redactExports;
    _kinds = {...s.redactKinds};
  }

  Future<void> _run() async {
    final exporter = context.read<Exporter>();
    final settings = context.read<SettingsRepository>();
    settings.setRedaction(_hide, _kinds);
    final cancel = _cancel = ExportCancel();
    setState(() {
      _progress = 0;
      _error = null;
    });
    // Oldest first, so the zip reads in order.
    final paths = [for (final f in widget.files.reversed) if (_paths.contains(f.path)) f.path];
    try {
      final r = await exporter.exportDebugLogs(
        paths,
        _hide ? {..._kinds} : const {},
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
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Export debug logs', style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('A zip to send to whoever is helping you.', style: TextStyle(color: t.muted)),
            const SizedBox(height: 8),
            if (widget.files.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('No log files yet.', style: TextStyle(color: t.muted)),
              ),
            for (final f in widget.files)
              CheckboxListTile(
                key: ValueKey('export:file:${f.name}'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _paths.contains(f.path),
                onChanged: running ? null : (v) => setState(() => v == true ? _paths.add(f.path) : _paths.remove(f.path)),
                title: Text(f.name),
                subtitle: Text(
                  [
                    formatBytes(f.bytes),
                    if (f.current) 'current',
                    if (!f.closedCleanly && !f.current) 'ended early',
                  ].join(' · '),
                ),
              ),
            const Divider(height: 20),
            SwitchListTile(
              key: const ValueKey('export:hide'),
              contentPadding: EdgeInsets.zero,
              value: _hide,
              onChanged: running ? null : (v) => setState(() => _hide = v),
              title: const Text('Hide personal details'),
              subtitle: Text(_hide
                  ? 'Ticked items are replaced with tokens like <VIN-1>.'
                  : 'Off: the logs go out as written, with your VIN, adapter IDs, network addresses and paths.'),
            ),
            for (final k in RedactKind.values)
              CheckboxListTile(
                key: ValueKey('export:kind:${k.name}'),
                contentPadding: const EdgeInsets.only(left: 16),
                dense: true,
                value: _hide && _kinds.contains(k),
                onChanged: running || !_hide
                    ? null
                    : (v) => setState(() => v == true ? _kinds.add(k) : _kinds.remove(k)),
                title: Text(k.label),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('The Link pairing code is always removed.', style: TextStyle(color: t.muted, fontSize: 12.5)),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: t.danger)),
            ],
            if (running) ...[
              const SizedBox(height: 10),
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
                key: const ValueKey('export:go'),
                onPressed: running || _paths.isEmpty ? null : _run,
                child: const Text('Export'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
