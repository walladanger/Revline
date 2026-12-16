import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/simulator_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connection_stages_view.dart';
import 'simulator_forms.dart';

enum SimulatorSection {
  overview,
  vehicleProfiles,
  ecuModules,
  liveSensors,
  faultInjection,
  adapterEmulator,
  networkServer,
  connectionTests,
  commandConsole,
  testAutomation,
  sessionHistory,
  settings,
}

extension SimulatorSectionX on SimulatorSection {
  String get label => switch (this) {
        SimulatorSection.overview => 'Overview',
        SimulatorSection.vehicleProfiles => 'Vehicle Profiles',
        SimulatorSection.ecuModules => 'ECU Modules',
        SimulatorSection.liveSensors => 'Live Sensors',
        SimulatorSection.faultInjection => 'Fault Injection',
        SimulatorSection.adapterEmulator => 'Adapter Emulator',
        SimulatorSection.networkServer => 'Network Server',
        SimulatorSection.connectionTests => 'Connection Tests',
        SimulatorSection.commandConsole => 'Command Console',
        SimulatorSection.testAutomation => 'Test Automation',
        SimulatorSection.sessionHistory => 'Session History',
        SimulatorSection.settings => 'Settings',
      };

  IconData get icon => switch (this) {
        SimulatorSection.overview => Icons.dashboard_outlined,
        SimulatorSection.vehicleProfiles => Icons.directions_car_outlined,
        SimulatorSection.ecuModules => Icons.memory_outlined,
        SimulatorSection.liveSensors => Icons.sensors_outlined,
        SimulatorSection.faultInjection => Icons.report_problem_outlined,
        SimulatorSection.adapterEmulator => Icons.settings_input_antenna_outlined,
        SimulatorSection.networkServer => Icons.lan_outlined,
        SimulatorSection.connectionTests => Icons.fact_check_outlined,
        SimulatorSection.commandConsole => Icons.terminal_outlined,
        SimulatorSection.testAutomation => Icons.playlist_play_rounded,
        SimulatorSection.sessionHistory => Icons.history_rounded,
        SimulatorSection.settings => Icons.tune_rounded,
      };
}

