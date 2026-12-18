import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/models/garage_car.dart';
import '../../../data/repositories/drive_library.dart';
import '../../../data/repositories/garage_repository.dart';
import '../../../data/repositories/pack_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import '../../shell.dart';
import '../connect/connect_sheet.dart';
import '../service/service_view.dart' show ManualGuideBlock;
import 'car_editor.dart';
import 'car_photo.dart';

// ── small shared helpers ──

/// "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago", "2026-09-14".
String agoText(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final m = n.difference(d).inMinutes;
  if (m < 1) return 'just now';
  if (m < 60) return '$m min ago';
  if (m < 60 * 24) return '${m ~/ 60} h ago';
  final days = m ~/ (60 * 24);
  if (days == 1) return 'yesterday';
  if (days < 60) return '$days days ago';
  return dateText(d);
}

String dateText(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The car's display name, with the data pack's model name when there is one.
String carTitle(PackRepository packs, GarageCar car) => car.title(packModel: packs.modelFor(car.vin));

/// The most telling part of a service status: the overdue part if any.
String shortDue(ServiceStatus s, DistanceUnit unit) {
  if (s.state == ServiceState.unknown) return 'no history yet';
  final parts = s.describe(unit).split(' · ');
  return parts.firstWhere((p) => p.contains('overdue'), orElse: () => parts.first);
}

Color serviceColor(RevTokens t, ServiceState s) => t.mono
    ? (s == ServiceState.overdue ? t.danger : (s == ServiceState.unknown ? t.muted : t.accent))
    : switch (s) {
        ServiceState.ok => t.ok,
        ServiceState.dueSoon => t.warn,
        ServiceState.overdue => t.danger,
        ServiceState.unknown => t.muted,
      };

/// Set the odometer of one garage car (not necessarily the loaded one).
Future<void> editCarOdometer(BuildContext context, GarageCar car) async {
  final garage = context.read<GarageRepository>();
  final unit = context.read<SettingsRepository>().unitsHelper.distance;
  final odo = car.care.odometerKm;
  final c = TextEditingController(text: odo == null ? '' : unit.fromKm(odo).round().toString());
  final r = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Odometer · ${carTitle(context.read<PackRepository>(), car)}'),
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
  if (r == null) return;
  car.care
    ..odometerKm = unit.toKm(r)
    ..odometerUpdated = DateTime.now()
    ..odometerSource = 'manual';
  garage.changed();
}

// ── the panel ──

/// One car in the garage. Minimised: name, model/year/engine/odometer, the
/// most urgent service and the code count. Open: actions plus Overview,
/// Service, Codes and Details tabs, all readable without a connection.
class CarPanel extends StatefulWidget {
  const CarPanel({super.key, required this.car});
  final GarageCar car;
  @override
  State<CarPanel> createState() => _CarPanelState();
}

class _CarPanelState extends State<CarPanel> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final car = widget.car;
    // The top bar's "Car details" asks for a tab before switching pages.
    final asked = garage.takeTabRequest(car.id);
    if (asked != null) tab = asked;
    final open = garage.isOpen(car.id);
    final loaded = garage.loadedId == car.id;
    return RevCard(
      padding: EdgeInsets.zero,
      selected: loaded,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            key: ValueKey('car-head-${car.id}'),
            borderRadius: BorderRadius.circular(t.radius),
            onTap: () => garage.setOpen(car.id, !open),
            child: _Header(car: car, open: open),
          ),
          if (open) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Tabs(labels: const ['Overview', 'Service', 'Codes', 'Details'], index: tab, onTap: (i) => setState(() => tab = i)),
                const SizedBox(height: 14),
                switch (tab) {
                  0 => _Overview(car: car, goTab: (i) => setState(() => tab = i)),
                  1 => _ServiceTab(car: car),
                  2 => _CodesTab(car: car),
                  _ => _DetailsTab(car: car),
                },
              ]),
            ),
          ],
        ]),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.car, required this.open});
  final GarageCar car;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final packs = context.watch<PackRepository>();
    final unit = context.watch<SettingsRepository>().unitsHelper.distance;
    final live = garage.connectedId == car.id;
    final loaded = garage.loadedId == car.id;
    final codes = car.snapshot.dtcs;
    final odo = car.care.odometerKm;
    final sub = [
      if (car.yearOrDecoded != null) '${car.yearOrDecoded}',
      ?car.engineOrDecoded,
      odo == null ? 'odometer not set' : '${groupThousands(unit.fromKm(odo).round())} ${unit.label}',
    ].join(' · ');
    final title = carTitle(packs, car);
    final pill = (codes != null && codes.isNotEmpty)
        ? Pill(label: '${codes.length} code${codes.length == 1 ? '' : 's'}', color: t.danger, icon: Icons.circle)
        : null;
    final chevron = Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: open ? Colors.white : t.muted);

    // Name, then "Live · Demo · year · engine · odometer".
    Widget info({required double titleSize, required double subSize, required Color titleColor, required Color subColor, List<Shadow>? shadows}) =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: titleColor, fontSize: titleSize, fontWeight: FontWeight.w600, shadows: shadows)),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(children: [
              if (live) TextSpan(text: 'Live · ', style: TextStyle(color: t.ok, fontWeight: FontWeight.w600)),
              if (car.demo) TextSpan(text: 'Demo · ', style: TextStyle(color: t.accent2, fontWeight: FontWeight.w600)),
              TextSpan(text: sub),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: subColor, fontSize: subSize, shadows: shadows),
          ),
        ]);

    if (!open) {
      // Closed: a compact row, so the garage list stays short.
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
        child: Row(children: [
          _Avatar(loaded: loaded, live: live, demo: car.demo),
          const SizedBox(width: 12),
          Expanded(child: info(titleSize: 17, subSize: 13, titleColor: t.text, subColor: t.muted)),
          if (pill != null) ...[const SizedBox(width: 8), pill],
          Padding(padding: const EdgeInsets.only(left: 4), child: chevron),
        ]),
      );
    }

    // Open: the car's picture fills a banner. The name, details and small
    // status dots sit over its top edge on a dark fade, with the rotate, edit
    // and menu icons and the collapse arrow in the top right; nothing sits on
    // the car itself (owner markup 2026-12-18). Text keeps a floor size (15 / 12).
    const shadows = [Shadow(color: Color(0xAA000000), blurRadius: 6)];
    return ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(t.radius)),
      child: SizedBox(
        height: 212,
        child: Stack(fit: StackFit.expand, children: [
          CarPhotoView(car: car, fallbackColor: loaded ? t.selection : t.muted),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.3, 0.55],
                colors: [Color(0xCC000000), Color(0x22000000), Color(0x00000000)],
              ),
            ),
          ),
          Positioned(
            left: 14,
            top: 10,
            right: 4,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (live || car.demo) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 5, right: 8),
                  child: Icon(car.demo ? Icons.science_outlined : Icons.circle, size: car.demo ? 16 : 10, color: car.demo ? t.accent2 : t.ok),
                ),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600, shadows: shadows)),
                    ),
                    const SizedBox(width: 6),
                    _StatusDots(car: car),
                  ]),
                  const SizedBox(height: 2),
                  Text.rich(
                    TextSpan(children: [
                      if (live) TextSpan(text: 'Live · ', style: TextStyle(color: t.ok, fontWeight: FontWeight.w600)),
                      if (car.demo) TextSpan(text: 'Demo · ', style: TextStyle(color: t.accent2, fontWeight: FontWeight.w600)),
                      TextSpan(text: sub),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 12, shadows: shadows),
                  ),
                ]),
              ),
              _CarTools(car: car),
              Padding(padding: const EdgeInsets.only(top: 3, left: 2, right: 4), child: chevron),
            ]),
          ),
          Positioned(left: 12, right: 12, bottom: 4, child: Center(child: CarPhotoCredit(car: car))),
        ]),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.loaded, required this.live, required this.demo});
  final bool loaded, live, demo;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final c = loaded ? t.selection : t.muted;
    return SizedBox(
      width: 46,
      height: 46,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: loaded ? c.withValues(alpha: t.mono ? 0.10 : 0.16) : t.surfaceHigh,
            borderRadius: BorderRadius.circular(t.radius * 0.6),
          ),
          child: Icon(demo ? Icons.science_outlined : Icons.directions_car_filled_rounded, color: c, size: 24),
        ),
        if (live)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(color: t.ok, shape: BoxShape.circle, border: Border.all(color: t.surface, width: 2.5)),
            ),
          ),
      ]),
    );
  }
}

