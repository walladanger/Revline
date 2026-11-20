import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';

/// Trip computer + 0–60 / 0–100 timer.
class TripView extends StatelessWidget {
  const TripView({super.key, required this.v, required this.u});
  final VehicleRepository v;
  final Units u;

  String _dur(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '${h}h ${m.toString().padLeft(2, '0')}m' : '${m}m ${s.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final trip = v.trip;
    final accel = trip.accel;
    accel.targetKmh = u.imperial ? 96.5606 : 100;
    final hasFuel = v.supported.isEmpty || v.supported.contains(0x10) || v.supported.contains(0x5E);
    String fmt(int pid, double? metric) =>
        metric == null ? '--' : '${u.format(pidById[pid]!, metric)} ${u.unit(pidById[pid]!)}';

    final stats = <(String, String)>[
      ('Distance', fmt(CPid.tripDistance, trip.distanceKm)),
      ('Fuel used', hasFuel ? fmt(CPid.tripFuel, trip.fuelL) : 'n/a'),
      ('Average economy', hasFuel ? fmt(CPid.tripEconomy, trip.avgLper100) : 'n/a'),
      ('Right now', hasFuel ? fmt(CPid.economy, v.values[CPid.economy]) : 'n/a'),
      ('Average speed', trip.avgKmh == null ? '--' : fmt(0x0D, trip.avgKmh)),
      ('Top speed', fmt(0x0D, trip.maxKmh)),
      ('Driving time', _dur(trip.driving)),
      ('Idling', '${_dur(trip.idling)} · ${(trip.idleShare * 100).round()} %'),
    ];

    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 900 ? 4 : 2;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _AccelCard(accel: accel, imperial: u.imperial, onReset: v.resetAccel),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: cols == 4 ? 2.1 : 1.9,
          children: [
            for (final (label, value) in stats)
              RevCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(t.label(label), style: t.labelStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, style: t.number(24, color: t.text, weight: FontWeight.w700)),
                  ),
                ]),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Text(
              hasFuel
                  ? 'Fuel is calculated from ${v.supported.contains(0x5E) ? 'the engine’s fuel-rate PID' : 'mass air flow, fuel type and commanded lambda'}. Expect ±5–10 %.'
                  : 'This car reports neither fuel rate nor mass air flow, so fuel figures aren’t available.',
              style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(onPressed: v.resetTrip, icon: const Icon(Icons.restart_alt_rounded), label: const Text('Reset trip')),
        ]),
      ]);
    });
  }
}

class _AccelCard extends StatelessWidget {
  const _AccelCard({required this.accel, required this.imperial, required this.onReset});
  final AccelTimer accel;
  final bool imperial;
  final VoidCallback onReset;

  String _s(Duration? d) => d == null ? '--' : (d.inMilliseconds / 1000).toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final title = imperial ? '0–60 mph' : '0–100 km/h';
    final (big, hint) = switch (accel.state) {
      AccelState.waiting => ('--', 'Come to a complete stop to arm the timer.'),
      AccelState.armed => ('0.00', 'Armed. The clock starts the moment the car moves.'),
      AccelState.running => (_s(accel.elapsed), 'Timing…'),
      AccelState.done => (_s(accel.last), 'Done. Stop again to arm another run.'),
    };
    return RevCard(
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.label(title), style: t.labelStyle.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(big, style: t.number(48, color: t.text, weight: FontWeight.w700)),
              const SizedBox(width: 6),
              Text('s', style: TextStyle(color: t.muted, fontSize: 18)),
            ]),
            Text(hint, style: TextStyle(color: t.muted, fontSize: 13)),
            const SizedBox(height: 4),
            Text('Only on a closed course. Accuracy is limited by the adapter’s refresh rate (interpolated).',
                style: TextStyle(color: t.muted, fontSize: 11.5)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(t.label('Best'), style: t.labelStyle),
          Text('${_s(accel.best)} s', style: t.number(22, color: t.text, weight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextButton(onPressed: onReset, child: const Text('Reset times')),
        ]),
      ]),
    );
  }
}
