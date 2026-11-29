import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/garage_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/models/garage_car.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connect_sheet.dart';
import '../vehicle/car_panel.dart' show LoadedCarBar, agoText;
import 'module_scan_card.dart';

class CodesView extends StatefulWidget {
  const CodesView({super.key});
  @override
  State<CodesView> createState() => _CodesViewState();
}

class _CodesViewState extends State<CodesView> {
  bool _autoRead = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    final u = context.watch<SettingsRepository>().unitsHelper;
    if (!v.isConnected) {
      final saved = context.watch<GarageRepository?>()?.loaded?.snapshot;
      if (saved?.dtcs != null) return _SavedCodes(snap: saved!, units: u);
      return EmptyState(
        icon: Icons.warning_amber_rounded,
        title: 'Trouble codes',
        body: 'Connect an adapter to read stored, pending and permanent codes, freeze frames and readiness.',
        action: FilledButton(onPressed: () => showConnectSheet(context), child: const Text('Connect')),
      );
    }
    if (!_autoRead && !v.dtcsLoaded && !v.busy) {
      _autoRead = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => v.readCodes());
    }
    final mil = v.monitors?.milOn ?? false;
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 24)), children: [
      RevCard(
        highlight: mil ? t.warn : null,
        child: Row(children: [
          Icon(t.mono ? Icons.warning_amber_outlined : Icons.engineering_rounded,
              color: t.mono ? t.text : (mil ? t.warn : t.ok), size: t.mono ? 28 : 34),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(mil ? 'Check-engine light is ON' : 'Check-engine light is off',
                  style: TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                !v.dtcsLoaded ? 'Reading codes…' : '${v.dtcs.length} code${v.dtcs.length == 1 ? '' : 's'} found',
                style: TextStyle(color: t.muted),
              ),
            ]),
          ),
          if (v.busy) SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: v.busy ? null : v.readCodes,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Read again'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            style: t.mono ? null : FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
            onPressed: v.busy || v.dtcs.isEmpty ? null : () => _confirmClear(context, v),
            icon: const Icon(Icons.cleaning_services_rounded),
            label: const Text('Clear codes'),
          ),
        ),
      ]),
      if (v.dtcsLoaded && v.dtcs.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 32),
          child: EmptyState(icon: Icons.verified_rounded, title: 'No trouble codes', body: 'The engine computer has nothing stored or pending.'),
        ),
      for (final kind in DtcKind.values)
        if (v.dtcs.any((d) => d.kind == kind)) ...[
          SectionLabel('${kind.label} codes'),
          for (final d in v.dtcs.where((d) => d.kind == kind)) ...[
            DtcCard(d: d),
            const SizedBox(height: 10),
          ],
        ],
      if (v.freezeFrame != null) ...[
        SectionLabel('Freeze frame · ${v.freezeFrame!.triggerDtc ?? ''}'),
        RevCard(
          child: Column(children: [
            Text('Snapshot the engine computer saved when the code was set.', style: TextStyle(color: t.muted, fontSize: 13)),
            const SizedBox(height: 8),
            for (final e in v.freezeFrame!.values.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(child: Text(e.key.name, style: TextStyle(color: t.text))),
                  Text('${u.format(e.key, e.value)} ${u.unit(e.key)}', style: t.number(15)),
                ]),
              ),
          ]),
        ),
      ],
      const SizedBox(height: 6),
      const ModuleScanCard(),
    ]);
  }

  Future<void> _confirmClear(BuildContext context, VehicleRepository v) async {
    final t = context.rev;
    final running = (v.values[0x0C] ?? 0) > 300;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Clear trouble codes?'),
        content: Text(
          '${running ? 'The engine looks like it is running. Turn the engine off and leave the ignition on before clearing.\n\n' : ''}'
          'This turns off the check-engine light, erases freeze-frame data and resets the readiness monitors. '
          'The car needs a full drive cycle before it will pass an emissions inspection. '
          'If the fault is still there the code will come back.',
          style: TextStyle(color: t.muted, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: t.mono
                ? FilledButton.styleFrom(backgroundColor: t.surfaceHigh, foregroundColor: t.danger)
                : FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: Text(running ? 'Clear anyway' : 'Clear codes'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final done = await v.clearCodes();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done ? 'Codes cleared.' : 'The car did not confirm the clear.')));
  }
}

class DtcCard extends StatelessWidget {
  const DtcCard({super.key, required this.d});
  final Dtc d;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final color = t.mono
        ? (d.kind == DtcKind.pending ? t.muted : t.text)
        : switch (d.kind) {
            DtcKind.stored => t.danger,
            DtcKind.pending => t.warn,
            DtcKind.permanent => t.accent2,
          };
    return RevCard(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: t.mono ? t.surfaceHigh : color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(t.radius * 0.4)),
          child: Text(d.code, style: t.number(18, color: color, weight: FontWeight.w700)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.description, style: TextStyle(color: t.text, fontSize: 15, fontWeight: FontWeight.w500, height: 1.3)),
            const SizedBox(height: 6),
            Text(
              '${d.system} · ${d.isGeneric ? 'Generic (SAE)' : 'Manufacturer-specific'}${d.ecu.isEmpty ? '' : ' · ECU ${d.ecu}'}',
              style: TextStyle(color: t.muted, fontSize: 12),
            ),
          ]),
        ),
        Pill(label: d.kind.label, color: color),
      ]),
    );
  }
}

/// Not connected: the loaded garage car's codes from the last time they were
/// read. Read-only; connect to read again or clear.
class _SavedCodes extends StatelessWidget {
  const _SavedCodes({required this.snap, required this.units});
  final CarSnapshot snap;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final dtcs = snap.dtcs ?? const <Dtc>[];
    final mil = snap.readiness?.milOn ?? false;
    final v = context.watch<VehicleRepository>();
    final idle = v.state == ConnState.idle || v.state == ConnState.failed;
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 24)), children: [
      const LoadedCarBar(caption: 'Codes for'),
      RevCard(
        highlight: mil ? t.warn : null,
        child: Row(children: [
          Icon(Icons.history_rounded, color: t.muted, size: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(dtcs.isEmpty ? 'No trouble codes last time' : '${dtcs.length} code${dtcs.length == 1 ? '' : 's'} last time',
                  style: TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                'Read ${agoText(snap.codesAt ?? DateTime.now())}'
                '${snap.readiness == null ? '' : ' · check-engine light ${mil ? 'ON' : 'off'}'} · connect to read again or clear',
                style: TextStyle(color: t.muted, fontSize: 13),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: idle ? () => showConnectSheet(context) : null,
        icon: const Icon(Icons.power_settings_new_rounded),
        label: const Text('Connect'),
      ),
      for (final kind in DtcKind.values)
        if (dtcs.any((d) => d.kind == kind)) ...[
          SectionLabel('${kind.label} codes'),
          for (final d in dtcs.where((d) => d.kind == kind)) ...[
            DtcCard(d: d),
            const SizedBox(height: 10),
          ],
        ],
      if (snap.freeze != null) ...[
        SectionLabel('Freeze frame · ${snap.freeze!.triggerDtc ?? ''}'),
        RevCard(
          child: Column(children: [
            for (final e in snap.freeze!.values.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Expanded(child: Text(e.key.name, style: TextStyle(color: t.text))),
                  Text('${units.format(e.key, e.value)} ${units.unit(e.key)}', style: t.number(15)),
                ]),
              ),
          ]),
        ),
      ],
    ]);
  }
}
