import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/drives/drive_io.dart' show isDesktopPlatform, revealInFolder;
import '../../../data/services/log/debug_log.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../storage/deliver.dart' show formatBytes;
import 'debug_export_sheet.dart';
import 'log_file_view.dart';
import 'log_live_view.dart';

/// Opens Settings → Debug log.
Future<void> openDebugLog(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(settings: const RouteSettings(name: 'Debug log'), builder: (_) => const DebugLogView()),
);

/// The provided [DebugLog], else the app's one.
DebugLog debugLogOf(BuildContext context) => Provider.of<DebugLog?>(context, listen: false) ?? DebugLog.instance;

/// Settings → Debug log: level and size limit, the live view, the files on
/// disk, export (with or without personal details) and clear.
class DebugLogView extends StatelessWidget {
  const DebugLogView({super.key});

  @override
  Widget build(BuildContext context) {
    final log = debugLogOf(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Debug log'),
          actions: [
            TextButton.icon(
              key: const ValueKey('debug:export'),
              onPressed: () => showDebugExport(context, log),
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('Export…'),
            ),
            const SizedBox(width: 8),
          ],
          bottom: const TabBar(tabs: [
            Tab(key: ValueKey('debug:tab:settings'), text: 'Settings'),
            Tab(key: ValueKey('debug:tab:live'), text: 'Live'),
            Tab(key: ValueKey('debug:tab:files'), text: 'Files'),
          ]),
        ),
        body: TabBarView(children: [
          _SettingsTab(log: log),
          LogLiveView(log: log),
          LogFilesTab(log: log),
        ]),
      ),
    );
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab({required this.log});
  final DebugLog log;

  static const _blurbs = {
    DebugLevel.basic: 'Connections, results, warnings and errors. Small files.',
    DebugLevel.detailed: 'Plus each step with timings, polling rates and settings changes.',
    DebugLevel.verbose: 'Plus every adapter message and raw bytes. Big files; use it when asked.',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final path = log.currentPath;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              if (log.writeError != null) ...[
                RevCard(
                  key: const ValueKey('debug:writeError'),
                  highlight: t.danger,
                  child: Text(
                    "Can't write the debug log file (${log.writeError}). New lines are kept in memory and show under Live.",
                    style: TextStyle(color: t.text, height: 1.4),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (log.previousRunClean == false) ...[
                RevCard(
                  key: const ValueKey('debug:endedEarly'),
                  highlight: t.warn,
                  child: Text(
                    'The last run ended without closing (a crash, or the system closed the app). '
                    'Its log is under Files, marked “ended early”.',
                    style: TextStyle(color: t.text, height: 1.4),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SectionLabel('Level'),
              RevCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: RadioGroup<DebugLevel>(
                  groupValue: s.debugLevel,
                  onChanged: (l) {
                    if (l != null) s.setDebugLevel(l);
                  },
                  child: Column(children: [
                    for (final l in DebugLevel.values)
                      RadioListTile<DebugLevel>(
                        key: ValueKey('debug:level:${l.name}'),
                        value: l,
                        title: Text(l.label, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                        subtitle: Text(_blurbs[l]!, style: TextStyle(color: t.muted)),
                      ),
                  ]),
                ),
              ),
              const SectionLabel('Size limit'),
              RevCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SegmentedButton<int>(
                    key: const ValueKey('debug:cap'),
                    segments: [
                      for (final mb in SettingsRepository.debugCapChoicesMb)
                        ButtonSegment(value: mb, label: Text('$mb MB')),
                    ],
                    selected: {s.debugCapMb},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => s.setDebugCapMb(v.first),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Older logs are deleted past this. The run being written and the one before it are always kept. '
                    'A new file starts each launch and every 20 MB.',
                    style: TextStyle(color: t.muted, height: 1.4),
                  ),
                ]),
              ),
              const SectionLabel('This run'),
              RevCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    path == null ? 'Not writing to a file yet — lines are kept in memory.' : 'Writing to',
                    style: TextStyle(color: t.muted),
                  ),
                  if (path != null) ...[
                    const SizedBox(height: 4),
                    SelectableText(path, style: TextStyle(color: t.text, height: 1.35)),
                  ],
                  if (path != null && isDesktopPlatform) ...[
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: () => revealInFolder(path),
                      icon: const Icon(Icons.folder_open_outlined, size: 18),
                      label: const Text('Show in folder'),
                    ),
                  ],
                ]),
              ),
              const SectionLabel('Share'),
              RevCard(
                child: Row(children: [
                  Expanded(
                    child: Text(
                      'Export makes a zip you can send. You choose whether to hide your VIN, adapter IDs, '
                      'network addresses and folder paths.',
                      style: TextStyle(color: t.muted, height: 1.4),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonal(
                    onPressed: () => showDebugExport(context, log),
                    child: const Text('Export…'),
                  ),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// The `revline-*.log` files, newest first, with *current* and *ended early*
/// badges; tap one to read it. *Clear old logs* keeps the current file.
class LogFilesTab extends StatefulWidget {
  const LogFilesTab({super.key, required this.log});
  final DebugLog log;

  @override
  State<LogFilesTab> createState() => _LogFilesTabState();
}

class _LogFilesTabState extends State<LogFilesTab> {
  late Future<List<LogFileInfo>> _files = widget.log.files();

  void _reload() {
    final next = widget.log.files();
    setState(() {
      _files = next;
    });
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear old logs?'),
        content: const Text('Deletes every debug log file except the one being written now.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('debug:clear:confirm'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.log.clear();
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return FutureBuilder<List<LogFileInfo>>(
      future: _files,
      builder: (context, snap) {
        final files = snap.data;
        final total = files?.fold<int>(0, (a, f) => a + f.bytes) ?? 0;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              SectionLabel(
                files == null ? 'Files' : 'Files · ${files.length} · ${formatBytes(total)}',
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (isDesktopPlatform && files != null && files.isNotEmpty)
                    IconButton(
                      tooltip: 'Show folder',
                      onPressed: () => revealInFolder(files.first.path),
                      icon: const Icon(Icons.folder_open_outlined, size: 20),
                    ),
                  IconButton(tooltip: 'Refresh', onPressed: _reload, icon: const Icon(Icons.refresh_rounded, size: 20)),
                ]),
              ),
              if (files == null)
                const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
              else if (files.isEmpty)
                RevCard(child: Text('No log files yet.', style: TextStyle(color: t.muted)))
              else
                RevCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    for (final f in files)
                      ListTile(
                        key: ValueKey('debug:file:${f.name}'),
                        dense: true,
                        title: Text(f.name, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                        subtitle: Text('${_when(f.modified)} · ${formatBytes(f.bytes)}', style: TextStyle(color: t.muted)),
                        trailing: f.current
                            ? Pill(label: 'current', color: t.accent)
                            : !f.closedCleanly
                            ? Pill(label: 'ended early', color: t.warn)
                            : null,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          settings: const RouteSettings(name: 'Log file'),
                          builder: (_) => LogFileView(path: f.path),
                        )),
                      ),
                  ]),
                ),
              const SizedBox(height: 12),
              Row(children: [
                OutlinedButton.icon(
                  key: const ValueKey('debug:clear'),
                  onPressed: files == null || files.where((f) => !f.current).isEmpty ? null : _clear,
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Clear old logs'),
                ),
              ]),
            ]),
          ),
        );
      },
    );
  }

  static String _when(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}