String _clock(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  String three(int n) => n.toString().padLeft(3, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${three(t.millisecond)}';
}

String _dateTime(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} ${_clock(t)}';

/// Persistent status strip shown in the existing shell header whenever the
/// simulator session, handshake or TCP endpoint is active. Navigation away from
/// the simulator keeps this visible and the session state preserved.
class SimulatorSessionBar extends StatelessWidget {
  const SimulatorSessionBar({super.key, required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    if (!repo.hasActiveWork) return const SizedBox.shrink();
    final t = context.rev;
    final parts = <String>[
      if (repo.sessionActive) 'simulator session active',
      if (repo.connectionRunning) 'handshake running',
      if (repo.serverRunning) 'TCP ${repo.currentBind}:${repo.currentPort}${repo.lanExposureWarning ? ' (LAN exposed)' : ' (loopback)'}',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Container(
        key: const ValueKey('sim-active-bar'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: t.warn.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(t.radius * 0.5),
          border: Border.all(color: t.warn.withValues(alpha: 0.75)),
        ),
        child: Row(children: [
          Icon(Icons.science_rounded, color: t.warn, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'SIMULATED SESSION ACTIVE — NOT REAL VEHICLE HARDWARE · ${parts.join(' · ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.warn, fontWeight: FontWeight.w700, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('sim-stop-global'),
            onPressed: () async => repo.stopSession(emergency: true),
            style: OutlinedButton.styleFrom(
              foregroundColor: t.warn,
              side: BorderSide(color: t.warn.withValues(alpha: 0.8)),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Stop', style: TextStyle(fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}

/// Native desktop Vehicle Simulator workspace. It reuses Revline tokens,
/// cards, glass bars and the #30 eight-stage connection checklist; there is no
/// separate window, app, palette or installer.
class SimulatorView extends StatefulWidget {
  const SimulatorView({super.key});

  @override
  State<SimulatorView> createState() => _SimulatorViewState();
}

class _SimulatorViewState extends State<SimulatorView> {
  SimulatorSection _section = SimulatorSection.overview;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _selectSection(SimulatorSection s) {
    setState(() => _section = s);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = context.watch<SimulatorRepository?>();
    if (repo == null) {
      return const EmptyState(
        icon: Icons.science_outlined,
        title: 'Vehicle Simulator unavailable',
        body: 'The simulator provider is not attached to this app shell.',
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 960;
      final content = _sectionBody(repo);
      final nav = _SimNav(
        wide: wide,
        selected: _section,
        onSelect: _selectSection,
      );
      return ListView(
        controller: _scroll,
        padding: underBars(context, const EdgeInsets.fromLTRB(16, 0, 16, 32)),
        children: [
          _workspaceHeader(context, t, repo),
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 222, child: nav),
              const SizedBox(width: 16),
              Expanded(child: content),
            ])
          else ...[
            nav,
            const SizedBox(height: 8),
            content,
          ],
        ],
      );
    });
  }

  Widget _workspaceHeader(BuildContext context, RevTokens t, SimulatorRepository repo) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RevCard(
        key: const ValueKey('sim-workspace-header'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SimulatedConnectionBanner(),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Vehicle Simulator', style: TextStyle(color: t.text, fontWeight: FontWeight.w800, fontSize: 22)),
                const SizedBox(height: 3),
                Text('Synthetic workspace inside Revline desktop — not real vehicle hardware or hardware validation.',
                    style: TextStyle(color: t.muted, height: 1.35)),
              ]),
            ),
            const SizedBox(width: 8),
            Pill(
              key: const ValueKey('sim-session-pill'),
              label: repo.sessionActive ? 'SESSION ACTIVE' : 'IDLE',
              icon: Icons.science_rounded,
              color: repo.sessionActive ? t.warn : t.muted,
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (!repo.sessionActive)
              FilledButton.icon(
                key: const ValueKey('sim-start-session'),
                onPressed: repo.startSession,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Start simulated session'),
              )
            else
              OutlinedButton.icon(
                key: const ValueKey('sim-stop-session'),
                onPressed: () async => repo.stopSession(emergency: false),
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('Stop simulated session'),
              ),
            FilledButton.icon(
              key: const ValueKey('sim-run-handshake'),
              onPressed: repo.connectionRunning ? null : () async => repo.runConnectionTest(),
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: const Text('Run 8-stage handshake'),
            ),
            if (repo.connectionRunning)
              OutlinedButton.icon(
                key: const ValueKey('sim-cancel-handshake'),
                onPressed: () async => repo.cancelConnectionTest(),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('Cancel'),
              ),
            OutlinedButton.icon(
              key: const ValueKey('sim-emergency-stop'),
              onPressed: () async => repo.stopSession(emergency: true),
              icon: const Icon(Icons.emergency_rounded, size: 18),
              label: const Text('Emergency stop'),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _sectionBody(SimulatorRepository repo) => switch (_section) {
        SimulatorSection.overview => _OverviewPanel(repo: repo),
        SimulatorSection.vehicleProfiles => SimulatorProfilesPanel(repo: repo),
        SimulatorSection.ecuModules => SimulatorEcuPanel(repo: repo),
        SimulatorSection.liveSensors => SimulatorSensorsPanel(repo: repo),
        SimulatorSection.faultInjection => SimulatorFaultsPanel(repo: repo),
        SimulatorSection.adapterEmulator => SimulatorAdapterPanel(repo: repo),
        SimulatorSection.networkServer => _NetworkPanel(repo: repo),
        SimulatorSection.connectionTests => _ConnectionTestsPanel(repo: repo),
        SimulatorSection.commandConsole => _ConsolePanel(repo: repo),
        SimulatorSection.testAutomation => SimulatorAutomationPanel(repo: repo),
        SimulatorSection.sessionHistory => _HistoryPanel(repo: repo),
        SimulatorSection.settings => _SettingsPanel(repo: repo),
      };
}

class _SimNav extends StatelessWidget {
  const _SimNav({required this.wide, required this.selected, required this.onSelect});
  final bool wide;
  final SimulatorSection selected;
  final ValueChanged<SimulatorSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    if (!wide) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final s in SimulatorSection.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('sim-nav-${s.name}'),
                avatar: Icon(s.icon, size: 16, color: s == selected ? t.selection : t.muted),
                label: Text(s.label),
                selected: s == selected,
                onSelected: (_) => onSelect(s),
              ),
            ),
        ]),
      );
    }
    return RevCard(
      padding: const EdgeInsets.all(8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Text('Simulator sections', style: t.labelStyle.copyWith(fontSize: 12, fontWeight: FontWeight.w700)),
        ),
        for (final s in SimulatorSection.values)
          InkWell(
            key: ValueKey('sim-nav-${s.name}'),
            borderRadius: BorderRadius.circular(t.radius * 0.45),
            onTap: () => onSelect(s),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              decoration: BoxDecoration(
                color: s == selected ? t.selection.withValues(alpha: 0.12) : Colors.transparent,
                borderRadius: BorderRadius.circular(t.radius * 0.45),
                border: s == selected ? Border.all(color: t.selection.withValues(alpha: 0.55)) : null,
              ),
              child: Row(children: [
                Icon(s.icon, size: 18, color: s == selected ? t.selection : t.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.label,
                    style: TextStyle(color: s == selected ? t.selection : t.text, fontWeight: s == selected ? FontWeight.w700 : FontWeight.w500, fontSize: 13.5),
                  ),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.title, required this.value, required this.sub});
  final String title;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return SizedBox(
      width: 218,
      child: RevCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.label(title), style: t.labelStyle.copyWith(fontSize: 11.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          Text(value, style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 14.5)),
          const SizedBox(height: 3),
          Text(sub, style: TextStyle(color: t.muted, fontSize: 12, height: 1.3)),
        ]),
      ),
    );
  }
}