/// Service name · progress bar · what's due.
class _ServiceLine extends StatelessWidget {
  const _ServiceLine({required this.item, required this.status, required this.unit, this.onTap});
  final ServiceItem item;
  final ServiceStatus status;
  final DistanceUnit unit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final color = serviceColor(t, status.state);
    final row = Row(children: [
      Expanded(
        flex: 5,
        child: Text(item.name,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.text, fontSize: 14, fontWeight: FontWeight.w500)),
      ),
      const SizedBox(width: 10),
      Expanded(
        flex: 4,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            minHeight: 7,
            value: status.state == ServiceState.unknown ? 0 : status.remainingFraction.clamp(0.0, 1.0),
            color: color,
            backgroundColor: t.track,
          ),
        ),
      ),
      const SizedBox(width: 10),
      ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 84),
        child: Text(shortDue(status, unit),
            textAlign: TextAlign.right,
            style: TextStyle(
                color: status.state == ServiceState.unknown ? t.muted : (t.mono && status.state != ServiceState.overdue ? t.text : color),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ),
    ]);
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: row),
    );
  }
}

/// Codes, Loaded / Load and Connect as small dots after the car's name.
/// Load stays a small labelled button, since it's the one thing to do on a
/// car that isn't the active one.
class _StatusDots extends StatelessWidget {
  const _StatusDots({required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final v = context.watch<VehicleRepository>();
    final loaded = garage.loadedId == car.id;
    final live = garage.connectedId == car.id;
    final idle = v.state == ConnState.idle || v.state == ConnState.failed;
    final codes = car.snapshot.dtcs;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (codes != null && codes.isNotEmpty)
        _Dot(
            tooltip: '${codes.length} code${codes.length == 1 ? '' : 's'}',
            color: t.danger,
            child: Text('${codes.length}',
                style: TextStyle(color: t.danger, fontSize: 11, fontWeight: FontWeight.w800, height: 1))),
      if (!loaded)
        _Dot(
          key: ValueKey('car-load-${car.id}'),
          tooltip: 'Load this car',
          color: t.selection,
          filled: true,
          onTap: () => garage.load(car.id),
          child: Text(t.label('Load'), style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.w700, height: 1)),
        )
      else
        _Dot(
            tooltip: live ? 'Connected' : 'Loaded',
            color: live ? t.ok : t.selection,
            child: Icon(live ? Icons.link_rounded : Icons.check_rounded, size: 13, color: live ? t.ok : t.selection)),
      if (loaded && !live && idle)
        _Dot(
            key: ValueKey('car-connect-${car.id}'),
            tooltip: 'Connect',
            color: Colors.white,
            onTap: () => showConnectSheet(context),
            child: const Icon(Icons.power_settings_new_rounded, size: 13, color: Colors.white)),
    ]);
  }
}

