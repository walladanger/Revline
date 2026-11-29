import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/care_repository.dart';
import '../../../data/repositories/garage_repository.dart';
import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../vehicle/car_panel.dart' show LoadedCarBar;

class CareView extends StatelessWidget {
  const CareView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final care = context.watch<CareRepository>();
    final s = context.watch<SettingsRepository>();
    final v = context.watch<VehicleRepository>();
    final unit = s.unitsHelper.distance;
    final odo = care.odometerKm;
    // "Read from car" only when the loaded car is the one on the line.
    final garage = context.watch<GarageRepository?>();
    final isThisCar = garage == null || garage.loaded == null || garage.loadedIsConnected;
    final canRead = v.isConnected && isThisCar && v.supported.contains(0xA6);

    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 8, 16, 32)), children: [
      const LoadedCarBar(),
      if (care.loadError != null) ...[
        RevCard(highlight: t.warn, child: Text(care.loadError!, style: TextStyle(color: t.text))),
        const SizedBox(height: 12),
      ],
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.label('Odometer'), style: t.labelStyle),
          const SizedBox(height: 4),
          Text(odo == null ? 'Not set' : '${groupThousands(unit.fromKm(odo).round())} ${unit.label}',
              style: t.number(40, weight: FontWeight.w700, color: odo == null ? t.muted : t.text)),
          if (care.odometerUpdated != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Updated ${_ago(care.odometerUpdated!)}${care.odometerSource == 'car' ? ' from the car' : care.odometerSource == 'trip' ? ' by trip tracking' : ''}',
                style: TextStyle(color: t.muted, fontSize: 12),
              ),
            ),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton(onPressed: () => _editOdometer(context, care, unit), child: const Text('Update')),
            OutlinedButton(
              onPressed: canRead
                  ? () async {
                      final km = await v.readOdometer();
                      if (!context.mounted) return;
                      if (km != null) {
                        care.setOdometer(km, source: 'car');
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The car did not report its odometer.')));
                      }
                    }
                  : null,
              child: const Text('Read from car'),
            ),
          ]),
          if (v.isConnected && !isThisCar)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Connected to a different car. Load it in Vehicle to read its odometer.',
                  style: TextStyle(color: t.muted, fontSize: 12, height: 1.35)),
            ),
          if (v.isConnected && isThisCar && !canRead)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('This car does not report its odometer over OBD (PID A6). Enter it once and Revline keeps it '
                  '${s.autoOdometer ? 'advancing from vehicle speed while connected.' : 'until you update it.'}',
                  style: TextStyle(color: t.muted, fontSize: 12, height: 1.35)),
            ),
        ]),
      ),
      _PackScheduleCard(care: care, unit: unit),
      SectionLabel(
        'Service schedule',
        trailing: TextButton.icon(
          onPressed: () => _editItem(context, care, unit, null),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add'),
        ),
      ),
      for (final (item, st) in care.sorted) ...[
        _ServiceCard(item: item, status: st, unit: unit, onTap: () => _itemSheet(context, care, unit, item)),
        const SizedBox(height: 10),
      ],
      const SizedBox(height: 8),
      Text('Due at whichever comes first: distance or time. Check your owner’s manual for the right intervals.',
          style: TextStyle(color: t.muted, fontSize: 12), textAlign: TextAlign.center),
    ]);
  }

  static String _ago(DateTime d) {
    final m = DateTime.now().difference(d).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    if (m < 60 * 24) return '${m ~/ 60} h ago';
    return '${m ~/ (60 * 24)} days ago';
  }

  Future<void> _editOdometer(BuildContext context, CareRepository care, DistanceUnit unit) async {
    final c = TextEditingController(text: care.odometerKm == null ? '' : unit.fromKm(care.odometerKm!).round().toString());
    final r = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Odometer'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(suffixText: unit.label, labelText: 'Current reading'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.replaceAll(RegExp(r'[^0-9.]'), ''))),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (r != null) care.setOdometer(unit.toKm(r));
  }

  Future<void> _itemSheet(BuildContext context, CareRepository care, DistanceUnit unit, ServiceItem item) async {
    final t = context.rev;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(item.name, style: TextStyle(color: t.text, fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(_interval(item, unit), style: TextStyle(color: t.muted)),
            if (item.notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(item.notes, style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35)),
              ),
            if (item.hasHistory)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Last done: ${item.lastDate == null ? '?' : _date(item.lastDate!)}'
                  '${item.lastKm == null ? '' : ' at ${groupThousands(unit.fromKm(item.lastKm!).round())} ${unit.label}'}',
                  style: TextStyle(color: t.muted),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.check_circle_outline_rounded),
              label: const Text('Done today at current odometer'),
              onPressed: () {
                care.recordService(item.id, km: care.odometerKm, date: DateTime.now());
                Navigator.pop(ctx);
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.history_rounded),
              label: const Text('Record an earlier service…'),
              onPressed: () async {
                Navigator.pop(ctx);
                await _recordEarlier(context, care, unit, item);
              },
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextButton.icon(
                  icon: const Icon(Icons.edit_rounded),
                  label: const Text('Edit'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _editItem(context, care, unit, item);
                  },
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: t.danger),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove'),
                  onPressed: () {
                    care.remove(item.id);
                    Navigator.pop(ctx);
                  },
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Future<void> _recordEarlier(BuildContext context, CareRepository care, DistanceUnit unit, ServiceItem item) async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'When was it done?',
    );
    if (date == null || !context.mounted) return;
    final c = TextEditingController(text: care.odometerKm == null ? '' : unit.fromKm(care.odometerKm!).round().toString());
    final km = await showDialog<double?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Odometer at that service'),
        content: TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(suffixText: unit.label)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Skip')),
          FilledButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text)), child: const Text('Save')),
        ],
      ),
    );
    care.recordService(item.id, km: km == null ? null : unit.toKm(km), date: date);
  }

  Future<void> _editItem(BuildContext context, CareRepository care, DistanceUnit unit, ServiceItem? item) async {
    final name = TextEditingController(text: item?.name ?? '');
    final dist = TextEditingController(text: item?.intervalKm == null ? '' : unit.fromKm(item!.intervalKm!).round().toString());
    final months = TextEditingController(text: item?.intervalMonths?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(item == null ? 'Add service item' : 'Edit ${item.name}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (e.g. Brake pads)')),
          const SizedBox(height: 10),
          TextField(controller: dist, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Every (distance)', suffixText: unit.label)),
          const SizedBox(height: 10),
          TextField(controller: months, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Every (months)', suffixText: 'months')),
          const SizedBox(height: 6),
          const Text('Leave either blank to use only the other.', style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final d = double.tryParse(dist.text.trim());
    final m = int.tryParse(months.text.trim());
    if (d == null && m == null) return;
    final base = item ?? ServiceItem(id: 'c${DateTime.now().microsecondsSinceEpoch}', name: name.text.trim());
    care.upsert(ServiceItem(
      id: base.id,
      name: name.text.trim(),
      intervalKm: d == null ? null : unit.toKm(d),
      intervalMonths: m,
      lastKm: base.lastKm,
      lastDate: base.lastDate,
      notes: base.notes,
    ));
  }

  static String _date(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String _interval(ServiceItem i, DistanceUnit unit) {
  final parts = <String>[];
  if (i.intervalKm != null) parts.add('${groupThousands(unit.fromKm(i.intervalKm!).round())} ${unit.label}');
  if (i.intervalMonths != null) {
    final m = i.intervalMonths!;
    parts.add(m % 12 == 0 ? '${m ~/ 12} yr' : '$m mo');
  }
  return parts.join(' / ');
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.item, required this.status, required this.unit, required this.onTap});
  final ServiceItem item;
  final ServiceStatus status;
  final DistanceUnit unit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final color = t.mono
        ? (status.state == ServiceState.unknown ? t.muted : t.accent)
        : switch (status.state) {
            ServiceState.ok => t.ok,
            ServiceState.dueSoon => t.warn,
            ServiceState.overdue => t.danger,
            ServiceState.unknown => t.muted,
          };
    final textColor = !t.mono
        ? (status.state == ServiceState.unknown ? t.muted : color)
        : switch (status.state) {
            ServiceState.overdue => t.danger,
            ServiceState.unknown => t.muted,
            _ => t.text,
          };
    return RevCard(
      onTap: onTap,
      highlight: status.state == ServiceState.overdue ? t.danger : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(item.name, style: TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w600))),
          Text(_interval(item, unit), style: TextStyle(color: t.muted, fontSize: 13)),
        ]),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            minHeight: 8,
            value: status.state == ServiceState.unknown ? 0 : status.remainingFraction.clamp(0.0, 1.0),
            color: color,
            backgroundColor: t.track,
          ),
        ),
        const SizedBox(height: 8),
        Text(status.describe(unit),
            style: TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w500)),
      ]),
    );
  }
}

