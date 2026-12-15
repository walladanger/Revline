import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';

/// Compact overview of the sensors selected for the dashboard.
class SignalOverview extends StatelessWidget {
  const SignalOverview({super.key, required this.vehicle, required this.units, required this.ids});
  final VehicleRepository vehicle;
  final Units units;
  final Iterable<int> ids;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final sensors = [for (final id in ids.toSet()) if (pidById[id] != null) pidById[id]!];
    final active = {for (final a in vehicle.alarms.active.values) a.rule.pid};
    return RevCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Signal overview', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
        Text(vehicle.stale ? 'Link lost · last known readings' : 'Dashboard signals · configured alarm status',
            style: TextStyle(color: t.muted, fontSize: 12)),
        const SizedBox(height: 8),
        for (final p in sensors)
          Builder(builder: (context) {
            final value = vehicle.values[p.pid];
            final missing = value == null || !value.isFinite;
            final alarm = active.contains(p.pid);
            final status = vehicle.stale ? 'Stale' : missing ? 'No reading' : alarm ? 'Alarm' : 'Reading available';
            final color = vehicle.stale || missing ? t.muted : alarm ? t.danger : t.ok;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Icon(missing || vehicle.stale ? Icons.help_outline : alarm ? Icons.warning_amber : Icons.check_circle_outline,
                    color: color, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(p.label, style: TextStyle(color: t.text))),
                Text(missing ? '--' : '${units.format(p, value!)} ${units.unit(p)}',
                    style: TextStyle(color: t.text)),
                const SizedBox(width: 12),
                Text(status, style: TextStyle(color: color, fontSize: 12)),
              ]),
            );
          }),
        if (sensors.isEmpty) Text('Add dashboard sensors to show them here.', style: TextStyle(color: t.muted)),
      ]),
    );
  }
}
