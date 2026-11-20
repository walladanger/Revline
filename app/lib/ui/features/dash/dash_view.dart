import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/link_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/units.dart';
import 'dash_painters.dart';

/// Full-screen cluster. Uses this device's adapter, or a linked phone's data
/// when running as the desktop host.
class DashView extends StatefulWidget {
  const DashView({super.key});
  @override
  State<DashView> createState() => _DashViewState();
}

class _DashViewState extends State<DashView> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  DashValues _values(Map<int, double> raw, Units u) {
    double? conv(int pid) {
      final v = raw[pid];
      final p = pidById[pid];
      return v == null || p == null ? null : u.convert(p, v);
    }

    final mapK = raw[0x0B], baroK = raw[0x33] ?? 101.3;
    final boostKpa = mapK == null ? null : mapK - baroK;
    final boost = boostKpa == null ? null : (u.imperial ? boostKpa * 0.145038 : boostKpa / 100);
    final volts = raw[0x42];
    return DashValues(
      rpm: raw[0x0C],
      speed: conv(0x0D),
      coolant: conv(0x05),
      boost: boost,
      throttle: raw[0x11],
      load: raw[0x04],
      volts: volts,
      iat: conv(0x0F),
      fuel: raw[0x2F],
      speedUnit: u.imperial ? 'mph' : 'km/h',
      tempUnit: u.imperial ? '°F' : '°C',
      boostUnit: u.imperial ? 'psi' : 'bar',
      speedMax: u.imperial ? 160 : 260,
      boostMin: u.imperial ? -15 : -1,
      boostMax: u.imperial ? 25 : 1.7,
      tempMin: u.imperial ? 100 : 40,
      tempMax: u.imperial ? 260 : 130,
      tempWarn: u.imperial ? 230 : 110,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    final v = context.watch<VehicleRepository>();
    final link = context.watch<LinkRepository>();
    final u = s.unitsHelper;

    final useRemote = !v.isConnected && link.remoteValues.isNotEmpty;
    final raw = <int, double>{...(useRemote ? link.remoteValues : v.values)};
    raw.putIfAbsent(0x42, () => (useRemote ? link.remoteVoltage : v.voltage) ?? double.nan);
    if (raw[0x42]!.isNaN) raw.remove(0x42);
    final values = _values(raw, u);
    // Make sure the dash's inputs are being polled.
    v.setWatched({0x0C, 0x0D, 0x05, 0x0B, 0x11, 0x2F, 0x33, 0x04, ...s.slots.map((x) => x.pid)});

    final source = v.isConnected
        ? 'This device · ${v.adapterName}'
        : useRemote
            ? 'Linked: ${link.remoteName.isEmpty ? 'phone' : link.remoteName}'
            : 'No data: connect an adapter or link a phone';

    return ColoredBox(
      color: const Color(0xFF050505),
      child: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final k in DashSkin.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(k.label),
                          selected: s.dashSkin == k,
                          onSelected: (_) => s.setDashSkin(k),
                          backgroundColor: const Color(0xFF151515),
                          selectedColor: t.accent.withValues(alpha: 0.25),
                          labelStyle: TextStyle(color: s.dashSkin == k ? t.accent : Colors.white70),
                          side: const BorderSide(color: Color(0xFF333333)),
                        ),
                      ),
                  ]),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Row(children: [
              Icon(Icons.circle, size: 8, color: v.isConnected || useRemote ? t.ok : Colors.white24),
              const SizedBox(width: 6),
              Expanded(child: Text(source, style: const TextStyle(color: Colors.white54, fontSize: 12))),
              Text(s.dashSkin.blurb, style: const TextStyle(color: Colors.white38, fontSize: 12)),
            ]),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: AspectRatio(
                  aspectRatio: s.dashSkin == DashSkin.twinBar ? 2.4 : 2.6,
                  child: AnimatedBuilder(
                    animation: _anim,
                    builder: (_, _) {
                      final blink = _anim.value < 0.5;
                      return CustomPaint(
                        painter: switch (s.dashSkin) {
                          DashSkin.gt => GtPainter(values, blink),
                          DashSkin.twinBar => TwinBarPainter(values),
                          DashSkin.pursuit => PursuitPainter(values, _anim.value),
                          DashSkin.sportSedan => SportSedanPainter(values, blink),
                          DashSkin.vector => VectorPainter(values),
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