class _OverviewPanel extends StatelessWidget {
  const _OverviewPanel({required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final snap = repo.lastSnapshot;
    final run = repo.lastRun;
    final enabled = repo.profile.modules.where((m) => m.enabled).length;
    final failed = snap?.failedCount ?? 0;
    return Column(key: const ValueKey('sim-section-overview'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Overview'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _StatCard(title: 'Synthetic profile', value: repo.profile.name, sub: 'Synthetic · not hardware-verified'),
        _StatCard(
          title: 'ECU modules',
          value: '$enabled/${repo.profile.modules.length} enabled',
          sub: '${repo.supportedPids.length} supported PIDs',
        ),
        _StatCard(
          title: 'Session',
          value: repo.sessionActive ? 'ACTIVE' : 'IDLE',
          sub: 'Preserved across navigation; stop shuts down safely',
        ),
        _StatCard(
          title: 'Network server',
          value: repo.serverRunning ? '${repo.currentBind}:${repo.currentPort}' : 'Stopped',
          sub: repo.serverRunning
              ? (repo.lanExposureWarning ? 'LAN exposed — private network only' : 'Loopback only — no LAN/WAN')
              : 'Default 127.0.0.1:35000 · one client',
        ),
        _StatCard(
          title: 'Connection test',
          value: snap == null ? 'Not run' : '${snap.passedCount}/${snap.stages.length} passed${failed > 0 ? ' · $failed failed' : ''}',
          sub: snap == null ? 'Simulated 8-stage handshake' : 'Attempt ${snap.attemptId}${snap.isReconnect ? ' · reconnect' : ''} · SIMULATED',
        ),
        _StatCard(
          title: 'Scenario runner',
          value: run == null ? 'Not run' : run.summary,
          sub: run == null ? 'Default scenario ready in Test Automation' : (run.passed ? 'PASS · synthetic result' : 'FAIL · inspect results'),
        ),
      ]),
      const SizedBox(height: 10),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Built-in guardrails', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          for (final line in const [
            'Synthetic profiles only — this workspace is never hardware-verified evidence.',
            'Runs permanently inside the existing Revline desktop shell; no separate app, window or installer.',
            'In-process transport + opt-in LAN TCP endpoint, loopback 127.0.0.1 by default, one client by default.',
            'No WAN/public/all-interface bind, no forwarding to a physical vehicle, no real ECU writes.',
            'Simulated connections are labelled SIMULATED / DEMO across the #30 eight-stage UI and diagnostics.',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.verified_user_outlined, color: t.accent, size: 16),
                const SizedBox(width: 7),
                Expanded(child: Text(line, style: TextStyle(color: t.muted, fontSize: 13, height: 1.35))),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        key: const ValueKey('sim-overview-events'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Recent simulator stage events', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          if (repo.stageLog.isEmpty)
            Text('No simulator events yet. Start a session or run the synthetic handshake.',
                style: TextStyle(color: t.muted, fontSize: 13))
          else
            for (final e in repo.stageLog.reversed.take(6))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${_clock(e.at)} · attempt ${e.attemptId} · ${e.stageId.order}. ${e.stageId.title} · ${e.status.label} — ${e.summary}',
                  style: TextStyle(color: t.muted, fontSize: 12, fontFamily: 'monospace', height: 1.35),
                ),
              ),
        ]),
      ),
    ]);
  }
}

