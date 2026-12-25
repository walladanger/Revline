import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../record/record_menu.dart' show hzText;
import 'logging_view.dart';

/// The full adapter benchmark: choose sensor counts and time per step; the
/// report adds per-sensor reply times, cycle jitter and the slowest sensors.
class BenchmarkTab extends StatefulWidget {
  const BenchmarkTab({super.key});

  @override
  State<BenchmarkTab> createState() => _BenchmarkTabState();
}

class _BenchmarkTabState extends State<BenchmarkTab> {
  static const _all = 999;
  final _counts = <int>{1, 4, 8, 16};
  int _secs = 10;
  BenchResult? _last;

  Future<void> _run(VehicleRepository v, SettingsRepository s) async {
    final r = await v.runBench(counts: [..._counts]..sort(), perStep: Duration(seconds: _secs), quick: false);
    if (!mounted) return;
    if (r != null) s.saveBench(r);
    setState(() => _last = r);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    final v = context.watch<VehicleRepository>();
    final ready = v.isConnected && !v.logging && !v.benchmarking;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      const SectionLabel('Run'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            !v.isConnected
                ? 'Connect an adapter to run a benchmark.'
                : v.logging
                    ? 'Stop recording first.'
                    : '${v.adapterName} · results are kept for this adapter.',
            style: TextStyle(color: v.isConnected && !v.logging ? t.text : t.muted, height: 1.4),
          ),
          const SizedBox(height: 4),
          Text(
            'Reads ordinary live-data requests over and over; safe with the engine running. Live data pauses meanwhile.',
            style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4),
          ),
          const SizedBox(height: 12),
          Text('Sensors per step', style: TextStyle(color: t.text)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final n in const [1, 4, 8, 16, _all])
              FilterChip(
                key: ValueKey('bench:n:${n == _all ? 'all' : n}'),
                label: Text(n == _all ? 'All supported' : '$n'),
                selected: _counts.contains(n),
                onSelected: (on) => setState(() {
                  if (on) {
                    _counts.add(n);
                  } else if (_counts.length > 1) {
                    _counts.remove(n);
                  }
                }),
              ),
          ]),
        ]),
      ),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ChoiceRow<int>(
          title: 'Seconds per step',
          values: const [5, 10, 30],
          selected: _secs,
          label: (x) => '$x s',
          onChanged: (x) => setState(() => _secs = x),
          keyPrefix: 'bench:secs',
        ),
      ),
      const SizedBox(height: 10),
      Row(children: [
        FilledButton.icon(
          key: const ValueKey('bench:run'),
          onPressed: ready ? () => _run(v, s) : null,
          icon: v.benchmarking
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.speed_rounded),
          label: Text(v.benchmarking ? 'Running…' : 'Run benchmark'),
        ),
        const SizedBox(width: 12),
        if (v.benchmarkNote != null) Expanded(child: Text(v.benchmarkNote!, style: TextStyle(color: t.warn))),
      ]),
      if (_last != null) ...[
        const SectionLabel('Result'),
        BenchReport(r: _last!),
      ],
      SectionLabel('Saved results · ${s.benchResults.length}'),
      if (s.benchResults.isEmpty)
        RevCard(child: Text('None yet. The quick benchmark in the record menu saves here too.', style: TextStyle(color: t.muted)))
      else
        RevCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            for (var i = 0; i < s.benchResults.length; i++)
              ListTile(
                key: ValueKey('bench:saved:$i'),
                title: Text(
                  '${s.benchResults[i].adapterKey.split('|').skip(1).first}${s.benchResults[i].demo ? ' (demo)' : ''}',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${_date(s.benchResults[i].at)}${s.benchResults[i].quick ? ' · quick' : ''}\n${s.benchResults[i].line}',
                  style: TextStyle(color: t.muted),
                ),
                isThreeLine: true,
                onTap: () => setState(() => _last = s.benchResults[i]),
                trailing: IconButton(
                  tooltip: 'Delete',
                  onPressed: () => s.deleteBench(i),
                  icon: Icon(Icons.delete_outline_rounded, color: t.muted),
                ),
              ),
          ]),
        ),
    ]);
  }

  static String _date(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}

/// Steps table plus the slowest sensors (full benchmark).
class BenchReport extends StatelessWidget {
  const BenchReport({super.key, required this.r});
  final BenchResult r;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final head = TextStyle(color: t.muted, fontSize: 12);
    final cell = TextStyle(color: t.text, fontFeatures: const [FontFeature.tabularFigures()]);
    final per = r.steps.isEmpty ? const <int, double>{} : r.steps.last.perPidMs;
    final slow = per.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return RevCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(r.line, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            TableRow(children: [
              for (final h in ['Sensors', 'Rate', 'Per sensor', 'p95 cycle', 'Timeouts', 'No data'])
                Padding(padding: const EdgeInsets.only(right: 14, bottom: 4), child: Text(h, style: head)),
            ]),
            for (final st in r.steps)
              TableRow(children: [
                for (final c in [
                  '${st.sensors}',
                  '${hzText(st.hz)} Hz',
                  '${st.meanReplyMs.toStringAsFixed(0)} ms',
                  '${st.p95CycleMs.toStringAsFixed(0)} ms',
                  '${st.timeouts}',
                  '${st.noData}',
                ])
                  Padding(padding: const EdgeInsets.only(right: 14, bottom: 3), child: Text(c, style: cell)),
              ]),
          ],
        ),
        if (slow.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Slowest sensors', style: head),
          const SizedBox(height: 4),
          for (final e in slow.take(5))
            Text('${pidById[e.key]?.label ?? e.key.toRadixString(16)} · ${e.value.toStringAsFixed(0)} ms', style: cell),
        ],
      ]),
    );
  }
}