/// Offers the manufacturer schedule from the active data pack (e.g. VW's MY 2014
/// USA intervals for this car) and merges it into Care without losing history.
class _PackScheduleCard extends StatelessWidget {
  const _PackScheduleCard({required this.care, required this.unit});
  final CareRepository care;
  final DistanceUnit unit;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final packs = context.watch<PackRepository>();
    final pack = packs.active;
    // The loaded car's schedule (its VIN), not just the last car connected.
    final vin = care.car?.vin ?? packs.lastVin;
    final carPack = care.car?.vin == null ? pack : packs.packFor(vin);
    final sched = carPack?.data.maintenanceFor(vin) ?? const <PackMaintenanceItem>[];
    if (carPack == null || sched.isEmpty) return const SizedBox.shrink();
    final label = '${carPack.meta.title} · ${sched.first.schedule}';
    final applied = care.scheduleSource == label;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: RevCard(
        child: Row(children: [
          Icon(Icons.menu_book_outlined, color: t.text),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(applied ? 'Using the manufacturer schedule' : 'Manufacturer schedule available',
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text('${sched.length} items · ${sched.first.schedule} · from your ${carPack.meta.make} pack',
                  style: TextStyle(color: t.muted, fontSize: 12.5)),
            ]),
          ),
          const SizedBox(width: 10),
          applied
              ? TextButton(onPressed: () => _confirm(context, sched, label), child: const Text('Review'))
              : FilledButton(onPressed: () => _confirm(context, sched, label), child: const Text('Use it')),
        ]),
      ),
    );
  }

  Future<void> _confirm(BuildContext context, List<PackMaintenanceItem> sched, String label) async {
    final t = context.rev;
    String every(PackMaintenanceItem m) {
      final parts = <String>[
        if (m.everyKm != null) '${groupThousands(unit.fromKm(m.everyKm!).round())} ${unit.label}',
        if (m.everyMonths != null) m.everyMonths! % 12 == 0 ? '${m.everyMonths! ~/ 12} yr' : '${m.everyMonths} mo',
      ];
      return parts.isEmpty ? '—' : 'every ${parts.join(' or ')}';
    }

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sched.first.schedule),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final m in sched)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(m.name, style: TextStyle(color: t.text, fontSize: 13.5, height: 1.3))),
                    const SizedBox(width: 12),
                    Text(every(m), style: t.number(12.5, color: t.muted)),
                  ]),
                ),
              const SizedBox(height: 4),
              Text('Matching items keep their service history. Your own extra items stay. '
                  'Source: ${sched.first.source}',
                  style: TextStyle(color: t.muted, fontSize: 12, height: 1.35)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use this schedule')),
        ],
      ),
    );
    if (go == true) care.applySchedule([for (final m in sched) m.toServiceItem()], label: label);
  }
}