/// A 22 px round badge (wider for a word), on dark glass so it reads over
/// any picture. Tappable ones get a larger hit area than they draw.
class _Dot extends StatelessWidget {
  const _Dot({super.key, required this.tooltip, required this.color, required this.child, this.filled = false, this.onTap});
  final String tooltip;
  final Color color;
  final Widget child;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: filled ? color : Color.alphaBlend(color.withValues(alpha: 0.16), const Color(0xB3101418)),
        shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: filled ? 0 : 0.55))),
      ),
      child: child,
    );
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: tooltip,
        button: onTap != null,
        child: onTap == null
            ? Padding(padding: const EdgeInsets.only(right: 4), child: dot)
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Padding(padding: const EdgeInsets.fromLTRB(2, 6, 6, 6), child: dot),
              ),
      ),
    );
  }
}

/// Rotate, edit and the car's menu: small icons top right of the banner.
class _CarTools extends StatelessWidget {
  const _CarTools({required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final v = context.watch<VehicleRepository>();
    final packs = context.read<PackRepository>();
    final live = garage.connectedId == car.id;
    const iconColor = Color(0xE6FFFFFF);
    const shadow = [Shadow(color: Color(0xAA000000), blurRadius: 6)];
    // 18 px glyphs in 32 px buttons: small on the picture, still easy to hit.
    const size = 18.0;
    const style = ButtonStyle(
      fixedSize: WidgetStatePropertyAll(Size.square(32)),
      minimumSize: WidgetStatePropertyAll(Size.square(32)),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      ValueListenableBuilder<bool>(
        valueListenable: carAngled(car.id),
        builder: (context, angled, _) => IconButton(
          key: ValueKey('car-turn-${car.id}'),
          tooltip: angled ? 'Side view' : 'Angled view',
          iconSize: size,
          style: style,
          icon: Icon(angled ? Icons.crop_landscape_rounded : Icons.threed_rotation_rounded, color: iconColor, shadows: shadow),
          onPressed: () => carAngled(car.id).value = !angled,
        ),
      ),
      IconButton(
        tooltip: 'Edit car',
        iconSize: size,
        style: style,
        icon: const Icon(Icons.edit_outlined, color: iconColor, shadows: shadow),
        onPressed: () => showCarEditor(context, car: car),
      ),
      PopupMenuButton<String>(
        tooltip: 'More',
        iconSize: size,
        style: style,
        icon: const Icon(Icons.more_vert_rounded, color: iconColor, shadows: shadow),
        onSelected: (s) async {
          switch (s) {
            case 'min':
              garage.setOpen(car.id, false);
            case 'read':
              await v.refreshIdentity();
              await v.readCodes();
            case 'delete':
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text('Remove ${carTitle(packs, car)}?'),
                  content: Text(
                    'This removes the car, its service schedule and history, and the data saved from it. '
                    'Recorded drives stay in the Drives folder. If it connects again it is added back as new.',
                    style: TextStyle(color: t.muted, height: 1.4),
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              );
              if (ok == true) garage.remove(car.id);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'min', child: Text('Minimise')),
          if (live) const PopupMenuItem(value: 'read', child: Text('Read the car again')),
          PopupMenuItem(value: 'delete', child: Text('Remove car', style: TextStyle(color: t.danger))),
        ],
      ),
    ]);
  }
}

