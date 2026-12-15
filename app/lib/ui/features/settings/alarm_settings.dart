import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';

String _limitText(AlarmRule r, Units u) {
  final p = pidById[r.pid];
  if (p == null) return '';
  String f(double m) => '${u.format(p, m)} ${u.unit(p)}';
  return [
    if (r.above != null) 'above ${f(r.above!)}',
    if (r.below != null) 'below ${f(r.below!)}',
  ].join(' or ');
}

/// Settings → Alarms: list of threshold rules with on/off switches.
class AlarmSettings extends StatelessWidget {
  const AlarmSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    final u = s.unitsHelper;
    return RevCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        for (var i = 0; i < s.alarmRules.length; i++)
          ListTile(
            title: Text(pidById[s.alarmRules[i].pid]?.label ?? 'PID ${s.alarmRules[i].pid}', style: TextStyle(color: t.text)),
            subtitle: Text(
              'Alert when ${_limitText(s.alarmRules[i], u)}${s.alarmRules[i].delayMs > 0 ? ' for ${s.alarmRules[i].delayMs / 1000}s' : ''}',
              style: TextStyle(color: t.muted),
            ),
            onTap: () => showAlarmEditor(context, index: i),
            trailing: Switch(
              value: s.alarmRules[i].enabled,
              onChanged: (on) => s.upsertAlarm(i, s.alarmRules[i].copyWith(enabled: on)),
            ),
          ),
        SwitchListTile(
          title: Text('Alert sound', style: TextStyle(color: t.text)),
          subtitle: Text('Alarms always vibrate; this adds a system alert sound', style: TextStyle(color: t.muted)),
          value: s.alarmSound,
          onChanged: s.setAlarmSound,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: TextButton.icon(
              onPressed: () => showAlarmEditor(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add alarm'),
            ),
          ),
        ),
      ]),
    );
  }
}

Future<void> showAlarmEditor(BuildContext context, {int? index}) {
  return showDialog<void>(context: context, builder: (_) => _AlarmEditor(index: index));
}

class _AlarmEditor extends StatefulWidget {
  const _AlarmEditor({this.index});
  final int? index;
  @override
  State<_AlarmEditor> createState() => _AlarmEditorState();
}

class _AlarmEditorState extends State<_AlarmEditor> {
  late int pid;
  int delayMs = 0;
  final above = TextEditingController();
  final below = TextEditingController();
  late final Units u;
  late final List<PidDef> defs;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsRepository>();
    u = s.unitsHelper;
    defs = [...pidTable, ...computedPids.where((p) => p.pid != CPid.tripDistance && p.pid != CPid.tripFuel)]
      ..sort((a, b) => a.label.compareTo(b.label));
    final r = widget.index == null ? null : s.alarmRules[widget.index!];
    pid = r?.pid ?? 0x05;
    delayMs = r?.delayMs ?? 0;
    final p = pidById[pid]!;
    if (r?.above != null) above.text = u.format(p, r!.above);
    if (r?.below != null) below.text = u.format(p, r!.below);
  }

  @override
  void dispose() {
    above.dispose();
    below.dispose();
    super.dispose();
  }

  double? _parse(TextEditingController c) {
    final x = double.tryParse(c.text.replaceAll(',', '.').replaceAll(' ', '').trim());
    return x == null ? null : u.toMetric(pidById[pid]!, x);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.read<SettingsRepository>();
    final p = pidById[pid]!;
    final valid = _parse(above) != null || _parse(below) != null;
    return AlertDialog(
      title: Text(widget.index == null ? 'Add alarm' : 'Edit alarm'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<int>(
            initialValue: pid,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Sensor'),
            items: [for (final d in defs) DropdownMenuItem(value: d.pid, child: Text(d.label, overflow: TextOverflow.ellipsis))],
            onChanged: (x) => setState(() => pid = x ?? pid),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: above,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: 'Above', suffixText: u.unit(p)),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: below,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: 'Below', suffixText: u.unit(p)),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            initialValue: delayMs,
            decoration: const InputDecoration(labelText: 'Activation delay'),
            items: [
              for (final ms in ({0, 1000, 2000, 5000, 10000, delayMs}.toList()..sort()))
                DropdownMenuItem(value: ms, child: Text(ms == 0 ? 'Immediate' : '${ms / 1000}s')),
            ],
            onChanged: (ms) { if (ms != null) setState(() => delayMs = ms); },
          ),
          const SizedBox(height: 8),
          Text('Leave a box empty to ignore that side. Alarms vibrate, show a banner, and clear themselves when the value recovers.',
              style: TextStyle(color: t.muted, fontSize: 12.5)),
        ]),
      ),
      actions: [
        if (widget.index != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: t.danger),
            onPressed: () {
              s.removeAlarm(widget.index!);
              Navigator.pop(context);
            },
            child: const Text('Delete'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: !valid
              ? null
              : () {
                  final old = widget.index == null ? null : s.alarmRules[widget.index!];
                  s.upsertAlarm(
                    widget.index,
                    AlarmRule(pid: pid, above: _parse(above), below: _parse(below),
                        enabled: old?.enabled ?? true, delayMs: delayMs),
                  );
                  Navigator.pop(context);
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Red strip under the header while any alarm is active. Alarms are the one
/// place every preset (including the neutral Studio) uses the danger colour.
class AlarmBanner extends StatelessWidget {
  const AlarmBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final u = context.select<SettingsRepository, Units>((s) => s.unitsHelper);
    final list = v.visibleAlarms;
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Column(children: [
        for (final a in list)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
            decoration: BoxDecoration(
              color: t.danger.withValues(alpha: t.brightness == Brightness.dark ? 0.18 : 0.08),
              border: Border.all(color: t.danger.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(t.radius.clamp(6, 14)),
            ),
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, color: t.danger),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: '${pidById[a.rule.pid]?.label ?? 'Sensor'} ${u.format(pidById[a.rule.pid]!, v.values[a.rule.pid] ?? a.value)} ${u.unit(pidById[a.rule.pid]!)}',
                        style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
                    TextSpan(text: '  ${_limitText(a.rule, u)}', style: TextStyle(color: t.muted)),
                  ]),
                ),
              ),
              TextButton(onPressed: () => v.silenceAlarm(a.rule.key), child: const Text('Silence')),
            ]),
          ),
      ]),
    );
  }
}
