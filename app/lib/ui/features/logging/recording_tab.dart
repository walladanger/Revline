import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/models/record_set.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'logging_view.dart';

String _hex(int pid) => pid.toRadixString(16).padLeft(2, '0').toUpperCase();

/// What Record records and how the files are written.
class RecordingTab extends StatelessWidget {
  const RecordingTab({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    String blurb(RecordSet set) => switch (set) {
          RecordSet.gauges => 'RPM plus the gauges on the Live page.',
          RecordSet.fast => 'The 16 sensors read every cycle: the best rate.',
          RecordSet.all => 'Everything the car supports. Slow on most adapters.',
          RecordSet.saved => s.savedPids.isEmpty ? 'Pick the sensors below.' : '${s.savedPids.length} sensors you picked.',
        };
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      const SectionLabel('Record button records'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: [
          for (final set in RecordSet.values)
            CheckRow(
              key: ValueKey('rec:default:${set.name}'),
              title: set.label,
              subtitle: blurb(set),
              selected: s.recordDefault == set,
              onTap: () => s.setRecordDefault(set),
            ),
        ]),
      ),
      const SectionLabel('My saved set'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          key: const ValueKey('rec:pick'),
          title: Text(s.savedPids.isEmpty ? 'Pick sensors…' : '${s.savedPids.length} sensors', style: TextStyle(color: t.text)),
          subtitle: s.savedPids.isEmpty
              ? null
              : Text(
                  [for (final id in s.savedPids) pidById[id]?.label ?? _hex(id)].join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.muted),
                ),
          trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
          onTap: () => _pickSensors(context),
        ),
      ),
      const SectionLabel('Reading'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceRow<int>(
            title: 'Slow sensors per cycle',
            subtitle: 'Sensors outside the fast set are read a few per cycle in turn. More = fresher, but each cycle is slower.',
            values: SettingsRepository.slowPerCycleChoices,
            selected: s.slowPerCycle,
            label: (v) => '$v',
            onChanged: s.setSlowPerCycle,
            keyPrefix: 'rec:slow',
          ),
          ChoiceRow<int>(
            title: 'Battery voltage every',
            values: SettingsRepository.voltEveryChoices,
            selected: s.voltEverySec,
            label: (v) => '$v s',
            onChanged: s.setVoltEverySec,
            keyPrefix: 'rec:volt',
          ),
        ]),
      ),
      const SectionLabel('Extras'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceRow<int>(
            title: 'Stop after',
            subtitle: 'Ends each recording on its own after this long, with a note in the drive. Also in the record menu.',
            values: SettingsRepository.stopAfterChoices,
            selected: s.stopAfterMin,
            label: (m) => m == 0 ? 'Off' : '$m min',
            onChanged: s.setStopAfterMin,
            keyPrefix: 'rec:stopAfter',
          ),
          SwitchListTile(
            key: const ValueKey('rec:autoStart'),
            title: Text('Start when the car moves', style: TextStyle(color: t.text)),
            subtitle: Text(
              'Records your default set as soon as the speed goes above 0. After a stop, it waits until the car '
              'has been still for 30 s before starting again.',
              style: TextStyle(color: t.muted),
            ),
            value: s.startWhenMoving,
            onChanged: s.setStartWhenMoving,
          ),
          SwitchListTile(
            key: const ValueKey('rec:readAtStart'),
            title: Text('Read codes and readiness at start', style: TextStyle(color: t.text)),
            subtitle: Text(
              'Fresh fault codes, freeze frame and readiness saved into the drive when it starts. Read-only.',
              style: TextStyle(color: t.muted),
            ),
            value: s.readAtStart,
            onChanged: s.setReadAtStart,
          ),
          SwitchListTile(
            key: const ValueKey('rec:markers'),
            title: Text('Markers', style: TextStyle(color: t.text)),
            subtitle: Text(
              'While recording, a flag beside the record button drops "marker 1", "marker 2"… into the drive '
              'and the CSV. They show on the drive chart.',
              style: TextStyle(color: t.muted),
            ),
            value: s.markers,
            onChanged: s.setMarkers,
          ),
        ]),
      ),
      const SectionLabel('Files'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: [
          SwitchListTile(
            key: const ValueKey('rec:system'),
            title: Text('Include system data', style: TextStyle(color: t.text)),
            subtitle: Text(
              'Adds the adapter traffic and link stats to the drive, on the same clock as the data. '
              'Much bigger files; the CSV is unchanged.',
              style: TextStyle(color: t.muted),
            ),
            value: s.includeSystemData,
            onChanged: s.setIncludeSystemData,
          ),
          SwitchListTile(
            key: const ValueKey('rec:csvQ'),
            title: Text('Quality columns in the CSV', style: TextStyle(color: t.text)),
            subtitle: Text('A column after each sensor: fresh, stale, timeout or nodata.', style: TextStyle(color: t.muted)),
            value: s.csvQualityCols,
            onChanged: s.setCsvQualityCols,
          ),
          SwitchListTile(
            key: const ValueKey('rec:autoStop'),
            title: Text('Stop recording when the engine is off', style: TextStyle(color: t.text)),
            subtitle: Text(
                'After 5 minutes with the engine off and not moving, or the car not answering. '
                'Demo car: after 10 minutes with Revline off screen.',
                style: TextStyle(color: t.muted)),
            value: s.autoStopRecording,
            onChanged: s.setAutoStopRecording,
          ),
        ]),
      ),
    ]);
  }

  Future<void> _pickSensors(BuildContext context) async {
    final s = context.read<SettingsRepository>();
    final sup = context.read<VehicleRepository>().supported;
    final pids = [for (final p in pidTable) if (sup.isEmpty || sup.contains(p.pid)) p];
    final picked = await showDialog<List<int>>(
      context: context,
      builder: (ctx) => _SensorPicker(pids: pids, initial: s.savedPids.toSet(), connected: sup.isNotEmpty),
    );
    if (picked != null) s.setSavedPids(picked);
  }
}

class _SensorPicker extends StatefulWidget {
  const _SensorPicker({required this.pids, required this.initial, required this.connected});
  final List<PidDef> pids;
  final Set<int> initial;
  final bool connected;

  @override
  State<_SensorPicker> createState() => _SensorPickerState();
}

class _SensorPickerState extends State<_SensorPicker> {
  late final _on = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return AlertDialog(
      title: const Text('My saved set'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            widget.connected ? 'Sensors this car supports.' : 'All sensors; unsupported ones are skipped when recording.',
            style: TextStyle(color: t.muted),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final p in widget.pids)
                CheckboxListTile(
                  key: ValueKey('pick:${_hex(p.pid)}'),
                  dense: true,
                  value: _on.contains(p.pid),
                  title: Text(p.label, style: TextStyle(color: t.text)),
                  subtitle: Text(
                      '${_hex(p.pid)}${fastPids.contains(p.pid) ? ' · fast' : ''}',
                      style: TextStyle(color: t.muted, fontSize: 12)),
                  onChanged: (v) => setState(() => v == true ? _on.add(p.pid) : _on.remove(p.pid)),
                ),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop([for (final p in widget.pids) if (_on.contains(p.pid)) p.pid]),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