class _ConnectionTestsPanel extends StatelessWidget {
  const _ConnectionTestsPanel({required this.repo});
  final SimulatorRepository repo;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: repo.connectionDiagnostics()));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Simulated connection diagnostics copied (VIN redacted)')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final snap = repo.lastSnapshot;
    return Column(key: const ValueKey('sim-section-connectionTests'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Connection tests'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text('Synthetic handshake via real ELM parser (#30 8-stage contract)',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
            ),
            if (repo.connectionRunning)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 8),
          Text('Runs ObdClient + ElmSession against the in-process synthetic transport. '
              'Every stage event is timestamped at a real operation boundary; no timer/scripted progress. '
              'Simulated connections never represent physical vehicle validation.',
              style: TextStyle(color: t.muted, fontSize: 13, height: 1.4)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              key: const ValueKey('sim-conn-run'),
              onPressed: repo.connectionRunning ? null : () async => repo.runConnectionTest(),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Run local handshake'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('sim-conn-reconnect'),
              onPressed: repo.connectionRunning ? null : () async => repo.runConnectionTest(reconnect: true),
              icon: const Icon(Icons.replay_rounded, size: 18),
              label: const Text('Reconnect test'),
            ),
            if (repo.connectionRunning)
              OutlinedButton.icon(
                key: const ValueKey('sim-conn-cancel'),
                onPressed: () async => repo.cancelConnectionTest(),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('Cancel'),
              ),
            OutlinedButton.icon(
              key: const ValueKey('sim-conn-copy'),
              onPressed: snap == null ? null : () => _copy(context),
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copy diagnostics'),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      if (snap == null)
        RevCard(child: Text('No simulated handshake yet. Tap Run local handshake.', style: TextStyle(color: t.muted)))
      else ...[
        RevCard(
          key: const ValueKey('sim-connection-summary'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              Pill(label: snap.isSimulated ? 'SIMULATED' : 'NOT SIMULATED', color: snap.isSimulated ? t.warn : t.danger, icon: Icons.science_rounded),
              Pill(label: 'Attempt ${snap.attemptId}${snap.isReconnect ? ' · reconnect' : ''}', color: t.accent),
              Pill(label: '${snap.passedCount}/${snap.stages.length} passed', color: snap.failedCount > 0 ? t.danger : t.ok),
              if (snap.failedCount > 0) Pill(label: '${snap.failedCount} failed', color: t.danger),
            ]),
            const SizedBox(height: 8),
            Text(
              'SIMULATED / NOT REAL VEHICLE HARDWARE — ${snap.confirmedProtocol ?? 'protocol not confirmed'}',
              style: TextStyle(color: t.warn, fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            ConnectionStagesChecklist(snapshot: snap),
          ]),
        ),
        const SizedBox(height: 10),
        RevCard(
          key: const ValueKey('sim-stage-events'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Timestamped stage events', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 8),
            if (repo.stageLog.isEmpty)
              Text('Stage events will appear as the synthetic handshake runs.', style: TextStyle(color: t.muted))
            else
              for (final e in repo.stageLog.reversed.take(40))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${_clock(e.at)} · attempt ${e.attemptId} · ${e.stageId.order}. ${e.stageId.title} · ${e.status.label} — ${e.summary}',
                    style: TextStyle(color: e.status == HandshakeStageStatus.failed ? t.danger : t.muted, fontSize: 12, fontFamily: 'monospace', height: 1.35),
                  ),
                ),
          ]),
        ),
      ],
    ]);
  }
}

class _NetworkPanel extends StatefulWidget {
  const _NetworkPanel({required this.repo});
  final SimulatorRepository repo;

