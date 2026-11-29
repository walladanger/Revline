import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connect_sheet.dart';
import '../packs/packs_view.dart';

/// VW-group service functions: oil/inspection reset, electronic parking brake
/// retract/close, battery registration, throttle adaptation.
///
/// Procedures come from the active data pack (real cars, `verified` only) or
/// from the built-in demo set (demo car only). The core runner re-checks the
/// conditions and refuses to write anything unless every gate passes.
class ServiceView extends StatefulWidget {
  const ServiceView({super.key});
  @override
  State<ServiceView> createState() => _ServiceViewState();
}

class _ServiceViewState extends State<ServiceView> {
  bool _autoChecked = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final packs = context.watch<PackRepository>();
    if (!v.isConnected) {
      return EmptyState(
        icon: Icons.handyman_outlined,
        title: 'Service functions',
        body: 'Connect to the car to reset service reminders, retract the electronic parking brake for a pad change, '
            'register a new battery and more.',
        action: FilledButton(onPressed: () => showConnectSheet(context), child: const Text('Connect')),
      );
    }
    if (!_autoChecked && v.serviceConditions == null && !v.checkingConditions) {
      _autoChecked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => v.checkServiceConditions());
    }
    final pack = packs.active;
    final groups = <String, List<ServiceSlot>>{};
    for (final s in serviceSlots) {
      groups.putIfAbsent(s.group, () => []).add(s);
    }
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 28)), children: [
      _Header(v: v, pack: pack, packs: packs),
      const SizedBox(height: 12),
      _ConditionsCard(v: v),
      for (final g in groups.entries) ...[
        SectionLabel(g.key),
        for (final s in g.value) ...[
          _SlotCard(slot: s, v: v, pack: pack),
          const SizedBox(height: 10),
        ],
      ],
      const SizedBox(height: 6),
      Text(
        'Revline only sends procedures recorded in a data pack and marked verified. Before any process that writes to '
        'the car it checks the engine is off, the car is stationary and the battery is healthy, and it stops at the '
        'first answer it doesn’t expect. Reading data is never blocked. It returns the module to its normal session '
        'afterwards.',
        style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.4),
      ),
    ]);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.v, required this.pack, required this.packs});
  final VehicleRepository v;
  final InstalledPack? pack;
  final PackRepository packs;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final String body;
    if (v.isDemo) {
      body = 'Demo car — every function below runs against the simulated modules, so you can try the flow safely.';
    } else if (pack == null) {
      body = 'Install the VAG data pack to enable service functions for this car.';
    } else {
      final verified = pack!.data.services.where((f) => f.verified && f.appliesToVin(v.vin)).length;
      body = '${pack!.meta.title} pack ${pack!.meta.version} · '
          '${verified == 0 ? 'no verified procedures for this car yet' : '$verified verified procedure${verified == 1 ? '' : 's'}'}';
    }
    return RevCard(
      child: Row(children: [
        Icon(Icons.handyman_outlined, color: t.text, size: 28),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Service functions', style: TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(body, style: TextStyle(color: t.muted, fontSize: 13.5, height: 1.35)),
          ]),
        ),
        if (!v.isDemo && pack == null) ...[
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => openDataPacks(context), child: const Text('Data packs')),
        ],
      ]),
    );
  }
}

