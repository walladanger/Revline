import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../data/services/drives/drive_io.dart' show readTailLines, isDesktopPlatform, revealInFolder;
import '../../core/tokens.dart';
import 'log_style.dart';

/// One log file: its last [maxLines] lines, with search.
class LogFileView extends StatefulWidget {
  const LogFileView({super.key, required this.path});
  final String path;

  static const maxLines = 5000;

  @override
  State<LogFileView> createState() => _LogFileViewState();
}

class _LogFileViewState extends State<LogFileView> {
  late Future<List<String>> _lines = readTailLines(widget.path, LogFileView.maxLines);
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Scaffold(
      appBar: AppBar(
        title: Text(p.basename(widget.path)),
        actions: [
          IconButton(
            tooltip: 'Reload',
            onPressed: () {
              final next = readTailLines(widget.path, LogFileView.maxLines);
              setState(() {
                _lines = next;
              });
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (isDesktopPlatform)
            IconButton(
              tooltip: 'Show in folder',
              onPressed: () => revealInFolder(widget.path),
              icon: const Icon(Icons.folder_open_outlined),
            ),
        ],
      ),
      body: FutureBuilder<List<String>>(
        future: _lines,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text("Couldn't read the file: ${snap.error}", style: TextStyle(color: t.danger)));
          }
          final all = snap.data;
          if (all == null) return const Center(child: CircularProgressIndicator());
          final q = _search.text.trim().toLowerCase();
          final lines = q.isEmpty ? all : [for (final l in all) if (l.toLowerCase().contains(q)) l];
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('file:search'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      hintText: 'Search',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  all.length >= LogFileView.maxLines
                      ? '${lines.length} of the last ${LogFileView.maxLines} lines'
                      : '${lines.length} of ${all.length} lines',
                  style: TextStyle(color: t.muted, fontSize: 12),
                ),
              ]),
            ),
            const Divider(height: 1),
            Expanded(
              child: SelectionArea(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                  itemCount: lines.length,
                  itemBuilder: (_, i) =>
                      Text(lines[i], style: logTextStyle(t, color: logLetterColor(t, letterOfLine(lines[i])))),
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}
