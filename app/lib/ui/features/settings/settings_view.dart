import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart' show DebugLevel, DebugLevelX;
import 'package:provider/provider.dart';

import '../../../data/repositories/care_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/storage/data_folder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';
import '../../../data/services/frame_stats.dart';
import '../../../data/services/reminder_service.dart';
import '../debuglog/debug_log_view.dart';
import '../packs/packs_view.dart';
import '../storage/storage_view.dart';
import 'alarm_settings.dart';
import '../../../version.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 0, 16, 32)), children: [
      const SectionLabel('Style'),
      LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / 220).floor().clamp(1, 5);
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: cols == 1 ? 2.6 : 1.15,
          children: [for (final p in Presets.all) _PresetTile(p: p, selected: s.preset.id == p.id, onTap: () => s.setPreset(p))],
        );
      }),
      const SectionLabel('Units'),
      RevCard(
        child: Row(children: [
          Expanded(child: Text('Units', style: TextStyle(color: t.text, fontSize: 16))),
          SegmentedButton<UnitSystem>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: UnitSystem.metric, label: Text('Metric')),
              ButtonSegment(value: UnitSystem.imperial, label: Text('Imperial')),
            ],
            selected: {s.units},
            onSelectionChanged: (x) => s.setUnits(x.first),
          ),
        ]),
      ),
      const SectionLabel('Behaviour'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(children: [
          SwitchListTile(
            title: Text('RPM shift-light bar', style: TextStyle(color: t.text)),
            subtitle: Text('Full-width LED strip above the gauges', style: TextStyle(color: t.muted)),
            value: s.showRpmBar,
            onChanged: s.setShowRpmBar,
          ),
          SwitchListTile(
            title: Text('See-through bars', style: TextStyle(color: t.text)),
            subtitle: Text('Pages scroll under a blurred top and bottom bar. Turn off if scrolling feels slow.',
                style: TextStyle(color: t.muted)),
            value: s.glassBars,
            onChanged: s.setGlassBars,
          ),
          const BarCostLine(),
          SwitchListTile(
            title: Text('Keep screen on while connected', style: TextStyle(color: t.text)),
            value: s.keepScreenOn,
            onChanged: s.setKeepScreenOn,
          ),
          SwitchListTile(
            title: Text('Stop recording when the engine is off', style: TextStyle(color: t.text)),
            subtitle: Text(
                'After 5 minutes with the engine off and not moving, or the car not answering. '
                'Demo car: after 10 minutes with Revline off screen.',
                style: TextStyle(color: t.muted)),
            value: s.autoStopRecording,
            onChanged: s.setAutoStopRecording,
          ),
          SwitchListTile(
            title: Text('Track odometer from vehicle speed', style: TextStyle(color: t.text)),
            subtitle: Text('Keeps Care up to date on cars that don’t report mileage', style: TextStyle(color: t.muted)),
            value: s.autoOdometer,
            onChanged: s.setAutoOdometer,
          ),
        ]),
      ),
      const SectionLabel('Data packs'),
      const DataPacksSettingsCard(),
      const SectionLabel('Alarms'),
      const AlarmSettings(),
      const SectionLabel('Maintenance'),
      const _ReminderSwitch(),
      const SizedBox(height: 10),
      RevCard(
        child: Row(children: [
          Expanded(child: Text('Reset the service schedule to defaults', style: TextStyle(color: t.text))),
          TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Reset schedule?'),
                  content: const Text('This removes your custom items and service history.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reset')),
                  ],
                ),
              );
              if (ok == true && context.mounted) context.read<CareRepository>().resetDefaults();
            },
            child: const Text('Reset'),
          ),
        ]),
      ),
      const SectionLabel('Data'),
      const _DataCard(),
      const SectionLabel('About'),
      RevCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Revline $appVersion', style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 8),
          Text('Adapter: any ELM327-compatible OBD2 adapter over Bluetooth LE, Bluetooth Classic (Android) or Wi-Fi.',
              style: TextStyle(color: t.muted, height: 1.4)),
          const SizedBox(height: 4),
          Text('Local-first: no account, no cloud. Your data stays on your devices.', style: TextStyle(color: t.muted, height: 1.4)),
          const SizedBox(height: 4),
          Text('Formulas per SAE J1979; protocol per the ELM327 datasheet.', style: TextStyle(color: t.muted, height: 1.4)),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => showLicensePage(context: context, applicationName: 'Revline', applicationVersion: appVersion),
            child: const Text('Open-source licences'),
          ),
        ]),
      ),
    ]);
  }
}

