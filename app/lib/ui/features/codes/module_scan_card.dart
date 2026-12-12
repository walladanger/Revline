import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../../data/services/platform/serial_bits.dart';
import '../../../data/services/usb_otg.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

/// Read-only VW-group control-module scan: which modules answer, their part
/// numbers / software, long coding, and fault memory (worded by the data pack).
class ModuleScanCard extends StatelessWidget {
  const ModuleScanCard({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    context.watch<PackRepository>(); // re-word codes when a pack is installed
    final res = v.moduleScan;
    final found = res?.where((r) => r.present).toList() ?? const <ModuleResult>[];
    final faults = found.fold<int>(0, (a, r) => a + r.dtcs.length);
    final canScan = v.isConnected && !v.scanningModules && (v.info?.protocol.isCan ?? false);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionLabel('Control modules (VW group)'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(
                res == null
                    ? 'Read every module’s fault memory, part number, software and coding. Read-only; nothing is changed.'
                    : '${found.length} of ${res.length} modules answered · $faults fault${faults == 1 ? '' : 's'}'
                        '${v.moduleScanAt == null ? '' : ' · ${TimeOfDay.fromDateTime(v.moduleScanAt!).format(context)}'}',
                style: TextStyle(color: res == null ? t.muted : t.text, fontSize: 13.5, height: 1.35),
              ),
            ),
            const SizedBox(width: 12),
            v.scanningModules
                ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: t.accent))
                : OutlinedButton(onPressed: canScan ? v.scanModules : null, child: Text(res == null ? 'Scan modules' : 'Scan again')),
          ]),
          if (v.scanningModules) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: v.scanTotal == 0 ? null : v.scanDone / v.scanTotal),
            const SizedBox(height: 4),
            Text(v.scanStatus, style: TextStyle(color: t.muted, fontSize: 12.5)),
          ],
          if (v.scanError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(v.scanError!, style: TextStyle(color: t.danger))),
          if (v.isConnected && !(v.info?.protocol.isCan ?? false))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Module scan needs a CAN-bus car (most 2008+), or a K-line cable.', style: TextStyle(color: t.muted, fontSize: 12.5)),
            ),
          if (!v.isConnected && !v.scanningModules && kLineScanAvailable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Expanded(
                  child: Text('Older VW group cars: scan through a K-line (KKL 409.1) cable instead of an adapter.',
                      style: TextStyle(color: t.muted, fontSize: 12.5)),
                ),
                TextButton(onPressed: () => showKLinePortPicker(context), child: const Text('K-line cable…')),
              ]),
            ),
        ]),
      ),
      for (final r in found) ...[const SizedBox(height: 10), _ModuleTile(r: r)],
      if (res != null && found.length < res.length) ...[
        const SizedBox(height: 8),
        Text(
          'Not answering: ${[for (final r in res.where((r) => !r.present)) '${r.module.address} ${r.module.name}'].join(', ')}. '
          'Not fitted on this car: Revline asked over UDS and, where the module has a VW TP2.0 address, over TP2.0 too.',
          style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35),
        ),
      ],
    ]);
  }
}

class _ModuleTile extends StatefulWidget {
  const _ModuleTile({required this.r});
  final ModuleResult r;
  @override
  State<_ModuleTile> createState() => _ModuleTileState();
}