class _ConditionsCard extends StatelessWidget {
  const _ConditionsCard({required this.v});
  final VehicleRepository v;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final c = v.serviceConditions;
    final gates = c == null ? null : checkGates(const ServiceRequirements(), c);
    return RevCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
              child: Text('Before a service function runs',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 15))),
          v.checkingConditions
              ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: t.accent))
              : TextButton(
                  onPressed: v.runningService == null ? v.checkServiceConditions : null,
                  child: const Text('Check again'),
                ),
        ]),
        const SizedBox(height: 2),
        Text(
          'These checks only stop processes that write to the car — service functions now, and coding, adaptations '
          'and ECU flashing later. Live data, fault codes, the module scan and every other read keep working at any '
          'battery level.',
          style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35),
        ),
        const SizedBox(height: 8),
        if (gates == null)
          Text(v.checkingConditions ? 'Reading RPM, speed and battery voltage…' : 'Not checked yet.',
              style: TextStyle(color: t.muted, fontSize: 13))
        else
          for (final g in gates) _GateRow(g),
        if (v.isDemo) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(t.radius * 0.6)),
            child: Row(children: [
              Expanded(
                child: Text(
                  v.demoEngineRunning ? 'Demo engine is running.' : 'Demo engine is off — the car coasts to a stop.',
                  style: TextStyle(color: t.text, fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: v.runningService != null
                    ? null
                    : () async {
                        v.setDemoEngine(!v.demoEngineRunning);
                        await Future<void>.delayed(const Duration(milliseconds: 400));
                        await v.checkServiceConditions();
                      },
                child: Text(v.demoEngineRunning ? 'Switch engine off' : 'Start engine'),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}

class _GateRow extends StatelessWidget {
  const _GateRow(this.g);
  final GateCheck g;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final ok = g.ok == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Icon(ok ? Icons.check_circle_rounded : (g.ok == null ? Icons.help_outline_rounded : Icons.cancel_rounded),
            size: 18, color: ok ? t.ok : (g.ok == null ? t.muted : t.danger)),
        const SizedBox(width: 10),
        Expanded(child: Text(g.label, style: TextStyle(color: t.text, fontSize: 13.5))),
        const SizedBox(width: 12),
        Text(g.detail, style: TextStyle(color: t.muted, fontSize: 12.5)),
      ]),
    );
  }
}

IconData _slotIcon(String icon) => switch (icon) {
      'oil' => Icons.oil_barrel_outlined,
      'inspection' => Icons.fact_check_outlined,
      'brake_open' => Icons.unfold_more_rounded,
      'brake_close' => Icons.local_parking_rounded,
      'battery' => Icons.battery_charging_full_rounded,
      'throttle' => Icons.tune_rounded,
      _ => Icons.handyman_outlined,
    };

/// What can run for [slot] on this connection, and why not if nothing can.
(ServiceFunction?, String) resolveServiceFunction(ServiceSlot slot, VehicleRepository v, InstalledPack? pack) {
  if (v.isDemo) {
    final f = demoServiceFunctions.where((f) => f.slot == slot.slot).firstOrNull;
    return (f, f == null ? 'Not in the demo' : 'Demo');
  }
  if (pack == null) return (null, 'Needs the VAG pack');
  final all = pack.data.servicesFor(slot.slot, v.vin);
  final ok = all.where((f) => f.verified && f.blocked.isEmpty).firstOrNull;
  if (ok != null) return (ok, 'Ready');
  if (all.any((f) => f.blocked.isNotEmpty)) return (null, 'Needs security access');
  if (all.isNotEmpty) return (null, 'Draft — not verified');
  return (null, 'Not in your pack yet');
}

/// An unverified (captured) procedure for [slot] from the active pack, if any.
ServiceFunction? draftFor(ServiceSlot slot, VehicleRepository v, InstalledPack? pack) =>
    pack?.data.servicesFor(slot.slot, v.vin).where((f) => f.isDraft).firstOrNull;

class _SlotCard extends StatefulWidget {
  const _SlotCard({required this.slot, required this.v, required this.pack});
  final ServiceSlot slot;
  final VehicleRepository v;
  final InstalledPack? pack;
  @override
  State<_SlotCard> createState() => _SlotCardState();
}

