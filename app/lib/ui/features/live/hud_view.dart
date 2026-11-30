import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/widgets/gauges.dart';

/// Full-screen head-up display. Mirrored by default so it reads correctly
/// when the phone lies on the dash and reflects in the windshield at night.
Future<void> openHud(BuildContext context) async {
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  try {
    await WakelockPlus.enable();
  } catch (_) {}
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'HUD'), fullscreenDialog: true, builder: (_) => const HudView()));
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
}

class HudView extends StatefulWidget {
  const HudView({super.key});
  @override
  State<HudView> createState() => _HudViewState();
}

class _HudViewState extends State<HudView> {
  bool mirror = true;
  int colour = 0;
  static const colours = [Color(0xFF7CF7FF), Color(0xFF8CFF7A), Color(0xFFFFFFFF), Color(0xFFFFC14D)];

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VehicleRepository>();
    final u = context.watch<SettingsRepository>().unitsHelper;
    final c = colours[colour];
    final speedDef = pidById[0x0D]!;
    final rpm = v.values[0x0C];
    final hot = v.visibleAlarms.isNotEmpty;
    String val(int pid) => '${u.format(pidById[pid]!, v.values[pid])} ${u.unit(pidById[pid]!)}';

    final body = LayoutBuilder(builder: (context, box) {
      final big = (box.maxHeight * 0.5).clamp(80.0, 360.0);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
        child: Column(children: [
          SizedBox(
            height: 26,
            child: CustomPaint(
              size: Size.infinite,
              painter: SegmentPainter(
                fraction: ((rpm ?? 0) / 8000).clamp(0.0, 1.0),
                segments: 32,
                on: c,
                off: c.withValues(alpha: 0.10),
                hot: const Color(0xFFFF4D4D),
                hotFrom: 6500 / 8000,
                radius: 3,
              ),
            ),
          ),
          Expanded(
            child: FittedBox(
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(u.format(speedDef, v.values[0x0D]),
                    style: TextStyle(
                        color: c,
                        fontSize: big,
                        fontWeight: FontWeight.w800,
                        height: 1,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                const SizedBox(width: 12),
                Text(u.unit(speedDef), style: TextStyle(color: c.withValues(alpha: 0.7), fontSize: big * 0.22)),
              ]),
            ),
          ),
          DefaultTextStyle(
            style: TextStyle(color: c.withValues(alpha: 0.85), fontSize: 26, fontWeight: FontWeight.w600),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              Text('${u.format(pidById[0x0C]!, rpm)} rpm'),
              Text(val(0x05)),
              if (v.values[CPid.economy] != null) Text(val(CPid.economy)),
            ]),
          ),
          if (hot)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text('⚠ ${pidById[v.visibleAlarms.first.rule.pid]?.label ?? 'Alarm'}',
                  style: const TextStyle(color: Color(0xFFFF4D4D), fontSize: 28, fontWeight: FontWeight.w800)),
            ),
        ]),
      );
    });

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => mirror = !mirror),
          onDoubleTap: () => setState(() => colour = (colour + 1) % colours.length),
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(mirror ? -1 : 1, 1, 1),
            child: body,
          ),
        ),
        SafeArea(
          child: Row(children: [
            IconButton(
              tooltip: 'Close HUD',
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: c.withValues(alpha: 0.5)),
            ),
            Text(mirror ? 'Mirrored · tap to flip · double-tap for colour' : 'Tap to mirror · double-tap for colour',
                style: TextStyle(color: c.withValues(alpha: 0.35), fontSize: 12)),
          ]),
        ),
      ]),
    );
  }
}
