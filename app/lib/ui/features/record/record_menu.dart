import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/models/record_set.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../drives/quality_badge.dart' show qualityAmber;
import '../logging/logging_view.dart';

/// "≈ 9 Hz", "slow on this adapter", "run a benchmark", "≈ 9 Hz · demo".
///
/// A poll cycle reads every fast sensor plus [slowPerCycle] of the slow ones,
/// so the rate is the benchmark's rate for that many sensors, and a slow
/// sensor is as old as one turn of the round-robin.
String estimateLabel({
  required BenchResult? bench,
  required int fast,
  required int slow,
  required int slowPerCycle,
  required Duration staleAfter,
}) {
  if (bench == null || bench.steps.isEmpty) return 'run a benchmark';
  final n = perCycle(fast: fast, slow: slow, slowPerCycle: slowPerCycle);
  final hz = estimateHz(bench.steps, n < 1 ? 1 : n);
  if (hz == null) return 'run a benchmark';
  final stale = estimateStaleSeconds(slowCount: slow, slowPerCycle: slowPerCycle, hz: hz);
  if (isSlow(hz: hz, staleSeconds: stale, staleAfter: staleAfter)) return 'slow on this adapter';
  return '≈ ${hzText(hz)} Hz${bench.demo ? ' · demo' : ''}';
}

/// Sensors one poll cycle reads: every fast one plus a few slow ones in turn.
int perCycle({required int fast, required int slow, required int slowPerCycle}) =>
    fast + (slow < slowPerCycle ? slow : slowPerCycle);

String hzText(double hz) => hz >= 10 ? hz.toStringAsFixed(0) : hz.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');

/// Rough System data file growth: a request and a reply line (~40 bytes
/// each) per sensor per cycle.
int systemMbPerHour({required double hz, required int sensors}) => (hz * sensors * 2 * 40 * 3600 / 1e6).round();

/// Start recording [set] now (the default set is left alone).
Future<void> startRecording(BuildContext context, VehicleRepository v, RecordSet set, {bool? system}) async {
  final s = context.read<SettingsRepository>();
  final pids = pidsForSet(
    set,
    supported: v.supported,
    gaugePids: [for (final g in s.slots) g.pid],
    savedPids: s.savedPids,
  );
  if (pids.isEmpty) {
    if (set == RecordSet.saved) await openLoggingView(context);
    return;
  }
  await v.startLog(pids, s.unitsHelper, system: system ?? s.includeSystemData);
}

String _ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inDays >= 1) return '${d.inDays} d ago';
  if (d.inHours >= 1) return '${d.inHours} h ago';
  return 'just now';
}