  @override
  State<_NetworkPanel> createState() => _NetworkPanelState();
}

class _NetworkPanelState extends State<_NetworkPanel> {
  late final TextEditingController _bind;
  late final TextEditingController _port;
  late bool _multiple;

  @override
  void initState() {
    super.initState();
    _bind = TextEditingController(text: widget.repo.serverBind);
    _port = TextEditingController(text: '${widget.repo.serverPort}');
    _multiple = widget.repo.allowMultipleClients;
  }

  @override
  void dispose() {
    _bind.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final port = int.tryParse(_port.text.trim()) ?? 35000;
    setState(() => _multiple = widget.repo.allowMultipleClients);
    await widget.repo.startServer(bindAddress: _bind.text, port: port, allowMultiple: _multiple);
    if (!mounted) return;
    setState(() {
      if (widget.repo.serverRunning) {
        _bind.text = widget.repo.currentBind;
        _port.text = '${widget.repo.currentPort}';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = widget.repo;
    final clients = repo.clients;
    final activeClients = clients.where((c) => c.active).length;
    return Column(key: const ValueKey('sim-section-networkServer'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Network server'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Opt-in LAN TCP ELM-compatible endpoint', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 6),
          Text('For physical Android Revline testing on the same private network. Synthetic responses only; '
              'no forwarding to a physical vehicle and no WAN/public bind.',
              style: TextStyle(color: t.muted, fontSize: 13, height: 1.4)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: const ValueKey('sim-server-bind'),
                controller: _bind,
                enabled: !repo.serverRunning,
                onChanged: (v) => repo.setServerConfig(bindAddress: v),
                decoration: const InputDecoration(labelText: 'Bind address (default 127.0.0.1)', isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: TextField(
                key: const ValueKey('sim-server-port'),
                controller: _port,
                enabled: !repo.serverRunning,
                keyboardType: TextInputType.number,
                onChanged: (v) => repo.setServerConfig(port: int.tryParse(v) ?? 35000),
                decoration: const InputDecoration(labelText: 'Port', isDense: true),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          SwitchListTile(
            key: const ValueKey('sim-server-single-client'),
            contentPadding: EdgeInsets.zero,
            title: Text('One client at a time (default)', style: TextStyle(color: t.text)),
            subtitle: Text('Extra clients are rejected with SIMULATOR BUSY', style: TextStyle(color: t.muted)),
            value: !_multiple,
            onChanged: repo.serverRunning
                ? null
                : (v) {
                    setState(() => _multiple = !v);
                    repo.setServerConfig(allowMultiple: _multiple);
                  },
          ),
          if (repo.lanExposureWarning)
            Container(
              key: const ValueKey('sim-lan-warning'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: t.warn.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(t.radius * 0.5),
                border: Border.all(color: t.warn.withValues(alpha: 0.8)),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.warning_amber_rounded, color: t.warn, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'LAN EXPOSURE WARNING — binding to ${repo.currentBind} lets other devices on this private LAN connect. '
                    'This is a synthetic simulator only: never forward it to a physical vehicle or expose it to WAN/public networks.',
                    style: TextStyle(color: t.warn, fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.35),
                  ),
                ),
              ]),
            )
          else
            Padding(
              key: const ValueKey('sim-loopback-note'),
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Loopback only (${repo.serverBind}) — no LAN/WAN exposure.', style: TextStyle(color: t.ok, fontWeight: FontWeight.w600, fontSize: 12.5)),
            ),
          if (repo.bindProblem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(repo.bindProblem!, key: const ValueKey('sim-bind-problem'), style: TextStyle(color: t.danger, fontSize: 12.5)),
            ),
          if (repo.serverError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(repo.serverError!, key: const ValueKey('sim-server-error'), style: TextStyle(color: t.danger, fontSize: 12.5)),
            ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              key: const ValueKey('sim-server-start'),
              onPressed: repo.serverRunning ? null : _start,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Start TCP endpoint'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('sim-server-stop'),
              onPressed: repo.serverRunning ? () async => repo.stopServer() : null,
              icon: const Icon(Icons.stop_circle_outlined, size: 18),
              label: const Text('Stop server'),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        key: const ValueKey('sim-server-status'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Server status', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          _kv(t, 'State', repo.serverRunning ? 'RUNNING (SIMULATED)' : 'Stopped'),
          _kv(t, 'Bind', '${repo.currentBind}:${repo.currentPort}'),
          _kv(t, 'Mode', repo.effectiveAllowMultiple ? 'multiple clients' : 'one client at a time'),
          _kv(t, 'Active clients', '$activeClients · rejected ${repo.rejectedClients}'),
          _kv(t, 'Exposure', repo.lanExposureWarning ? 'private LAN — warning shown' : 'loopback only'),
          const SizedBox(height: 8),
          Text('Android test: open Revline → Connect → Wi-Fi → address ${repo.serverRunning ? (repo.lanExposureWarning ? repo.currentBind : '127.0.0.1') : '127.0.0.1'} '
              'and port ${repo.currentPort}. The endpoint identifies as “ELM327 v2.2 SIMULATOR” and the app labels it SIMULATED.',
              style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4)),
        ]),
      ),
      const SectionLabel('Client/session monitor'),
      if (clients.isEmpty)
        RevCard(key: const ValueKey('sim-clients-empty'), child: Text('No TCP clients yet.', style: TextStyle(color: t.muted)))
      else
        for (final c in clients.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: RevCard(
              key: ValueKey('sim-client-${c.id}'),
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(c.active ? Icons.link_rounded : Icons.link_off_rounded, color: c.active ? t.ok : t.muted, size: 18),
                  const SizedBox(width: 6),
                  Expanded(child: Text('Client ${c.id} · ${c.remoteAddress}', style: TextStyle(color: t.text, fontWeight: FontWeight.w700))),
                  Pill(label: c.active ? 'CONNECTED' : 'CLOSED', color: c.active ? t.ok : t.muted),
                ]),
                const SizedBox(height: 5),
                Text('Connected ${_dateTime(c.connectedAt)}${c.disconnectedAt == null ? '' : ' · closed ${_dateTime(c.disconnectedAt!)}'}',
                    style: TextStyle(color: t.muted, fontSize: 12)),
                Text('Commands: ${c.commands}${c.lastCommand.isEmpty ? '' : ' · last: ${c.lastCommand}'}',
                    style: TextStyle(color: t.muted, fontSize: 12)),
              ]),
            ),
          ),
    ]);
  }
}

