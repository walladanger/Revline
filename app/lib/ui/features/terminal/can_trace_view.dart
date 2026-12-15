import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

/// Desktop workspace for reviewing saved, classic CAN traces offline.
class CanTraceView extends StatefulWidget {
  const CanTraceView({super.key});
  @override
  State<CanTraceView> createState() => _CanTraceViewState();
}

class _CanTraceViewState extends State<CanTraceView> {
  final _paste = TextEditingController();
  final _filter = TextEditingController();
  CanTraceSummary? _summary;
  String? _source, _error;
  bool _reading = false;

  @override
  void dispose() {
    _paste.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _analyze(String text, String source) {
    try {
      final result = analyzeCanTrace(text);
      if (!mounted) return;
      setState(() { _summary = result; _source = source; _error = null; });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open() async {
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'CAN traces', extensions: ['log', 'txt', 'can']),
      ]);
      if (file == null || !mounted) return;
      setState(() => _reading = true);
      if (await file.length() > 8 * 1024 * 1024) throw const FormatException('Trace file exceeds 8 MiB.');
      final bytes = await file.readAsBytes();
      _analyze(utf8.decode(bytes), file.name);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open trace: $e');
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final query = _filter.text.trim().toUpperCase();
    final channels = _summary?.channels.where((c) => '${c.interface} ${c.id}'.toUpperCase().contains(query)).toList() ?? [];
    return Scaffold(
      appBar: AppBar(title: const Text('CAN trace analysis')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Saved CAN traces', style: TextStyle(color: t.text, fontSize: 20, fontWeight: FontWeight.w700)),
          Text('Open or paste classic SocketCAN candump -L data. This workspace reads files offline.',
              style: TextStyle(color: t.muted)),
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, children: [
            FilledButton.icon(onPressed: _reading ? null : _open, icon: const Icon(Icons.folder_open), label: const Text('Open trace')),
            OutlinedButton(onPressed: () => _analyze(_paste.text, 'Pasted trace'), child: const Text('Analyze pasted text')),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _paste, minLines: 3, maxLines: 6,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: const InputDecoration(labelText: 'Trace text', hintText: '(1700000000.123456) can0 123#112233')),
          if (_error != null) Text(_error!, style: TextStyle(color: t.danger)),
        ])),
        if (_summary != null) ...[
          const SizedBox(height: 14),
          RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_source!, style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
            Text('${_summary!.accepted} frames, ${_summary!.channels.length} IDs, ${_summary!.skipped} skipped',
                style: TextStyle(color: t.muted)),
            const SizedBox(height: 10),
            TextField(controller: _filter, onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Filter by interface or ID', prefixIcon: Icon(Icons.search))),
            const SizedBox(height: 10),
            for (final c in channels.take(500))
              ListTile(
                title: Text('${c.interface}  ${c.id}  ${c.extended ? '29-bit' : '11-bit'}', style: TextStyle(color: t.text)),
                subtitle: Text('${c.count} frames, ${c.changed} payload changes, last ${c.lastData.isEmpty ? '(empty)' : c.lastData}',
                    style: TextStyle(color: t.muted)),
                trailing: Text(c.meanIntervalMs == null ? '-' : '${c.meanIntervalMs!.toStringAsFixed(1)} ms',
                    style: TextStyle(color: t.accent)),
              ),
            if (channels.length > 500) Text('Showing the first 500 IDs. Refine the filter to see more.', style: TextStyle(color: t.muted)),
          ])),
        ],
      ]),
    );
  }
}