/// Four equal tabs in a pill track; always fits a phone.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.labels, required this.index, required this.onTap});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final r = BorderRadius.circular(t.radius * 0.6 + 2);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: t.track, borderRadius: r),
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              key: ValueKey('car-tab-${labels[i]}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == index ? t.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(t.radius * 0.6),
                  border: i == index && t.borderWidth > 0 ? Border.all(color: t.outline) : null,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(t.label(labels[i]),
                      style: TextStyle(
                        color: i == index ? t.text : t.muted,
                        fontSize: 13,
                        fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                        letterSpacing: t.upperLabels ? 0.8 : 0,
                      )),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// ── Overview ──

class _Overview extends StatelessWidget {
  const _Overview({required this.car, required this.goTab});
  final GarageCar car;
  final ValueChanged<int> goTab;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final unit = context.watch<SettingsRepository>().unitsHelper.distance;
    final lib = context.watch<DriveLibrary?>();
    final s = car.snapshot;
    final odo = car.care.odometerKm;
    final sorted = car.care.sorted();
    final due = sorted.where((x) => x.$2.state == ServiceState.overdue || x.$2.state == ServiceState.dueSoon).length;
    final overdue = sorted.any((x) => x.$2.state == ServiceState.overdue);
    final known = sorted.where((x) => x.$2.state != ServiceState.unknown).length;
    final codes = s.dtcs;
    final r = s.readiness;
    final rAvail = r?.monitors.values.where((m) => m.$1).toList() ?? const [];
    final rDone = rAvail.where((m) => m.$2).length;
    final drives = _drivesFor(lib, car);

    final tiles = <Widget>[
      _Tile(
        icon: Icons.speed_rounded,
        label: 'Odometer',
        value: odo == null ? 'Not set' : '${groupThousands(unit.fromKm(odo).round())} ${unit.label}',
        valueColor: odo == null ? t.muted : null,
        foot: car.care.odometerUpdated == null ? 'Tap to set' : 'updated ${agoText(car.care.odometerUpdated!)}',
        onTap: () => editCarOdometer(context, car),
      ),
      _Tile(
        icon: Icons.build_outlined,
        label: 'Service',
        value: due > 0 ? '$due due' : (known == 0 ? 'No history' : 'All OK'),
        valueColor: due > 0 ? (overdue ? t.danger : t.warn) : (known == 0 ? t.muted : t.ok),
        foot: '${car.care.items.length} items tracked',
        onTap: () => goTab(1),
      ),
      _Tile(
        icon: Icons.warning_amber_rounded,
        label: 'Codes',
        value: codes == null ? 'Not read' : (codes.isEmpty ? 'None' : '${codes.length} code${codes.length == 1 ? '' : 's'}'),
        valueColor: codes == null ? t.muted : (codes.isEmpty ? t.ok : t.danger),
        foot: s.codesAt == null ? 'connect to read' : 'read ${agoText(s.codesAt!)}',
        onTap: () => goTab(2),
      ),
      _Tile(
        icon: Icons.task_alt_rounded,
        label: 'Readiness',
        value: r == null ? '—' : '$rDone / ${rAvail.length} ready',
        valueColor: r == null ? t.muted : (rDone == rAvail.length ? t.ok : t.warn),
        foot: r == null ? 'connect to read' : 'MIL ${r.milOn ? 'on' : 'off'} · ${agoText(s.readinessAt!)}',
        onTap: () => goTab(2),
      ),
      _Tile(
        icon: Icons.battery_charging_full_rounded,
        label: 'Battery',
        value: s.voltage == null ? '—' : '${s.voltage!.toStringAsFixed(1)} V',
        valueColor: s.voltage == null ? t.muted : (s.voltage! < 12.0 ? t.warn : null),
        foot: s.voltageAt == null ? 'at the OBD port' : agoText(s.voltageAt!),
        onTap: () => goTab(3),
      ),
      _Tile(
        icon: Icons.stacked_line_chart_rounded,
        label: 'Drives',
        value: '${drives.length}',
        valueColor: drives.isEmpty ? t.muted : null,
        foot: drives.isEmpty ? 'none recorded' : 'last ${agoText(drives.first.summary.started)}',
        onTap: () => _openIn(context, car, Section.drives),
      ),
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 560 ? 3 : 2;
        const gap = 10.0;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final x in tiles) SizedBox(width: w, child: x)]);
      }),
      if (sorted.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text(t.label('Next up'), style: t.labelStyle.copyWith(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
        const SizedBox(height: 4),
        for (final (item, st) in sorted.take(3))
          _ServiceLine(item: item, status: st, unit: unit, onTap: () => _openIn(context, car, Section.care)),
      ],
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _openIn(context, car, Section.care),
            icon: const Icon(Icons.build_outlined, size: 18),
            label: const Text('Open Care'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _openIn(context, car, Section.codes),
            icon: const Icon(Icons.warning_amber_rounded, size: 18),
            label: const Text('Open Codes'),
          ),
        ),
      ]),
    ]);
  }
}

/// Load the car, then go to a tab that follows the loaded car.
void _openIn(BuildContext context, GarageCar car, Section s) {
  context.read<GarageRepository>().load(car.id);
  ShellNav.of(context).go(s);
}

