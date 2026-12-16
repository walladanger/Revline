import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/units.dart';
import '../../core/widgets/gauges.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connect_sheet.dart';
import '../connect/last_adapter.dart';
import 'hud_view.dart';
import 'pack_live_view.dart';
import 'signal_overview.dart';
import 'telemetry_picker.dart';
import 'trip_view.dart';

enum LiveTab { gauges, all, trip, pack }

GaugeData gaugeData(PidDef p, VehicleRepository v, Units u, RevTokens t) {
  final raw = v.values[p.pid];
  return GaugeData(
    label: p.label,
    unit: u.unit(p),
    min: u.min(p),
    max: u.max(p),
    value: raw == null ? null : u.convert(p, raw),
    text: u.format(p, raw),
    warn: u.warn(p),
    lo: v.lows[p.pid] == null ? null : u.convert(p, v.lows[p.pid]!),
    hi: v.highs[p.pid] == null ? null : u.convert(p, v.highs[p.pid]!),
    decimals: u.decimals(p),
    pidTag: isComputedPid(p.pid) ? 'CALC' : '01${p.hex}',
  );
}

class LiveView extends StatefulWidget {
  const LiveView({super.key});
  @override
  State<LiveView> createState() => _LiveViewState();
}

class _LiveViewState extends State<LiveView> {
  LiveTab tab = LiveTab.gauges;
  bool showOverview = false;
  bool get all => tab == LiveTab.all;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    final v = context.watch<VehicleRepository>();
    final u = s.unitsHelper;
    v.setWatched({0x0C, ...s.slots.map((x) => x.pid)});

