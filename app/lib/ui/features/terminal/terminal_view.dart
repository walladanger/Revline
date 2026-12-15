import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/models/terminal_traffic.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/drives/drive_io.dart' show isDesktopPlatform;
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'presets.dart';
import 'can_trace_view.dart';

/// The raw ELM327 console. Commands go to the adapter exactly as typed. The
/// command palette (Presets) carries the full ELM327 + VW command set, each
/// with an explanation, and the service-capture walks. Write / session /
/// security commands are gated behind a one-time acknowledgement.
class TerminalView extends StatefulWidget {
  const TerminalView({super.key});

  @override
  State<TerminalView> createState() => _TerminalViewState();
}

class _TerminalViewState extends State<TerminalView> {
  static const _ackKey = 'terminalWriteAcknowledged';

  final _c = TextEditingController();
  final _scroll = ScrollController();
  final _history = <String>[];
  bool _showPolling = false;
  bool _acknowledged = false;
  String? _explain;

  @override
  void initState() {
    super.initState();
    _loadAck();
  }

  Future<void> _loadAck() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _acknowledged = prefs.getBool(_ackKey) ?? false);
  }

  /// True once the dangerous commands have been acknowledged (one-time, saved).
  Future<bool> _ensureAck() async {
    if (_acknowledged) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('These commands change the car'),
        content: const Text(
          'Write, session and security-access commands can alter the car: '
          'clear fault codes, reset service reminders, run routines, unlock '
          'modules. Revline sends them exactly as written. Only continue if '
          'you know the car and the command.\n\n'
          'This confirmation is remembered.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('I understand — enable'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _acknowledged = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_ackKey, true);
    }
    return _acknowledged;
  }

  Future<void> _send(VehicleRepository v, String cmd, String? explanation) async {
    cmd = cmd.trim();
    if (cmd.isEmpty) return;
    _history.remove(cmd);
    _history.insert(0, cmd);
    _c.clear();
    // Typed commands always show (they're tagged manual), so sending leaves
    // the Show polling switch where the user put it.
    if (explanation != null) setState(() => _explain = explanation);
    await v.sendRaw(cmd);
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _runSequence(VehicleRepository v, TerminalSequence seq) async {
    if (seq.dangerous && !await _ensureAck()) return;
    for (final step in seq.steps) {
      await v.sendRaw(step.command);
      if (!mounted) return;
      setState(() => _explain = '${step.command} — ${step.explanation}');
    }
  }

  Future<void> _save(VehicleRepository v) async {
    final path = await v.saveTranscript();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (path == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Nothing captured yet — send some commands first.')));
      return;
    }
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text('Transcript saved: $path'),
      action: SnackBarAction(
        label: 'Share',
        onPressed: () => SharePlus.instance.share(ShareParams(files: [XFile(path)])),
      ),
    ));
  }

  Future<void> _openPresets(VehicleRepository v) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _PresetsSheet(
        enabled: v.adapterReady,
        onCommand: (cmd) => _send(v, cmd.command, '${cmd.command} — ${cmd.explanation}'),
        onSequence: (seq) => _runSequence(v, seq),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 13, color: t.text, height: 1.35);
    // Hide the live-poll chatter (requests and replies) unless asked, so typed
    // commands stand out.
    final entries = visibleTraffic(v.traffic, showPolling: _showPolling);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(v.adapterReady ? 'Raw ELM327 console' : 'Connect to use the console', style: TextStyle(color: t.muted))),
          if (isDesktopPlatform)
            IconButton(
              tooltip: 'Analyze saved CAN trace',
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CanTraceView())),
              icon: const Icon(Icons.query_stats),
            ),
          IconButton(
            tooltip: 'Save transcript',
            onPressed: v.adapterReady ? () => _save(v) : null,
            icon: const Icon(Icons.save_outlined),
          ),
          IconButton(
            tooltip: 'Clear transcript',
            onPressed: () => setState(v.clearTranscript),
            icon: const Icon(Icons.clear_all),
          ),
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
        if (_explain != null) ...[
          const SizedBox(height: 8),
          Text(_explain!, style: TextStyle(color: t.muted, fontSize: 12, fontFamily: 'monospace')),
        ],
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _c,
              enabled: v.adapterReady,
              style: mono,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'AT command or OBD request, e.g. 010C', isDense: true),
              onSubmitted: (x) => _send(v, x, null),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: v.adapterReady ? () => _send(v, _c.text, null) : null, child: const Text('Send')),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          OutlinedButton(
            onPressed: v.adapterReady ? () => _openPresets(v) : null,
            child: const Text('Presets…'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Commands go to the adapter exactly as typed. Avoid ATZ/ATSP while live data is running.',
                style: TextStyle(color: t.muted, fontSize: 11)),
          ),
        ]),
      ]),
    );
  }
}

/// The command palette: every preset grouped with its explanation, plus the
/// service-capture walks. Tapping sends; the explanation shows under the title.
class _PresetsSheet extends StatefulWidget {
  const _PresetsSheet({required this.enabled, required this.onCommand, required this.onSequence});

  final bool enabled;
  final void Function(TerminalCommand cmd) onCommand;
  final void Function(TerminalSequence seq) onSequence;

  @override
  State<_PresetsSheet> createState() => _PresetsSheetState();
}

class _PresetsSheetState extends State<_PresetsSheet> {
  String? _explain;

  void _run(Object what) {
    setState(() {
      if (what is TerminalCommand) {
        _explain = '${what.command} — ${what.explanation}';
      } else if (what is TerminalSequence) {
        _explain = '${what.title}: ${what.steps.map((s) => s.command).join(' → ')}';
      }
    });
    if (what is TerminalCommand) {
      widget.onCommand(what);
    } else if (what is TerminalSequence) {
      widget.onSequence(what);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: t.text);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_explain != null) ...[
            Text(_explain!, style: TextStyle(color: t.muted, fontSize: 13)),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: ListView(children: [
              for (final g in terminalGroups) ...[
                SectionLabel(g.name),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final p in g.commands)
                    ActionChip(
                      label: Text(p.command, style: mono),
                      onPressed: widget.enabled ? () => _run(p) : null,
                      tooltip: p.explanation,
                    ),
                ]),
              ],
              const SectionLabel('Service captures'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final s in terminalSequences)
                  ActionChip(
                    label: Text(s.title),
                    onPressed: widget.enabled ? () => _run(s) : null,
                    tooltip: s.steps.map((st) => st.command).join(' → '),
                  ),
              ]),
              const SizedBox(height: 12),
              Text('Tap a command to send it; the explanation shows above. Write, session and '
                  'security commands ask for confirmation first. Walk a "Service capture", then '
                  'Save transcript and feed it to capture_to_procedure.py.',
                  style: TextStyle(color: t.muted, fontSize: 11, height: 1.4)),
              const SizedBox(height: 12),
            ]),
          ),
        ]),
      ),
    );
  }
}
