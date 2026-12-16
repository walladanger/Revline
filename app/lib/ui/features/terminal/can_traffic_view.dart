import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

/// Graphical view of adapter exchanges. Raw bus frames require a capture interface.
class CanTrafficView extends StatefulWidget {
  const CanTrafficView({super.key});
  @override
  State<CanTrafficView> createState() => _CanTrafficViewState();
}

class _CanTrafficViewState extends State<CanTrafficView> {
  List<TrafficEntry>? _paused;
  TrafficDir? _direction;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final vehicle = context.watch<VehicleRepository>();
    final entries = _paused ?? vehicle.traffic;
    final tx = entries.where((e) => e.dir == TrafficDir.tx).length;
    final rx = entries.where((e) => e.dir == TrafficDir.rx).length;
    final errors = entries.where((e) => e.dir == TrafficDir.error).length;
    final visible = entries.reversed.where((e) =>
        (_direction == null || e.dir == _direction) && e.text.toUpperCase().contains(_query)).take(500).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('Adapter traffic', style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w700))),
          OutlinedButton.icon(
            onPressed: () => setState(() => _paused = _paused == null ? List.of(vehicle.traffic) : null),
            icon: Icon(_paused == null ? Icons.pause : Icons.play_arrow),
            label: Text(_paused == null ? 'Pause view' : 'Resume view'),
          ),
        ]),
        Text('Buffered adapter requests and replies. Raw CAN frames depend on the connected interface.',
            style: TextStyle(color: t.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, children: [
          Chip(label: Text('TX $tx', style: TextStyle(color: t.accent))),
          Chip(label: Text('RX $rx', style: TextStyle(color: t.ok))),
          Chip(label: Text('Errors $errors', style: TextStyle(color: errors > 0 ? t.danger : t.muted))),
          if (_paused != null) Chip(label: Text('View paused', style: TextStyle(color: t.warn))),
        ]),
        const SizedBox(height: 8),
        TextField(onChanged: (v) => setState(() => _query = v.trim().toUpperCase()),
            decoration: const InputDecoration(labelText: 'Filter traffic', prefixIcon: Icon(Icons.search))),
        const SizedBox(height: 8),
        Wrap(spacing: 6, children: [
          for (final d in <TrafficDir?>[null, TrafficDir.tx, TrafficDir.rx, TrafficDir.error])
            ChoiceChip(label: Text(d == null ? 'All' : d.name.toUpperCase()), selected: _direction == d,
                onSelected: (_) => setState(() => _direction = d)),
        ]),
      ])),
      const SizedBox(height: 8),
      Expanded(child: RevCard(child: visible.isEmpty
          ? Center(child: Text('No matching adapter traffic.', style: TextStyle(color: t.muted)))
          : ListView.builder(
              itemCount: visible.length,
              itemBuilder: (context, i) {
                final e = visible[i];
                final color = switch (e.dir) {
                  TrafficDir.tx => t.accent,
                  TrafficDir.rx => t.ok,
                  TrafficDir.error => t.danger,
                  TrafficDir.info => t.muted,
                };
                final time = e.at.toIso8601String().split('T').last;
                return ListTile(
                  dense: true,
                  leading: Text(e.dir.name.toUpperCase(), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                  title: SelectableText(e.text, style: TextStyle(color: t.text, fontFamily: 'monospace')),
                  subtitle: Text(time, style: TextStyle(color: t.muted, fontSize: 11)),
                );
              },
            ))),
    ]);
  }
}
