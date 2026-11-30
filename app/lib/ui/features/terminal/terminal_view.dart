import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

class TerminalView extends StatefulWidget {
  const TerminalView({super.key});
  @override
  State<TerminalView> createState() => _TerminalViewState();
}

class _TerminalViewState extends State<TerminalView> {
  final _c = TextEditingController();
  final _scroll = ScrollController();
  final _history = <String>[];
  bool _showPolling = false;

  static const quick = ['ATI', 'AT@1', 'ATRV', 'ATDP', 'ATDPN', '0100', '010C', '0105', '03', '07', '0902', '0101'];

  Future<void> _send(VehicleRepository v, String cmd) async {
    cmd = cmd.trim();
    if (cmd.isEmpty) return;
    _history.remove(cmd);
    _history.insert(0, cmd);
    _c.clear();
    setState(() => _showPolling = true);
    await v.sendRaw(cmd);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 13, color: t.text, height: 1.35);
    // Hide the live-poll chatter unless asked, so manual commands stand out.
    final pollRe = RegExp(r'^01[0-9A-F]{2,12}$|^ATRV$');
    final entries = v.traffic.where((e) => _showPolling || !(e.dir == TrafficDir.tx && pollRe.hasMatch(e.text))).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(v.adapterReady ? 'Raw ELM327 console' : 'Connect to use the console', style: TextStyle(color: t.muted))),
          Text('Show polling', style: TextStyle(color: t.muted, fontSize: 12)),
          Switch(value: _showPolling, onChanged: (x) => setState(() => _showPolling = x)),
        ]),
        const SizedBox(height: 8),
        Expanded(
          child: RevCard(
            padding: const EdgeInsets.all(12),
            child: entries.isEmpty
                ? Center(child: Text('No traffic yet.', style: TextStyle(color: t.muted)))
                : ListView.builder(
                    controller: _scroll,
                    itemCount: entries.length > 400 ? 400 : entries.length,
                    itemBuilder: (_, i) {
                      final e = entries[entries.length - (entries.length > 400 ? 400 : entries.length) + i];
                      final (prefix, color) = switch (e.dir) {
                        TrafficDir.tx => ('> ', t.accent),
                        TrafficDir.rx => ('< ', t.text),
                        TrafficDir.info => ('# ', t.muted),
                        TrafficDir.error => ('! ', t.danger),
                      };
                      return SelectableText('$prefix${e.text}', style: mono.copyWith(color: color));
                    },
                  ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 36,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final q in quick)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(label: Text(q, style: const TextStyle(fontFamily: 'monospace')), onPressed: v.adapterReady ? () => _send(v, q) : null),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _c,
              enabled: v.adapterReady,
              style: mono,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'AT command or OBD request, e.g. 010C', isDense: true),
              onSubmitted: (x) => _send(v, x),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: v.adapterReady ? () => _send(v, _c.text) : null, child: const Text('Send')),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Commands go to the adapter exactly as typed. Avoid ATZ/ATSP while live data is running.',
              style: TextStyle(color: t.muted, fontSize: 11)),
        ),
      ]),
    );
  }
}
