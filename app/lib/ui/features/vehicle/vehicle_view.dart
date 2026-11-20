import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../connect/connect_sheet.dart';

class VehicleView extends StatefulWidget {
  const VehicleView({super.key});
  @override
  State<VehicleView> createState() => _VehicleViewState();
}

class _VehicleViewState extends State<VehicleView> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    if (!v.isConnected) {
      return EmptyState(
        icon: Icons.directions_car_filled_rounded,
        title: 'Vehicle',
        body: 'Connect to read the VIN, engine computer details, readiness monitors and adapter info.',
        action: FilledButton(onPressed: () => showConnectSheet(context), child: const Text('Connect')),
      );
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
      SegmentedButton<int>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: 0, label: Text(t.label('Vehicle'))),
          ButtonSegment(value: 1, label: Text(t.label('Readiness'))),
          ButtonSegment(value: 2, label: Text(t.label('Adapter'))),
        ],
        selected: {tab},
        onSelectionChanged: (s) => setState(() => tab = s.first),
      ),
      const SizedBox(height: 14),
      ...switch (tab) {
        0 => _vehicle(t, v),
        1 => _readiness(t, v),
        _ => _adapter(t, v),
      },
    ]);
  }

  List<Widget> _vehicle(RevTokens t, VehicleRepository v) {
    final vin = v.vin;
    final info = vin == null ? null : decodeVin(vin);
    return [
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.label('VIN'), style: t.labelStyle),
          const SizedBox(height: 6),
          SelectableText(vin ?? 'Not reported', style: t.number(22, weight: FontWeight.w700).copyWith(letterSpacing: 1.5)),
          if (info != null && info.valid) ...[
            const SizedBox(height: 14),
            _kv(t, 'Manufacturer', info.manufacturer),
            _kv(t, 'Model year', info.modelYear?.toString() ?? '?'),
            _kv(t, 'Region', info.region),
            _kv(t, 'Plant code', info.plant),
            _kv(t, 'Serial', info.serial),
            _kv(t, 'Check digit', info.checkDigitOk ? 'Valid' : 'Not used (normal outside North America)'),
          ],
          if (vin == null) ...[
            const SizedBox(height: 8),
            Text('Older cars (before ~2005) often do not report a VIN over OBD.', style: TextStyle(color: t.muted, fontSize: 13)),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      RevCard(
        child: Column(children: [
          _kv(t, 'Engine computer', v.ecuName ?? '—'),
          _kv(t, 'Calibration ID', v.calId ?? '—'),
          _kv(t, 'Protocol', v.info?.protocolText.replaceFirst('AUTO, ', '') ?? '—'),
          _kv(t, 'Supported sensors', '${v.supported.length} PIDs'),
        ]),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: v.refreshIdentity, icon: const Icon(Icons.refresh_rounded), label: const Text('Read again')),
    ];
  }

  List<Widget> _readiness(RevTokens t, VehicleRepository v) {
    final m = v.monitors;
    if (m == null) {
      return [Text('Readiness not reported yet.', style: TextStyle(color: t.muted))];
    }
    final incomplete = m.monitors.values.where((x) => !x.$2).length;
    return [
      RevCard(
        highlight: incomplete > 0 ? t.warn : t.ok,
        child: Row(children: [
          Icon(incomplete == 0 ? Icons.task_alt_rounded : Icons.pending_rounded, color: incomplete == 0 ? t.ok : t.warn, size: 32),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              incomplete == 0
                  ? 'All monitors complete. Ready for an emissions inspection.'
                  : '$incomplete monitor${incomplete == 1 ? '' : 's'} not complete yet. Drive normally for a few days.',
              style: TextStyle(color: t.text, height: 1.35),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: [
          for (final e in m.monitors.entries)
            ListTile(
              dense: true,
              title: Text(e.key, style: TextStyle(color: t.text)),
              trailing: Pill(label: e.value.$2 ? 'Complete' : 'Incomplete', color: e.value.$2 ? t.ok : t.warn),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      Text('${m.isDiesel ? 'Compression' : 'Spark'} ignition · MIL ${m.milOn ? 'on' : 'off'} · ${m.dtcCount} confirmed code(s)',
          style: TextStyle(color: t.muted, fontSize: 12)),
    ];
  }

  List<Widget> _adapter(RevTokens t, VehicleRepository v) {
    final i = v.info;
    return [
      RevCard(
        child: Column(children: [
          _kv(t, 'Link', '${v.transportKind?.label ?? ''} · ${v.adapterName}'),
          _kv(t, 'Firmware', i?.version ?? '—'),
          _kv(t, 'Device', (i?.description.isNotEmpty ?? false) ? i!.description : 'Not reported'),
          _kv(t, 'Protocol', i?.protocolText ?? '—'),
          _kv(t, 'Battery', i?.voltage == null ? '—' : '${v.voltage?.toStringAsFixed(1)} V'),
          _kv(t, 'Refresh rate', '${v.hz.toStringAsFixed(1)} Hz'),
          _kv(t, 'Reconnects', '${v.reconnects}'),
        ]),
      ),
      if (i?.isClone ?? false) ...[
        const SizedBox(height: 12),
        RevCard(
          highlight: t.warn,
          child: Text(
            'This looks like a clone ELM327 (reports v1.5/v2.1 but no device ID). '
            'Most basics work; refresh rate, multi-sensor requests and stability are often worse. '
            'If you see drops, an OBDLink or vLinker adapter is a big upgrade.',
            style: TextStyle(color: t.text, height: 1.4),
          ),
        ),
      ],
    ];
  }

  Widget _kv(RevTokens t, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(k, style: TextStyle(color: t.muted))),
          Expanded(child: SelectableText(v, style: TextStyle(color: t.text, fontWeight: FontWeight.w500))),
        ]),
      );
}