    if (v.state == ConnState.idle || v.state == ConnState.failed) {
      return EmptyState(
        icon: Icons.speed_rounded,
        title: v.state == ConnState.failed ? 'Couldn’t connect' : 'No adapter connected',
        body: v.state == ConnState.failed
            ? (v.error ?? 'Check the adapter and ignition, then try again.')
            : 'Plug in an ELM327-compatible OBD2 adapter and turn the ignition on, or try the built-in demo car.',
        action: Column(mainAxisSize: MainAxisSize.min, children: [
          FilledButton.icon(
            onPressed: () => showConnectSheet(context),
            icon: const Icon(Icons.power_settings_new_rounded),
            label: const Text('Connect'),
          ),
          const _ReconnectLast(),
        ]),
      );
    }
    if (v.waitingForCar) {
      return EmptyState(
        icon: Icons.key_rounded,
        title: 'Adapter connected',
        body: v.terminalBus
            ? '${v.info!.protocolText} is selected. Open Diagnostics → Terminal to send commands.'
            : 'The adapter answers, the car does not yet. Turn the ignition on (engine off is fine). '
            'Revline keeps checking and starts as soon as the car replies.'
            '${v.voltage == null ? '' : '\n\nBattery ${v.voltage!.toStringAsFixed(1)} V'}',
        action: OutlinedButton.icon(
          onPressed: () => v.disconnect(reason: DisconnectBy.waitingScreen),
          icon: const Icon(Icons.close_rounded),
          label: const Text('Disconnect'),
        ),
      );
    }
    if (v.state != ConnState.connected && !v.stale) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: t.accent),
          const SizedBox(height: 16),
          Text(v.status, style: TextStyle(color: t.muted)),
        ]),
      );
    }

    final packs = context.watch<PackRepository>();
    final pack = packs.active;
    final year = v.vin == null ? null : decodeVin(v.vin!).modelYear;
    final packRows = [
      for (final r in pack?.data.uds?.livePids ?? const <BrandLivePid>[])
        if (r.appliesTo(year, vin: v.vin)) r,
    ];
    if (tab == LiveTab.pack && packRows.isEmpty) tab = LiveTab.gauges;

    final computed = availableComputed(v.supported);
    final supportedDefs = [...?v.client?.supportedDefs, ...computed];
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / 250).floor().clamp(2, 4);
      return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 24)), children: [
        Row(children: [
          Expanded(
            child: SegmentedButton<LiveTab>(
              showSelectedIcon: c.maxWidth > 520,
              segments: [
                ButtonSegment(value: LiveTab.gauges, label: Text(t.label('Gauges'))),
                ButtonSegment(value: LiveTab.all, label: Text(t.label('All (${supportedDefs.length})'))),
                ButtonSegment(value: LiveTab.trip, label: Text(t.label('Trip'))),
                if (packRows.isNotEmpty) ButtonSegment(value: LiveTab.pack, label: Text(t.label('Pack'))),
              ],
              selected: {tab},
              onSelectionChanged: (x) {
                setState(() => tab = x.first);
                v.setAllSensors(all);
              },
            ),
          ),
          const SizedBox(width: 8),
          if (c.maxWidth >= 420) IconButton(
            tooltip: showOverview ? 'Hide signal overview' : 'Show signal overview',
            onPressed: () => setState(() => showOverview = !showOverview),
            icon: Icon(showOverview ? Icons.view_list : Icons.fact_check_outlined),
          ),
          IconButton(
            style: IconButton.styleFrom(backgroundColor: t.surfaceHigh, foregroundColor: t.text),
            tooltip: 'HUD (windshield) mode',
            onPressed: () => openHud(context),
            icon: const Icon(Icons.flip_rounded),
          ),
        ]),
        if (c.maxWidth < 420)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => showOverview = !showOverview),
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(showOverview ? 'Hide signal overview' : 'Show signal overview'),
            ),
          ),
        const SizedBox(height: 14),
        if (showOverview) ...[
          SignalOverview(vehicle: v, units: u, ids: [0x0C, ...s.slots.map((x) => x.pid)]),
          const SizedBox(height: 12),
        ],
        if (v.stale)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: RevCard(
              child: Row(children: [
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: t.muted)),
                const SizedBox(width: 12),
                Expanded(child: Text('${v.status}  Showing last known values.', style: TextStyle(color: t.text))),
              ]),
            ),
          ),
        if (tab == LiveTab.trip)
          TripView(v: v, u: u)
        else if (tab == LiveTab.pack)
          PackLiveView(
            title: pack!.meta.title,
            notice: pack.meta.notice,
            rows: packRows,
            readings: v.packLive,
            readAt: v.packLiveAt,
            readingGroup: v.packLiveGroup,
            error: v.packLiveError,
            onRead: (g) => v.readPackLive(g, [
              for (final r in packRows)
                if ((r.group == null || r.group!.trim().isEmpty ? PackLiveView.other : r.group!.trim()) == g) r,
            ]),
          )
        else if (!all) ...[
          if (s.showRpmBar && (v.supported.isEmpty || v.supported.contains(0x0C))) ...[
            RevCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(t.label('Engine speed (8000 rpm)'), style: t.labelStyle.copyWith(fontWeight: FontWeight.w700))),
                  if (t.showPidTag) Text('010C', style: t.labelStyle),
                ]),
                const SizedBox(height: 10),
                RpmLedBar(
                  rpm: v.values[0x0C],
                  redline: 6500,
                  maxRpm: 8000,
                  text: u.format(pidById[0x0C]!, v.values[0x0C]),
                ),
              ]),
            ),
            const SizedBox(height: 12),
          ],
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 238,
            ),
            itemCount: s.slots.length + 1,
            itemBuilder: (context, i) {
              if (i == s.slots.length) return _AddTile(onTap: () => _editSet(context, s, v));
              final slot = s.slots[i];
              final p = pidById[slot.pid];
              if (p == null) return const SizedBox();
              // Dim (not hide) last-known values while the link is being restored.
              return AnimatedOpacity(
                duration: const Duration(milliseconds: 250),
                opacity: v.stale ? 0.45 : 1,
                child: _GaugeCard(
                pid: p,
                style: slot.style ?? t.defaultStyle,
                data: gaugeData(p, v, u, t),
                supported: v.supported.isEmpty || v.supported.contains(p.pid) || computed.contains(p),
                onTap: () async {
                  final r = await showTelemetryPicker(context, supported: v.supported, initial: [p.pid], single: true);
                  if (r != null && r.isNotEmpty) s.updateSlot(i, slot.copyWith(pid: r.first));
                },
                onLongPress: () => s.updateSlot(i, slot.copyWith(style: (slot.style ?? t.defaultStyle).next)),
                onResetMinMax: () => v.resetMinMax(p.pid),
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          Center(
            child: Text('Tap a gauge to choose what it shows · long-press to change its style.',
                textAlign: TextAlign.center, style: TextStyle(color: t.muted, fontSize: 13)),
          ),
        ] else
          _AllSensors(defs: supportedDefs, v: v, u: u),
      ]);
    });
  }

  Future<void> _editSet(BuildContext context, SettingsRepository s, VehicleRepository v) async {
    final r = await showTelemetryPicker(context, supported: v.supported, initial: [for (final x in s.slots) x.pid]);
    if (r == null) return;
    final old = {for (final x in s.slots) x.pid: x};
    s.setSlots([for (final id in r) old[id] ?? GaugeSlot(id)]);
  }
}