class _ModuleTileState extends State<_ModuleTile> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final r = widget.r;
    final n = r.dtcs.length;
    Widget kv(String k, String? v) => v == null || v.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 110, child: Text(k, style: TextStyle(color: t.muted, fontSize: 13))),
              Expanded(child: SelectableText(v, style: t.number(13.5, color: t.text))),
            ]),
          );
    return RevCard(
      onTap: () => setState(() => open = !open),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 38,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: t.surfaceHigh, borderRadius: BorderRadius.circular(t.radius * 0.5)),
            child: Text(r.module.address, style: t.number(14, color: t.text, weight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.module.name, style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
              Text([r.partNumber, r.systemName, if (r.transport != 'UDS') r.transport].whereType<String>().join(' · '),
                  style: TextStyle(color: t.muted, fontSize: 12.5)),
            ]),
          ),
          Pill(label: n == 0 ? 'No faults' : '$n fault${n == 1 ? '' : 's'}', color: n == 0 ? t.muted : t.danger),
          Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: t.muted),
        ]),
        if (open) ...[
          const SizedBox(height: 10),
          kv('Part number', r.partNumber),
          kv('Software', r.softwareVersion),
          kv('Hardware', r.hardwareNumber),
          kv('System', r.systemName),
          if (r.transport == 'TP2.0')
            kv('TP2.0', 'address ${r.tp20?.logicalHex ?? '?'} · CAN ${r.channel ?? '?'}')
          else if (r.transport.startsWith('K-line'))
            kv('K-line', r.channel)
          else
            kv('CAN ids', '${r.module.txHex} → ${r.module.rxHex}'),
          kv('Long coding', r.codingHex),
          if (context.watch<VehicleRepository>().canReadKLineMeasurements(r))
            OutlinedButton(
              onPressed: () => _showKLineMeasurements(context, r),
              child: const Text('Live Measurements'),
            ),
          if (r.note != null) Text(r.note!, style: TextStyle(color: t.muted, fontSize: 12.5)),
          for (final d in r.dtcs)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                border: Border.all(color: t.outline),
                borderRadius: BorderRadius.circular(t.radius * 0.6),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(d.code, style: t.number(15, color: t.text, weight: FontWeight.w700)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(d.description, style: TextStyle(color: t.text))),
                ]),
                const SizedBox(height: 4),
                Text('${d.failureType} · ${d.statusText}', style: TextStyle(color: t.muted, fontSize: 12.5)),
              ]),
            ),
        ],
      ]),
    );
  }
}

Future<void> _showKLineMeasurements(BuildContext context, ModuleResult module) async {
  final readings = context.read<VehicleRepository>().readKLineMeasurements(module);
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Live Measurements'),
      content: StreamBuilder<List<Kw1281Measurement>>(
        stream: readings,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text('Unavailable · ${snapshot.error}');
          if (snapshot.connectionState == ConnectionState.done) return const Text('Unavailable');
          final fields = snapshot.data;
          if (fields == null) return const Text('Opening the K-line module…');
          if (fields.isEmpty) return const Text('Unavailable');
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Group 002'),
              for (final field in fields)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    field.value == null
                        ? '${field.label} · Raw ${bytesToHex([field.raw.$1, field.raw.$2, field.raw.$3])}'
                        : '${field.label} · ${field.value!.toStringAsFixed(field.value == field.value!.roundToDouble() ? 0 : 2)} ${field.unit}',
                  ),
                ),
            ],
          );
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
      ],
    ),
  );
}

/// A K-line scan needs a serial port Revline opens itself: desktop USB, or
/// USB OTG on Android.
bool get kLineScanAvailable =>
    !kIsWeb &&
    (UsbOtg.available ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// Pick the KKL cable's port, then run the K-line module scan.
Future<void> showKLinePortPicker(BuildContext context) async {
  final repo = context.read<VehicleRepository>();
  final otg = UsbOtg.available;
  final ports = <(String label, String detail, SerialLink Function() link)>[
    if (otg)
      for (final d in await UsbOtg.list())
        if (d.supported) (d.label, [if (d.chip.isNotEmpty) d.chip, d.vidPid].join(' · '), () => UsbOtgLink(d))
    else
      for (final p in await listDesktopPorts())
        if (p.kind == DesktopPortKind.usb) (p.label, p.detail, () => createDesktopSerialLink(p.path)),
  ];
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) {
      final t = ctx.rev;
      return SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text('K-line cable', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 6),
          Text(
            'Ignition on, engine off. Each address is woken at 5 baud, so the scan takes about '
            '${(klineScanAddresses().length * 2.7 / 60).ceil()} minutes. Read-only: nothing is cleared or changed.',
            style: TextStyle(color: t.muted, fontSize: 13, height: 1.35),
          ),
          const SizedBox(height: 8),
          if (ports.isEmpty)
            Text(otg ? 'No USB device plugged in.' : 'No USB serial port found.', style: TextStyle(color: t.muted)),
          for (final p in ports)
            ListTile(
              leading: const Icon(Icons.cable_rounded),
              title: Text(p.$1),
              subtitle: Text(p.$2),
              onTap: () {
                Navigator.pop(ctx);
                repo.scanModulesKLine(p.$3(), reopen: p.$3);
              },
            ),
        ]),
      );
    },
  );
}