/// The chevron's quick menu: what to record, System data, Quick benchmark.
Future<void> showRecordMenu(BuildContext context, VehicleRepository v) async {
  final s = context.read<SettingsRepository>();
  final t = context.rev;
  final bench = s.latestBench(v.currentAdapterKey);
  final staleAfter = Duration(seconds: s.staleAfterSec);
  final gaugePids = [for (final g in s.slots) g.pid];
  List<PidDef> pids(RecordSet set) =>
      pidsForSet(set, supported: v.supported, gaugePids: gaugePids, savedPids: s.savedPids);
  String est(List<PidDef> ps) {
    final (fast, slow) = v.pollShapeFor(ps);
    return estimateLabel(bench: bench, fast: fast, slow: slow, slowPerCycle: s.slowPerCycle, staleAfter: staleAfter);
  }

  // Narrow (~half a phone) and two lines a row: the name, then what it means.
  const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 5);
  final nameStyle = TextStyle(color: t.text, fontSize: 13.5, fontWeight: FontWeight.w500);
  TextStyle detailStyle(bool warn) => TextStyle(
        color: warn ? qualityAmber : t.muted,
        fontSize: 11.5,
        height: 1.25,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
  PopupMenuItem<String> row(String value, String name, String detail, {Widget? lead, String? trailing, bool warn = false}) =>
      PopupMenuItem<String>(
        value: value,
        height: 46,
        padding: pad,
        child: Row(children: [
          if (lead != null) ...[lead, const SizedBox(width: 8)],
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: nameStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (detail.isNotEmpty)
                Text(detail, style: detailStyle(warn), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            Text(trailing, style: TextStyle(color: t.accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
            Icon(Icons.chevron_right_rounded, size: 16, color: t.muted),
          ],
        ]),
      );
  String setDetail(String lead, List<PidDef> ps) {
    final e = est(ps);
    if (e == 'run a benchmark') return lead;
    return '$lead · ${e.replaceFirst('≈ ', '≈')}';
  }

  final gauges = pids(RecordSet.gauges), fast = pids(RecordSet.fast), all = pids(RecordSet.all), saved = pids(RecordSet.saved);
  final def = pids(s.recordDefault);
  final (defFast, defSlow) = v.pollShapeFor(def);
  final defCycle = perCycle(fast: defFast, slow: defSlow, slowPerCycle: s.slowPerCycle);
  final mbHz = bench == null ? null : estimateHz(bench.steps, defCycle < 1 ? 1 : defCycle);
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final pos = box == null || overlay == null
      ? RelativeRect.fill
      : RelativeRect.fromRect(
          Rect.fromPoints(box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
              box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay)),
          Offset.zero & overlay.size,
        );
  bool slow(List<PidDef> ps) => est(ps) == 'slow on this adapter';
  final pick = await showMenu<String>(
    context: context,
    position: pos,
    constraints: const BoxConstraints(minWidth: 210, maxWidth: 228),
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
    items: [
      row('set:gauges', RecordSet.gauges.label, setDetail('${gauges.length} sensors', gauges), warn: slow(gauges)),
      row('set:fast', 'Fast set (${fast.length})', setDetail('every cycle', fast), warn: slow(fast)),
      row('set:all', 'Every supported (${all.length})', setDetail('${all.length} sensors', all), warn: slow(all)),
      if (saved.isEmpty)
        row('set:saved', 'Pick sensors…', 'none picked yet')
      else
        row('set:saved', 'My saved set (${saved.length})', setDetail('${saved.length} sensors', saved), warn: slow(saved)),
      const PopupMenuDivider(height: 8),
      row(
        'system',
        'System data',
        mbHz == null ? 'adapter traffic' : 'adapter traffic · ~${systemMbPerHour(hz: mbHz, sensors: defCycle)} MB/h',
        lead: Icon(
          s.includeSystemData ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
          size: 18,
          color: s.includeSystemData ? t.accent : t.muted,
        ),
      ),
      row('stopAfter', 'Stop after', 'ends recordings on its own',
          trailing: s.stopAfterMin == 0 ? 'Off' : '${s.stopAfterMin} min'),
      const PopupMenuDivider(height: 8),
      row('bench', 'Quick benchmark', bench == null ? 'not run yet · about 15 s' : 'last run ${_ago(bench.at)} · 15 s'),
    ],
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case 'system':
      s.setIncludeSystemData(!s.includeSystemData);
    case 'bench':
      await runQuickBenchmark(context, v);
    case 'stopAfter':
      final min = await showMenu<int>(
        context: context,
        position: pos,
        constraints: const BoxConstraints(minWidth: 140, maxWidth: 160),
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        items: [
          for (final m in SettingsRepository.stopAfterChoices)
            CheckedPopupMenuItem<int>(
              value: m,
              height: 38,
              checked: s.stopAfterMin == m,
              child: Text(m == 0 ? 'Off' : '$m min'),
            ),
        ],
      );
      if (min != null) s.setStopAfterMin(min);
    default:
      final set = RecordSet.values.byName(pick.substring(4));
      await startRecording(context, v, set);
  }
}

/// One tap, no options: ~15 s, then a result card. Saved for this adapter.
Future<void> runQuickBenchmark(BuildContext context, VehicleRepository v) async {
  final s = context.read<SettingsRepository>();
  final run = v.runBench(counts: quickCounts, perStep: quickStep, quick: true);
  final r = await showDialog<BenchResult?>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _BenchDialog(run: run),
  );
  if (r != null) s.saveBench(r);
}

class _BenchDialog extends StatefulWidget {
  const _BenchDialog({required this.run});
  final Future<BenchResult?> run;

  @override
  State<_BenchDialog> createState() => _BenchDialogState();
}

class _BenchDialogState extends State<_BenchDialog> {
  BenchResult? _r;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    widget.run.then((r) {
      if (!mounted) return;
      setState(() {
        _r = r;
        _done = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.read<VehicleRepository>();
    return AlertDialog(
      key: const ValueKey('bench-card'),
      title: const Text('Quick benchmark'),
      content: !_done
          ? Row(children: [
              const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              const SizedBox(width: 16),
              Expanded(child: Text('Reading 1, 4 and 16 sensors… about 15 s. Live data pauses.', style: TextStyle(color: t.text))),
            ])
          : _r == null
              ? Text(v.benchmarkNote ?? 'benchmark stopped', style: TextStyle(color: t.text))
              : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_r!.line, key: const ValueKey('bench-line'), style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Text(
                    'Full cycles per second for each number of sensors${_r!.demo ? ' (demo car)' : ''}. '
                    'The record menu uses this to say what this adapter keeps up with.',
                    style: TextStyle(color: t.muted, height: 1.4),
                  ),
                ]),
      actions: [
        TextButton(
          onPressed: _done ? () => Navigator.of(context).pop(_r) : null,
          child: const Text('Done'),
        ),
      ],
    );
  }
}