class _GaugeCard extends StatelessWidget {
  const _GaugeCard({
    required this.pid,
    required this.style,
    required this.data,
    required this.supported,
    required this.onTap,
    required this.onLongPress,
    required this.onResetMinMax,
  });
  final PidDef pid;
  final GaugeStyle style;
  final GaugeData data;
  final bool supported;
  final VoidCallback onTap, onLongPress, onResetMinMax;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final noSignal = !data.hasValue;
    return RevCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(t.label(t.upperLabels ? pid.name : pid.label),
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: t.upperLabels ? t.labelStyle.copyWith(color: t.text, fontWeight: FontWeight.w700) : TextStyle(color: t.muted, fontSize: 15, fontWeight: FontWeight.w500)),
          ),
          if (t.showPidTag) Text(data.pidTag ?? '', style: t.labelStyle),
        ]),
        Expanded(child: Center(child: gaugeFor(style, data))),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(
            noSignal ? t.label('${data.unit} · ${supported ? 'no signal' : 'not supported'}') : t.label(data.unit),
            style: t.labelStyle.copyWith(fontSize: 11),
          ),
          if (style == GaugeStyle.digital && !noSignal)
            InkWell(onTap: onResetMinMax, child: Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.restart_alt_rounded, size: 14, color: t.muted))),
        ]),
      ]),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return RevCard(
      onTap: onTap,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.add_circle_outline_rounded, color: t.accent, size: 34),
          const SizedBox(height: 8),
          Text(t.label('Choose telemetry'), style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
          Text('Add or remove gauges', style: TextStyle(color: t.muted, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _AllSensors extends StatelessWidget {
  const _AllSensors({required this.defs, required this.v, required this.u});
  final List<PidDef> defs;
  final VehicleRepository v;
  final Units u;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return RevCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        for (var i = 0; i < defs.length; i++) ...[
          if (i > 0) Divider(height: 1, color: t.outline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(defs[i].name, style: TextStyle(color: t.text)),
                  Text(isComputedPid(defs[i].pid) ? 'Calculated' : 'PID ${defs[i].hex}', style: TextStyle(color: t.muted, fontSize: 12)),
                ]),
              ),
              Text(u.format(defs[i], v.values[defs[i].pid]), style: t.number(18)),
              const SizedBox(width: 6),
              SizedBox(width: 44, child: Text(u.unit(defs[i]), style: TextStyle(color: t.muted, fontSize: 12))),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// One tap back to the adapter that connected last.
class _ReconnectLast extends StatefulWidget {
  const _ReconnectLast();
  @override
  State<_ReconnectLast> createState() => _ReconnectLastState();
}

class _ReconnectLastState extends State<_ReconnectLast> {
  LastAdapter? _last;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _last = LastAdapter.load(p));
    });
  }

  Future<void> _go() async {
    final v = context.read<VehicleRepository>();
    final (spec, problem) = await resolveLastAdapter(v);
    if (!mounted) return;
    if (spec == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem ?? 'Pick the adapter again.')));
      return;
    }
    await v.connect(spec);
  }

  @override
  Widget build(BuildContext context) {
    final last = _last;
    if (last == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextButton.icon(
        key: const ValueKey('live-reconnect-last'),
        onPressed: _go,
        icon: const Icon(Icons.history_rounded),
        label: Text('Reconnect ${last.label}'),
      ),
    );
  }
}