class _SlotCardState extends State<_SlotCard> {
  bool _showGuide = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = widget.v;
    final s = widget.slot;
    final (fn, status) = resolveServiceFunction(s, v, widget.pack);
    final guides = widget.pack?.data.guidesFor(s.slot, v.vin) ?? const <ServiceGuide>[];
    final draft = draftFor(s, v, widget.pack);
    final running = v.runningService?.slot == s.slot;
    final showLog = v.lastServiceSlot == s.slot && (running || v.lastServiceRun != null || v.serviceError != null);
    final run = v.lastServiceSlot == s.slot ? v.lastServiceRun : null;
    final ready = fn != null;
    return RevCard(
      highlight: run == null ? null : (run.success ? t.ok : t.danger),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(t.radius * 0.6)),
            child: Icon(_slotIcon(s.icon), color: t.text, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(s.title, style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 15)),
                Pill(label: status, color: ready ? t.selection : t.muted),
              ]),
              const SizedBox(height: 3),
              Text(s.blurb, style: TextStyle(color: t.muted, fontSize: 13, height: 1.35)),
            ]),
          ),
          const SizedBox(width: 12),
          running
              ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: t.accent))
              : FilledButton(
                  key: ValueKey('run-${s.slot}'),
                  onPressed: ready && v.runningService == null ? () => _confirmAndRun(context, fn) : null,
                  child: const Text('Run'),
                ),
        ]),
        if (guides.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 44, top: 4),
              child: TextButton.icon(
                onPressed: () => setState(() => _showGuide = !_showGuide),
                icon: Icon(_showGuide ? Icons.expand_less_rounded : Icons.menu_book_outlined, size: 18),
                label: Text(_showGuide ? 'Hide manual notes' : 'Manual notes'),
              ),
            ),
          ),
        if (draft != null) _DraftCheck(fn: draft, v: v),
        if (_showGuide)
          for (final g in guides) ManualGuideBlock(g),
        if (showLog) ...[
          const SizedBox(height: 10),
          _RunLog(lines: v.serviceLog, error: v.serviceError),
        ],
      ]),
    );
  }

  Future<void> _confirmAndRun(BuildContext context, ServiceFunction fn) async {
    final v = widget.v;
    final go = await showDialog<bool>(context: context, builder: (_) => _ConfirmDialog(fn: fn, demo: v.isDemo));
    if (go != true || !context.mounted) return;
    await v.runService(fn);
  }
}

/// A workshop-manual guide from a data pack: title, cautions, numbered steps
/// and the page it came from. Used on Service cards and under Readiness.
class ManualGuideBlock extends StatelessWidget {
  const ManualGuideBlock(this.g, {super.key});
  final ServiceGuide g;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: t.outline), borderRadius: BorderRadius.circular(t.radius * 0.6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(g.title, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
        for (final c in g.cautions)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: t.warn),
              const SizedBox(width: 6),
              Expanded(child: Text(c, style: TextStyle(color: t.text, fontSize: 13, height: 1.35))),
            ]),
          ),
        for (final (i, s) in g.steps.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 22, child: Text('${i + 1}.', style: t.number(13, color: t.muted))),
              Expanded(child: Text(s, style: TextStyle(color: t.text, fontSize: 13, height: 1.35))),
            ]),
          ),
        if (g.source.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Source: ${g.source}', style: TextStyle(color: t.muted, fontSize: 12)),
          ),
      ]),
    );
  }
}

class _RunLog extends StatelessWidget {
  const _RunLog({required this.lines, this.error});
  final List<ServiceLogLine> lines;
  final String? error;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    (IconData, Color) look(ServiceLogKind k) => switch (k) {
          ServiceLogKind.info => (Icons.circle, t.muted),
          ServiceLogKind.step => (Icons.arrow_forward_rounded, t.text),
          ServiceLogKind.ok => (Icons.check_rounded, t.ok),
          ServiceLogKind.fail => (Icons.close_rounded, t.danger),
        };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(t.radius * 0.6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final l in lines)
          Padding(
            padding: EdgeInsets.only(top: 3, left: l.kind == ServiceLogKind.ok || l.kind == ServiceLogKind.fail ? 22 : 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 16,
                height: 18,
                child: Center(child: Icon(look(l.kind).$1, size: l.kind == ServiceLogKind.info ? 6 : 15, color: look(l.kind).$2)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(l.text,
                    style: TextStyle(
                        color: l.kind == ServiceLogKind.fail ? t.danger : t.text,
                        fontSize: 13,
                        fontWeight: l.kind == ServiceLogKind.step ? FontWeight.w600 : FontWeight.w400)),
              ),
            ]),
          ),
        if (error != null) Text(error!, style: TextStyle(color: t.danger, fontSize: 13)),
      ]),
    );
  }
}