List<DriveEntry> _drivesFor(DriveLibrary? lib, GarageCar car) {
  if (lib == null) return const [];
  final key = car.demo ? 'demo' : car.vin?.toUpperCase();
  if (key == null) return const [];
  final list = [for (final e in lib.entries) if (e.summary.error == null && e.summary.carKey == key) e];
  list.sort((a, b) => b.summary.started.compareTo(a.summary.started));
  return list;
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.value, required this.foot, this.valueColor, this.onTap});
  final IconData icon;
  final String label, value, foot;
  final Color? valueColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Material(
      color: t.surfaceHigh.withValues(alpha: t.glass ? 0.5 : 1),
      borderRadius: BorderRadius.circular(t.radius * 0.6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(t.radius * 0.6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 14, color: t.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(t.label(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.muted, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: t.upperLabels ? 0.8 : 0)),
              ),
            ]),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              // Studio keeps status colours for real problems: amber/green
              // values read as plain text there.
              child: Text(value,
                  style: t.number(19,
                      color: t.mono && (valueColor == t.warn || valueColor == t.ok) ? t.text : (valueColor ?? t.text),
                      weight: FontWeight.w700)),
            ),
            const SizedBox(height: 2),
            Text(foot, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.muted, fontSize: 11.5)),
          ]),
        ),
      ),
    );
  }
}

// ── Service ──

class _ServiceTab extends StatelessWidget {
  const _ServiceTab({required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final unit = context.watch<SettingsRepository>().unitsHelper.distance;
    final odo = car.care.odometerKm;
    final sorted = car.care.sorted();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.label('Odometer'), style: t.labelStyle),
            Text(odo == null ? 'Not set' : '${groupThousands(unit.fromKm(odo).round())} ${unit.label}',
                style: t.number(24, weight: FontWeight.w700, color: odo == null ? t.muted : t.text)),
            if (car.care.odometerUpdated != null)
              Text('updated ${agoText(car.care.odometerUpdated!)}${car.care.odometerSource == 'car' ? ' from the car' : car.care.odometerSource == 'trip' ? ' by trip tracking' : ''}',
                  style: TextStyle(color: t.muted, fontSize: 12)),
          ]),
        ),
        OutlinedButton(onPressed: () => editCarOdometer(context, car), child: const Text('Update')),
      ]),
      const SizedBox(height: 10),
      if (car.care.scheduleSource.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text('Schedule: ${car.care.scheduleSource}', style: TextStyle(color: t.muted, fontSize: 12)),
        ),
      for (final (item, st) in sorted) _ServiceLine(item: item, status: st, unit: unit, onTap: () => _openIn(context, car, Section.care)),
      if (sorted.isEmpty) Text('No service items yet.', style: TextStyle(color: t.muted)),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: () => _openIn(context, car, Section.care),
        icon: const Icon(Icons.build_outlined, size: 18),
        label: const Text('Record a service in Care'),
      ),
    ]);
  }
}

// ── Codes + readiness ──

class _CodesTab extends StatelessWidget {
  const _CodesTab({required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final v = context.watch<VehicleRepository>();
    final live = garage.connectedId == car.id;
    final s = car.snapshot;
    final codes = s.dtcs;
    final r = s.readiness;
    final mods = s.modules;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(codes == null ? Icons.help_outline_rounded : (codes.isEmpty ? Icons.verified_rounded : Icons.warning_amber_rounded),
            color: codes == null ? t.muted : (codes.isEmpty ? t.ok : t.danger), size: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              codes == null
                  ? 'Codes not read yet'
                  : codes.isEmpty
                      ? 'No trouble codes'
                      : '${codes.length} trouble code${codes.length == 1 ? '' : 's'}',
              style: TextStyle(color: t.text, fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(
              s.codesAt == null
                  ? (live ? 'Reading…' : 'Connect to this car to read them.')
                  : '${live ? 'Live · ' : ''}read ${agoText(s.codesAt!)}${r == null ? '' : ' · check-engine light ${r.milOn ? 'ON' : 'off'}'}',
              style: TextStyle(color: t.muted, fontSize: 12.5),
            ),
          ]),
        ),
        if (live && v.busy) SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
      ]),
      if (codes != null && codes.isNotEmpty) ...[
        const SizedBox(height: 10),
        for (final d in codes) _DtcRow(d: d),
      ],
      if (s.freeze?.triggerDtc != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Freeze frame saved for ${s.freeze!.triggerDtc} (${s.freeze!.values.length} values). Open Codes to see it.',
              style: TextStyle(color: t.muted, fontSize: 12.5)),
        ),
      if (mods != null) ...[
        const SizedBox(height: 12),
        _ModulesLine(mods: mods, at: s.modulesAt),
      ],
      const SizedBox(height: 14),
      Text(t.label('Readiness'), style: t.labelStyle.copyWith(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
      const SizedBox(height: 6),
      if (r == null)
        Text('Not read yet. Readiness shows whether the car is ready for an emissions inspection.',
            style: TextStyle(color: t.muted, fontSize: 13, height: 1.35))
      else
        _ReadinessBlock(key: ValueKey('readiness-${car.id}'), r: r, at: s.readinessAt, vin: car.vin),
      const SizedBox(height: 12),
      Row(children: [
        if (live) ...[
          Expanded(
            child: OutlinedButton.icon(
              onPressed: v.busy ? null : v.readCodes,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Read again'),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _openIn(context, car, Section.codes),
            icon: const Icon(Icons.warning_amber_rounded, size: 18),
            label: const Text('Open Codes'),
          ),
        ),
      ]),
    ]);
  }
}