Widget _kv(RevTokens t, String key, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 120, child: Text(key, style: TextStyle(color: t.muted, fontSize: 12.5))),
        Expanded(child: Text(value, style: TextStyle(color: t.text, fontSize: 13, fontWeight: FontWeight.w500))),
      ]),
    );

class _ConsolePanel extends StatefulWidget {
  const _ConsolePanel({required this.repo});
  final SimulatorRepository repo;

  @override
  State<_ConsolePanel> createState() => _ConsolePanelState();
}

class _ConsolePanelState extends State<_ConsolePanel> {
  final _cmd = TextEditingController();
  String? _last;

  @override
  void dispose() {
    _cmd.dispose();
    super.dispose();
  }

  void _send([String? command]) {
    final cmd = (command ?? _cmd.text).trim();
    if (cmd.isEmpty) return;
    final reply = widget.repo.sendConsole(cmd);
    if (command == null) _cmd.clear();
    setState(() => _last = '$cmd → $reply');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final repo = widget.repo;
    final entries = repo.traffic.reversed.take(100).toList();
    final mono = TextStyle(fontFamily: 'monospace', fontSize: 12, color: t.text, height: 1.35);
    return Column(key: const ValueKey('sim-section-commandConsole'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Command console'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Raw ELM/OBD console against the synthetic emulator', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                key: const ValueKey('sim-console-input'),
                controller: _cmd,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(labelText: 'Command (e.g. ATI, 0100, 010C, 0902)', isDense: true),
                style: TextStyle(fontFamily: 'monospace', color: t.text),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('sim-console-send'),
              onPressed: () => _send(),
              child: const Text('Send'),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final q in const ['ATZ', 'ATI', 'ATRV', 'ATDPN', '0100', '010C', '0902'])
              ActionChip(
                key: ValueKey('sim-console-quick-$q'),
                label: Text(q),
                onPressed: () => _send(q),
              ),
          ]),
          if (_last != null) ...[
            const SizedBox(height: 8),
            Text(_last!, key: const ValueKey('sim-console-last'), style: mono),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        key: const ValueKey('sim-console-trace'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('TX/RX console (${repo.traffic.length} entries)', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15))),
            TextButton.icon(
              key: const ValueKey('sim-console-clear'),
              onPressed: repo.traffic.isEmpty ? null : repo.clearTrace,
              icon: const Icon(Icons.clear_all_rounded, size: 18),
              label: const Text('Clear'),
            ),
          ]),
          const SizedBox(height: 6),
          if (entries.isEmpty)
            Text('No traces yet. Send a command or run a handshake.', style: TextStyle(color: t.muted, fontSize: 13))
          else
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${_clock(e.at)}  ${e.direction.padRight(2)}  [${e.source}${e.attemptId == null ? '' : ' · attempt ${e.attemptId}'}]  ${e.text}',
                  key: ValueKey('sim-trace-${e.seq}'),
                  style: mono.copyWith(color: e.direction == 'TX' ? t.accent : t.text),
                ),
              ),
        ]),
      ),
    ]);
  }
}

