import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../core/tokens.dart';

/// "Choose telemetry": grouped, searchable list of PIDs.
/// [single] = pick one PID for a gauge; otherwise multi-select.
Future<List<int>?> showTelemetryPicker(
  BuildContext context, {
  required Set<int> supported,
  List<int> initial = const [],
  bool single = false,
}) =>
    showDialog<List<int>>(
      context: context,
      builder: (_) => _Picker(supported: supported, initial: initial, single: single),
    );

class _Picker extends StatefulWidget {
  const _Picker({required this.supported, required this.initial, required this.single});
  final Set<int> supported;
  final List<int> initial;
  final bool single;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final List<int> chosen = [...widget.initial];
  String q = '';

  static const _cats = {
    PidCategory.engine: 'Engine',
    PidCategory.fuel: 'Fuel',
    PidCategory.air: 'Air',
    PidCategory.temperature: 'Temperatures',
    PidCategory.emissions: 'Emissions',
    PidCategory.electrical: 'Electrical',
    PidCategory.distance: 'Distance',
    PidCategory.status: 'Status',
    PidCategory.computed: 'Calculated',
  };

  bool _ok(PidDef p) =>
      widget.supported.isEmpty ||
      widget.supported.contains(p.pid) ||
      (isComputedPid(p.pid) && availableComputed(widget.supported).contains(p));

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final query = q.toLowerCase();
    final defs = [...pidTable, ...computedPids].where((p) =>
        query.isEmpty || p.name.toLowerCase().contains(query) || p.hex.toLowerCase().contains(query) || p.label.toLowerCase().contains(query));
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(widget.single ? 'Show on this gauge' : 'Choose telemetry',
                    style: TextStyle(color: t.text, fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              if (!widget.single)
                OutlinedButton(onPressed: () => Navigator.pop(context, chosen), child: const Text('Done')),
            ]),
            const SizedBox(height: 6),
            Text(
              widget.single
                  ? 'Only sensors your car supports are enabled.'
                  : 'Choose what you need. Only chosen, supported sensors are polled; fewer = faster.',
              style: TextStyle(color: t.muted, fontSize: 13),
            ),
            if (!widget.single) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final g in SettingsRepository.groups.entries)
                  ActionChip(
                    label: Text(g.key),
                    onPressed: () => setState(() {
                      for (final id in g.value) {
                        if (!chosen.contains(id) && (pidById[id] != null && _ok(pidById[id]!))) chosen.add(id);
                      }
                    }),
                  ),
                ActionChip(label: const Text('Clear'), onPressed: () => setState(chosen.clear)),
              ]),
            ],
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(hintText: 'Search sensors or PID…', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              onChanged: (v) => setState(() => q = v),
            ),
            if (!widget.single)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('${chosen.length} chosen', style: TextStyle(color: t.muted, fontSize: 12)),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(children: [
                for (final cat in _cats.entries) ...[
                  if (defs.any((p) => p.category == cat.key))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                      child: Text(cat.value, style: t.labelStyle.copyWith(fontWeight: FontWeight.w700)),
                    ),
                  for (final p in defs.where((p) => p.category == cat.key))
                    _row(t, p),
                ],
              ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(widget.single ? '' : 'Changes apply when you tap Done.', style: TextStyle(color: t.muted, fontSize: 12))),
              if (!widget.single) FilledButton(onPressed: () => Navigator.pop(context, chosen), child: const Text('Done')),
              if (widget.single) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _row(RevTokens t, PidDef p) {
    final ok = _ok(p);
    final sel = chosen.contains(p.pid);
    final sub = Text('PID ${p.hex}${ok ? '' : ' · not supported by this car'}', style: TextStyle(color: t.muted, fontSize: 12));
    final title = Text(p.name, style: TextStyle(color: ok ? t.text : t.muted));
    if (widget.single) {
      return ListTile(
        dense: true,
        enabled: ok,
        title: title,
        subtitle: sub,
        trailing: sel ? Icon(Icons.check_rounded, color: t.accent) : null,
        onTap: () => Navigator.pop(context, [p.pid]),
      );
    }
    return CheckboxListTile(
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: sel,
      enabled: ok,
      activeColor: t.accent,
      title: title,
      subtitle: sub,
      onChanged: (v) => setState(() => v == true ? chosen.add(p.pid) : chosen.remove(p.pid)),
    );
  }
}