class _DtcRow extends StatelessWidget {
  const _DtcRow({required this.d});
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 64,
          padding: const EdgeInsets.symmetric(vertical: 4),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: t.mono ? t.surfaceHigh : color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(t.radius * 0.35)),
          child: Text(d.code, style: t.number(14, color: color, weight: FontWeight.w700)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.description, style: TextStyle(color: t.text, fontSize: 13.5, height: 1.3)),
            Text('${d.kind.label}${d.ecu.isEmpty ? '' : ' · ECU ${d.ecu}'}', style: TextStyle(color: t.muted, fontSize: 11.5)),
          ]),
        ),
      ]),
    );
  }
}

class _ModulesLine extends StatelessWidget {
  const _ModulesLine({required this.mods, required this.at});
  final List<ModuleResult> mods;
  final DateTime? at;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final present = mods.where((m) => m.present).length;
    final codes = mods.fold<int>(0, (a, m) => a + m.dtcs.length);
    return Row(children: [
      Icon(Icons.account_tree_outlined, size: 18, color: t.muted),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          'Module scan: $present of ${mods.length} answered · $codes module code${codes == 1 ? '' : 's'}'
          '${at == null ? '' : ' · ${agoText(at!)}'}',
          style: TextStyle(color: t.text, fontSize: 13),
        ),
      ),
    ]);
  }
}

class _ReadinessBlock extends StatefulWidget {
  const _ReadinessBlock({super.key, required this.r, required this.at, required this.vin});
  final MonitorStatus r;
  final DateTime? at;
  final String? vin;
  @override
  State<_ReadinessBlock> createState() => _ReadinessBlockState();
}

class _ReadinessBlockState extends State<_ReadinessBlock> {
  bool _guide = false;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final packs = context.watch<PackRepository>();
    final r = widget.r;
    final avail = r.monitors.entries.where((e) => e.value.$1).toList();
    final incomplete = avail.where((e) => !e.value.$2).length;
    final guides = (packs.packFor(widget.vin) ?? packs.active)?.data.guidesFor('readiness', widget.vin) ?? const <ServiceGuide>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
        incomplete == 0
            ? 'All monitors complete. Ready for an emissions inspection.'
            : '$incomplete monitor${incomplete == 1 ? '' : 's'} not complete yet. Drive normally for a few days.',
        style: TextStyle(color: incomplete == 0 ? t.ok : t.warn, fontSize: 13, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 6),
      LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth >= 480 ? (c.maxWidth - 10) / 2 : c.maxWidth;
        return Wrap(spacing: 10, children: [
          for (final e in avail)
            SizedBox(
              width: w,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Icon(e.value.$2 ? Icons.check_circle_rounded : Icons.pending_rounded, size: 16, color: e.value.$2 ? t.ok : t.warn),
                  const SizedBox(width: 8),
                  Expanded(child: Text(e.key, style: TextStyle(color: t.text, fontSize: 13))),
                ]),
              ),
            ),
        ]);
      }),
      Text('${r.isDiesel ? 'Compression' : 'Spark'} ignition · ${r.dtcCount} confirmed code(s)${widget.at == null ? '' : ' · ${agoText(widget.at!)}'}',
          style: TextStyle(color: t.muted, fontSize: 11.5)),
      if (guides.isNotEmpty && incomplete > 0) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _guide = !_guide),
            icon: Icon(_guide ? Icons.expand_less_rounded : Icons.menu_book_outlined, size: 18),
            label: Text(_guide ? 'Hide the drive cycle' : 'How to complete the monitors (manual drive cycle)'),
          ),
        ),
        if (_guide)
          for (final g in guides) ManualGuideBlock(g),
      ],
    ]);
  }
}

// ── Details ──