class _HistoryPanel extends StatelessWidget {
  const _HistoryPanel({required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final entries = repo.history.reversed.toList();
    return Column(key: const ValueKey('sim-section-sessionHistory'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('Session history', trailing: TextButton(
        key: const ValueKey('sim-history-clear'),
        onPressed: entries.isEmpty ? null : repo.clearHistory,
        child: const Text('Clear history'),
      )),
      if (entries.isEmpty)
        RevCard(child: Text('No simulator session history yet. Start/stop a session, run a handshake or run a scenario.',
            style: TextStyle(color: t.muted)))
      else
        for (final h in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: RevCard(
              key: ValueKey('sim-history-${h.id}'),
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Pill(label: h.kind.toUpperCase(), color: h.passed == false ? t.danger : t.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(h.summary, style: TextStyle(color: t.text, fontWeight: FontWeight.w600))),
                ]),
                const SizedBox(height: 5),
                Text('${_dateTime(h.startedAt)} → ${_dateTime(h.endedAt)} · seed ${h.seed} · commands ${h.commands}'
                    '${h.attemptId == null ? '' : ' · attempt ${h.attemptId}'}'
                    '${h.passed == null ? '' : ' · ${h.passed! ? 'PASS' : 'FAIL'}'}',
                    style: TextStyle(color: t.muted, fontSize: 12)),
              ]),
            ),
          ),
    ]);
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({required this.repo});
  final SimulatorRepository repo;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Column(key: const ValueKey('sim-section-settings'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Simulator settings'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Repeatable seed', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
                Text('Resets the deterministic fault generator. Scenario runs reload this seed.',
                    style: TextStyle(color: t.muted, fontSize: 12.5)),
              ]),
            ),
            SimNumField(
              value: repo.seed.toDouble(),
              width: 130,
              fieldKey: const ValueKey('sim-settings-seed'),
              applyKey: const ValueKey('sim-settings-seed-apply'),
              onSubmitted: (v) => repo.setSeed(v.round()),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Synthetic-only safety', style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Not hardware-verified. No physical vehicle forwarding, no real ECU writes, loopback 127.0.0.1 default, '
              'one client by default, WAN/public/all-interface binds rejected. Active sessions stay visible in the shell '
              'header across navigation and are shut down safely when Revline exits.',
              style: TextStyle(color: t.muted, fontSize: 13, height: 1.4)),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            key: const ValueKey('sim-settings-reset'),
            onPressed: () async => repo.resetSimulator(),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset simulator to defaults'),
          ),
          FilledButton.icon(
            key: const ValueKey('sim-settings-emergency'),
            onPressed: () async => repo.stopSession(emergency: true),
            icon: const Icon(Icons.emergency_rounded, size: 18),
            label: const Text('Emergency stop'),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      RevCard(
        child: Text('Theme: this workspace uses the live Revline tokens, cards, glass bars, typography and icons. '
            'Change style presets in Settings → Style and return — no independent simulator palette is applied.',
            style: TextStyle(color: t.muted, fontSize: 13, height: 1.4)),
      ),
    ]);
  }
}
