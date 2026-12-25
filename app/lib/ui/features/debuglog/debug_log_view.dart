import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/services/drives/drive_io.dart' show isDesktopPlatform, revealInFolder;
import '../../../data/services/log/debug_log.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../storage/deliver.dart' show formatBytes;
import '../logging/logging_view.dart';
import 'log_file_view.dart';

/// Opens Settings → Data logging & diagnostics on its Debug log tab.
Future<void> openDebugLog(BuildContext context) => openLoggingView(context, tab: 3);

/// The provided [DebugLog], else the app's one.
DebugLog debugLogOf(BuildContext context) => Provider.of<DebugLog?>(context, listen: false) ?? DebugLog.instance;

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