class _DetailsTab extends StatelessWidget {
  const _DetailsTab({required this.car});
  final GarageCar car;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository>();
    final packs = context.watch<PackRepository>();
    final v = context.watch<VehicleRepository>();
    final live = garage.connectedId == car.id;
    final s = car.snapshot;
    final info = car.vinInfo;
    final packModel = packs.modelFor(car.vin);
    Widget kv(String k, String? val) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 138, child: Text(k, style: TextStyle(color: t.muted, fontSize: 13.5))),
            Expanded(
                child: SelectableText((val ?? '').isEmpty ? '—' : val!,
                    style: TextStyle(color: t.text, fontWeight: FontWeight.w500, fontSize: 13.5))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(t.label('VIN'), style: t.labelStyle),
      const SizedBox(height: 4),
      SelectableText(car.vin ?? 'Not known', style: t.number(19, weight: FontWeight.w700, color: car.vin == null ? t.muted : t.text).copyWith(letterSpacing: 1.3)),
      if (car.vin == null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            car.fingerprint != null
                ? 'This car does not report a VIN over OBD (common before ~2005). Revline knows it by its engine computer.'
                : 'Add the VIN (Edit) so Revline recognises this car when you connect.',
            style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35),
          ),
        ),
      const SizedBox(height: 10),
      if (info != null) ...[
        kv('Manufacturer', info.manufacturer),
        kv('Model', car.model ?? GarageCar.shortModel(packModel)),
        kv('Model year', '${car.year ?? info.modelYear ?? '?'}'),
        kv('Region', info.region),
        kv('Plant code', info.plant),
        kv('Serial', info.serial),
        kv('Check digit', info.checkDigitOk ? 'Valid' : 'Not used (normal outside North America)'),
      ] else ...[
        kv('Make', car.make),
        kv('Model', car.model),
        kv('Year', car.year?.toString()),
      ],
      kv('Engine', car.engineOrDecoded),
      const SizedBox(height: 8),
      Text(t.label('Engine computer'), style: t.labelStyle.copyWith(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
      kv('Name', s.ecuName),
      kv('Calibration ID', s.calId),
      kv('Protocol', s.protocol),
      kv('Supported sensors', s.supportedCount == null ? null : '${s.supportedCount} PIDs'),
      const SizedBox(height: 8),
      Text(t.label('Adapter'), style: t.labelStyle.copyWith(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
      kv('Last used', [?s.link, ?s.adapter].join(' · ')),
      kv('Firmware', s.adapterVersion),
      kv('Battery', s.voltage == null ? null : '${s.voltage!.toStringAsFixed(1)} V · ${agoText(s.voltageAt!)}'),
      kv('Last connected', live ? 'Now' : (car.lastSeen == null ? 'Never' : agoText(car.lastSeen!))),
      if (live) ...[
        kv('Refresh rate', '${v.hz.toStringAsFixed(1)} Hz'),
        kv('Reconnects', '${v.reconnects}'),
        const SizedBox(height: 10),
        const AdapterSelfTestCard(),
        const SizedBox(height: 10),
        const VehicleInfoTypesCard(),
        if (v.info?.isClone ?? false) ...[
          const SizedBox(height: 10),
          Text(
            'This looks like a clone ELM327 (reports v1.5/v2.1 but no device ID). '
            'Most basics work; refresh rate, multi-sensor requests and stability are often worse. '
            'If you see drops, an OBDLink or vLinker adapter is a big upgrade.',
            style: TextStyle(color: t.warn, fontSize: 12.5, height: 1.4),
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: v.refreshIdentity, icon: const Icon(Icons.refresh_rounded, size: 18), label: const Text('Read again')),
      ],
      const SizedBox(height: 8),
      Text('Added ${dateText(car.added)}${car.demo ? ' · built-in demo car' : ''}', style: TextStyle(color: t.muted, fontSize: 11.5)),
    ]);
  }
}

/// Read-only Mode 09 capability discovery for the connected adapter.
class VehicleInfoTypesCard extends StatefulWidget {
  const VehicleInfoTypesCard({super.key});
  @override
  State<VehicleInfoTypesCard> createState() => _VehicleInfoTypesCardState();
}

class _VehicleInfoTypesCardState extends State<VehicleInfoTypesCard> {
  Map<String, Set<int>>? results;
  String? error;
  bool running = false;

  Future<void> read(VehicleRepository v) async {
    setState(() { running = true; error = null; results = null; });
    try {
      final data = await v.exclusive((c) => c.discoverVehicleInfoTypes());
      if (mounted) setState(() => results = data);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VehicleRepository>();
    final t = context.rev;
    return RevCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Vehicle information support', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
      Text('Discover the Mode 09 information types reported by each ECU.', style: TextStyle(color: t.muted)),
      TextButton(onPressed: running || !v.isConnected || v.isDongle ? null : () => read(v),
          child: Text(running ? 'Reading…' : 'Discover')),
      if (error != null) Text(error!, style: TextStyle(color: t.danger)),
      if (results != null && results!.isEmpty) const Text('No information types reported.'),
      if (results != null)
        for (final entry in results!.entries)
          Text('${entry.key}: ${(entry.value.toList()..sort()).map((n) => n.toRadixString(16).padLeft(2, '0').toUpperCase()).join(', ')}',
              style: TextStyle(color: t.text)),
    ]));
  }
}