class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({required this.fn, required this.demo});
  final ServiceFunction fn;
  final bool demo;
  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  bool _ack = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final f = widget.fn;
    return AlertDialog(
      title: Text(f.title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              widget.demo
                  ? 'Runs against the demo car’s simulated ${f.module.name.toLowerCase()}.'
                  : 'This writes to the ${f.module.name.toLowerCase()} (address ${f.module.address}).',
              style: TextStyle(color: t.text, height: 1.35),
            ),
            if (f.warning.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.warning_amber_rounded, color: t.warn, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(f.warning, style: TextStyle(color: t.text, fontWeight: FontWeight.w600, height: 1.35))),
              ]),
            ],
            const SizedBox(height: 12),
            Text('Engine off · car stationary · battery ≥ ${f.requires.minVolts.toStringAsFixed(1)} V — checked again before anything is sent.',
                style: TextStyle(color: t.muted, fontSize: 13, height: 1.35)),
            const SizedBox(height: 12),
            Text('Steps', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
            for (final (i, s) in f.steps.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 20, child: Text('${i + 1}.', style: t.number(13, color: t.muted))),
                  Expanded(child: Text(s.say, style: TextStyle(color: t.text, fontSize: 13))),
                  Text(s.request, style: t.number(12, color: t.muted)),
                ]),
              ),
            if (f.source.isNotEmpty && !f.isDemo)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('Procedure source: ${f.source}', style: TextStyle(color: t.muted, fontSize: 12)),
              ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _ack,
              onChanged: (x) => setState(() => _ack = x ?? false),
              title: Text('I’ve read the warning and the car is safe to work on',
                  style: TextStyle(fontSize: 13.5, fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily)),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: _ack ? () => Navigator.pop(context, true) : null, child: const Text('Run')),
      ],
    );
  }
}

/// A captured draft procedure: lets the owner check its read steps against the car
/// (reads only, nothing written), and says what is still needed before it can run.
class _DraftCheck extends StatelessWidget {
  const _DraftCheck({required this.fn, required this.v});
  final ServiceFunction fn;
  final VehicleRepository v;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final reads = fn.steps.where((s) => s.isRead).length;
    final results = v.draftChecks[fn.slot];
    final busy = v.checkingDraftSlot == fn.slot;
    final same = results?.where((r) => r.verdict == ReplayVerdict.same).length ?? 0;
    (IconData, Color, String) look(ReplayVerdict r) => switch (r) {
          ReplayVerdict.same => (Icons.check_rounded, t.ok, 'same as the recording'),
          ReplayVerdict.differs => (Icons.change_history_rounded, t.warn, 'different from the recording'),
          ReplayVerdict.refused => (Icons.block_rounded, t.danger, 'refused by the module'),
          ReplayVerdict.noAnswer => (Icons.close_rounded, t.danger, 'no answer'),
          ReplayVerdict.notCaptured => (Icons.help_outline_rounded, t.muted, 'not in the recording'),
        };
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: t.outline), borderRadius: BorderRadius.circular(t.radius * 0.6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.science_outlined, size: 18, color: t.text),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Captured draft · ${fn.steps.length} steps, $reads reads · not verified',
                style: TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 13.5)),
          ),
          busy
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent))
              : TextButton(
                  onPressed: reads == 0 || v.runningService != null ? null : () => v.checkDraftReads(fn),
                  child: Text(results == null ? 'Check reads against car' : 'Check again'),
                ),
        ]),
        if (fn.blocked.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(fn.blocked, style: TextStyle(color: t.danger, fontSize: 12.5, height: 1.35)),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Sends only the read steps and compares each answer with the recording. Nothing is written, so it works '
            'at any battery level. The write steps still need a supervised run before this can be marked verified.',
            style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35),
          ),
        ),
        if (results != null && results.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final r in results)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(look(r.verdict).$1, size: 16, color: look(r.verdict).$2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${r.step.say} — ${look(r.verdict).$3}',
                      style: TextStyle(color: t.text, fontSize: 13)),
                ),
                if (r.verdict == ReplayVerdict.differs)
                  Flexible(
                    child: Text('${r.live ?? '—'}\nwas ${r.captured ?? '—'}',
                        textAlign: TextAlign.end, style: t.number(11.5, color: t.muted)),
                  ),
              ]),
            ),
          if (!busy)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('$same of ${results.length} reads match the recording.',
                  style: TextStyle(color: t.muted, fontSize: 12.5)),
            ),
        ],
      ]),
    );
  }
}