/// Settings → Data: where the Revline folder is, and the debug log.
class _DataCard extends StatelessWidget {
  const _DataCard();

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final folder = context.watch<DataFolder?>();
    final level = context.select<SettingsRepository, DebugLevel>((s) => s.debugLevel);
    return RevCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(children: [
        ListTile(
          key: const ValueKey('settings:storage'),
          leading: Icon(Icons.folder_outlined, color: t.text),
          title: Text('Storage', style: TextStyle(color: t.text)),
          subtitle: Text(
            folder == null ? 'Where drives, logs and exports go' : folder.root,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: t.muted),
          ),
          trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
          onTap: folder == null ? null : () => openStorage(context),
        ),
        ListTile(
          key: const ValueKey('settings:debugLog'),
          leading: Icon(Icons.receipt_long_outlined, color: t.text),
          title: Text('Debug log', style: TextStyle(color: t.text)),
          subtitle: Text('${level.label} · view, export or clear', style: TextStyle(color: t.muted)),
          trailing: Icon(Icons.chevron_right_rounded, color: t.muted),
          onTap: () => openDebugLog(context),
        ),
      ]),
    );
  }
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({required this.p, required this.selected, required this.onTap});
  final RevTokens p;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return RevCard(
      selected: selected,
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Mini preview in the preset's own colours.
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [p.bg, p.bg2]),
                  borderRadius: BorderRadius.circular(p.radius * 0.5),
                  border: Border.all(color: p.outline),
                ),
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  for (final c in [p.accent, p.ok, p.warn])
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: p.glass ? Colors.white.withValues(alpha: 0.10) : p.surface,
                          borderRadius: BorderRadius.circular(p.radius * 0.35),
                          border: p.borderWidth > 0 ? Border.all(color: p.outline) : null,
                        ),
                        child: Center(child: Container(width: 14, height: 4, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)))),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(p.name, style: TextStyle(color: t.text, fontWeight: FontWeight.w700))),
              if (selected) Icon(Icons.check_circle_rounded, color: t.accent, size: 18),
            ]),
            Text(p.blurb, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.muted, fontSize: 11.5)),
          ]),
        ),
      ]),
    );
  }
}


class _ReminderSwitch extends StatelessWidget {
  const _ReminderSwitch();

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    return RevCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SwitchListTile(
        title: Text('Maintenance notifications', style: TextStyle(color: t.text)),
        subtitle: Text('Tell me when a Care item becomes due soon or overdue. On this device only.',
            style: TextStyle(color: t.muted)),
        value: s.reminders,
        onChanged: (on) async {
          s.setReminders(on);
          if (on) await context.read<ReminderService>().requestPermission();
        },
      ),
    );
  }
}

/// What the see-through bars cost on this phone: frame times on the Live
/// screen with the bars on and off (see [FrameStats]).
class BarCostLine extends StatelessWidget {
  const BarCostLine({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return ListenableBuilder(
      listenable: FrameStats.instance,
      builder: (context, _) {
        final fs = FrameStats.instance;
        final on = fs.summary(glass: true), off = fs.summary(glass: false);
        final muted = TextStyle(color: t.muted, fontSize: 12.5, height: 1.4);
        TableRow row(String label, FrameSummary? x) => TableRow(children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(label, style: TextStyle(color: t.text, fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              Text(x == null ? '—' : '${x.rasterMs.toStringAsFixed(1)} ms', textAlign: TextAlign.right, style: t.number(13)),
              Text(x == null ? 'not measured' : '${x.slowPercent.toStringAsFixed(1)} % slow',
                  textAlign: TextAlign.right, style: t.number(13, color: t.muted)),
              Text(x == null ? '' : '${x.frames} frames', textAlign: TextAlign.right, style: t.number(12, color: t.muted)),
            ]);
        final diff = on != null && off != null ? on.rasterMs - off.rasterMs : null;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (on == null && off == null)
              Text(
                'Cost on this phone: open Live (connected — the demo works) for 15 seconds, then turn the bars off '
                'here and do the same. Both results show here.',
                style: muted,
              )
            else ...[
              Text('Cost on this phone, measured on Live:', style: muted),
              const SizedBox(height: 4),
              Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: FlexColumnWidth(1.2),
                  1: FlexColumnWidth(1),
                  2: FlexColumnWidth(1.3),
                  3: FlexColumnWidth(1.2),
                },
                children: [row('Bars on', on), row('Bars off', off)],
              ),
              const SizedBox(height: 4),
              if (diff != null)
                Text(
                  'The bars add ${diff.toStringAsFixed(1)} ms per frame: '
                  '${(100 * diff / fs.budgetMs).clamp(-100, 999).toStringAsFixed(0)} % of the '
                  '${fs.budgetMs.toStringAsFixed(1)} ms each frame may take.',
                  style: TextStyle(color: t.text, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.4),
                ),
              Text('ms = time to draw one frame (raster thread), average of the last frames on Live.', style: muted),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: fs.reset, child: const Text('Reset measurements')),
              ),
            ],
          ]),
        );
      },
    );
  }
}
