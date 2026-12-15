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
  CanTraceChannel? _selected;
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
      setState(() {
        _summary = result;
        _selected = result.channels.isEmpty ? null : result.channels.first;
        _source = source;
        _error = null;
        _filter.clear();
      });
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
    return ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: [
        RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Trace analysis', style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700)),
          Text('Open or paste classic SocketCAN candump -L data for offline analysis.',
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
            LayoutBuilder(builder: (context, constraints) {
              final list = SizedBox(
                height: 380,
                child: channels.isEmpty ? Center(child: Text('No matching IDs', style: TextStyle(color: t.muted))) :
                  ListView.builder(
                    itemCount: channels.length > 500 ? 500 : channels.length,
                    itemBuilder: (context, i) {
                      final c = channels[i];
                      return ListTile(
                        selected: identical(_selected, c),
                        onTap: () => setState(() => _selected = c),
                        title: Text('${c.interface}  ${c.id}', style: TextStyle(color: t.text, fontFamily: 'monospace')),
                        subtitle: Text('${c.count} frames · ${c.changed} changes', style: TextStyle(color: t.muted)),
                        trailing: Text(c.meanIntervalMs == null ? '-' : '${c.meanIntervalMs!.toStringAsFixed(1)} ms',
                            style: TextStyle(color: t.accent)),
                      );
                    },
                  ),
              );
              final inspector = _TraceInspector(channel: _selected);
              if (constraints.maxWidth < 680) return Column(children: [list, const SizedBox(height: 12), inspector]);
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 3, child: list), const SizedBox(width: 16), Expanded(flex: 2, child: inspector),
              ]);
            }),
            if (channels.length > 500) Text('Showing the first 500 IDs. Refine the filter to see more.', style: TextStyle(color: t.muted)),
          ])),
        ],
      ]);
  }
}

class _TraceInspector extends StatelessWidget {
  const _TraceInspector({required this.channel});
  final CanTraceChannel? channel;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final c = channel;
    if (c == null) return Text('Select an ID to inspect its payload.', style: TextStyle(color: t.muted));
    final bytes = <String>[
      for (var i = 0; i + 1 < c.lastData.length; i += 2) c.lastData.substring(i, i + 2),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Frame inspector', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text('${c.interface} · ${c.id} · ${c.extended ? '29-bit' : '11-bit'}', style: TextStyle(color: t.muted)),
          Text('Last payload (${bytes.length} bytes)', style: TextStyle(color: t.muted)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < bytes.length; i++)
              Chip(label: Text('$i  ${bytes[i]}', style: const TextStyle(fontFamily: 'monospace'))),
            if (bytes.isEmpty) Text('Empty payload', style: TextStyle(color: t.muted)),
          ]),
        ]),
      ),
    );
  }
}
