import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'can_trace_view.dart';
import 'can_traffic_view.dart';
import 'terminal_view.dart';

/// Desktop CAN workspace. The trace viewer and adapter console share one page.
class CanWorkspaceView extends StatefulWidget {
  const CanWorkspaceView({super.key});
  @override
  State<CanWorkspaceView> createState() => _CanWorkspaceViewState();
}

class _CanWorkspaceViewState extends State<CanWorkspaceView> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final vehicle = context.watch<VehicleRepository>();
    final ready = vehicle.adapterReady;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.hub_outlined, color: t.accent, size: 26),
            const SizedBox(width: 10),
            Expanded(child: Text('CAN workspace', style: TextStyle(color: t.text, fontSize: 22, fontWeight: FontWeight.w700))),
            Icon(Icons.circle, size: 10, color: ready ? t.ok : t.muted),
            const SizedBox(width: 6),
            Text(ready ? 'Adapter ready' : 'Offline', style: TextStyle(color: ready ? t.ok : t.muted)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: [
            ChoiceChip(avatar: const Icon(Icons.monitor_heart_outlined, size: 18), label: const Text('Live traffic'),
                selected: _tab == 0, onSelected: (_) => setState(() => _tab = 0)),
            ChoiceChip(avatar: const Icon(Icons.query_stats, size: 18), label: const Text('Trace analysis'),
                selected: _tab == 1, onSelected: (_) => setState(() => _tab = 1)),
            ChoiceChip(avatar: const Icon(Icons.terminal_rounded, size: 18), label: const Text('Adapter console'),
                selected: _tab == 2, onSelected: (_) => setState(() => _tab = 2)),
          ]),
        ])),
        const SizedBox(height: 8),
        Expanded(child: IndexedStack(index: _tab, children: const [CanTrafficView(), CanTraceView(), TerminalView()])),
      ]),
    );
  }
}