/// Chip check, response time, multi-sensor and long-message support for the
/// adapter in use (connected car only).
class AdapterSelfTestCard extends StatefulWidget {
  const AdapterSelfTestCard({super.key});
  @override
  State<AdapterSelfTestCard> createState() => _AdapterSelfTestCardState();
}

class _AdapterSelfTestCardState extends State<AdapterSelfTestCard> {
  AdapterReport? report;
  bool testing = false;
  String? testError;

  Future<void> _runTest(VehicleRepository v) async {
    setState(() {
      testing = true;
      testError = null;
    });
    try {
      final r = await v.exclusive((c) => runAdapterSelfTest(c.session, supported: c.supportedPids));
      if (mounted) setState(() => report = r);
    } catch (e) {
      if (mounted) setState(() => testError = '$e');
    } finally {
      if (mounted) setState(() => testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final v = context.watch<VehicleRepository>();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: t.surfaceHigh.withValues(alpha: t.glass ? 0.5 : 1), borderRadius: BorderRadius.circular(t.radius * 0.6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Adapter self-test', style: TextStyle(color: t.text, fontSize: 15, fontWeight: FontWeight.w600)),
              Text('Chip check, response time, multi-sensor and long-message support. About 5 seconds.',
                  style: TextStyle(color: t.muted, fontSize: 12.5)),
            ]),
          ),
          const SizedBox(width: 12),
          testing
              ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: t.accent))
              : OutlinedButton(
                  onPressed: v.isConnected && !v.isDongle ? () => _runTest(v) : null, child: Text(report == null ? 'Run test' : 'Run again')),
        ]),
        if (testError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(testError!, style: TextStyle(color: t.danger))),
        if (report != null) ...[
          const SizedBox(height: 12),
          Row(children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(t.radius * 0.6)),
              child: Text(report!.grade, style: t.number(26, color: report!.grade == 'D' ? t.danger : t.text, weight: FontWeight.w800)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(report!.chip ?? '', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                Text(report!.summary, style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.35)),
              ]),
            ),
          ]),
          const SizedBox(height: 6),
          for (final c in report!.checks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(
                  switch (c.result) {
                    CheckResult.pass => Icons.check_circle_outline_rounded,
                    CheckResult.warn => Icons.error_outline_rounded,
                    CheckResult.fail => Icons.cancel_outlined,
                    CheckResult.info => Icons.info_outline_rounded,
                  },
                  size: 17,
                  color: c.result == CheckResult.fail ? t.danger : (c.result == CheckResult.warn ? t.warn : t.muted),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${c.name}  ', style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
                    TextSpan(text: c.detail, style: TextStyle(color: t.muted)),
                  ]), style: const TextStyle(fontSize: 12.5, height: 1.35)),
                ),
              ]),
            ),
        ],
      ]),
    );
  }
}

/// "Showing: Audi A5 ▾" strip for tabs that follow the loaded car (Care,
/// Codes offline). The menu loads another garage car.
class LoadedCarBar extends StatelessWidget {
  const LoadedCarBar({super.key, this.caption = 'Care for'});
  final String caption;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final garage = context.watch<GarageRepository?>();
    final packs = context.watch<PackRepository>();
    final car = garage?.loaded;
    if (garage == null || car == null) return const SizedBox.shrink();
    final live = garage.connectedId == car.id;
    final others = garage.ordered.where((c) => c.id != car.id).toList();
    final body = Row(children: [
      Icon(car.demo ? Icons.science_outlined : Icons.directions_car_filled_rounded, size: 20, color: live ? t.ok : t.selection),
      const SizedBox(width: 10),
      Expanded(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: '$caption  ', style: TextStyle(color: t.muted)),
            TextSpan(text: carTitle(packs, car), style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
            if (live) TextSpan(text: '  · live', style: TextStyle(color: t.ok, fontWeight: FontWeight.w600)),
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14),
        ),
      ),
      if (others.isNotEmpty) ...[
        const SizedBox(width: 6),
        Text('Switch', style: TextStyle(color: t.selection, fontWeight: FontWeight.w600, fontSize: 13)),
        Icon(Icons.arrow_drop_down_rounded, color: t.selection),
      ],
    ]);
    if (others.isEmpty) {
      return Padding(padding: const EdgeInsets.fromLTRB(4, 2, 4, 10), child: body);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PopupMenuButton<String>(
        key: const ValueKey('loaded-car-switch'),
        tooltip: 'Load another car',
        position: PopupMenuPosition.under,
        onSelected: garage.load,
        itemBuilder: (_) => [
          for (final c in others)
            PopupMenuItem(
              value: c.id,
              child: Row(children: [
                Icon(c.demo ? Icons.science_outlined : Icons.directions_car_outlined, size: 18, color: t.muted),
                const SizedBox(width: 10),
                Flexible(child: Text(carTitle(packs, c), overflow: TextOverflow.ellipsis)),
              ]),
            ),
        ],
        child: Padding(padding: const EdgeInsets.fromLTRB(4, 6, 0, 6), child: body),
      ),
    );
  }
}
