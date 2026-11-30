import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/vehicle_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/glass_bars.dart';
import '../../core/widgets/surfaces.dart';
import '../../shell.dart';

/// Phone overflow page: an icon-tile grid.
class MoreView extends StatelessWidget {
  const MoreView({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final go = ShellNav.of(context).go;
    Widget tile(Section s, String title, {String? sub}) => RevCard(
          onTap: () => go(s),
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Icon(s.icon, color: t.brightness == Brightness.light ? t.text : t.accent, size: 26),
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
              if (sub != null)
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: t.muted, fontSize: 12)),
            ]),
          ]),
        );
    Widget grid(List<Widget> children) => GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.35,
          children: children,
        );
    return ListView(padding: underBars(context, const EdgeInsets.fromLTRB(16, 0, 16, 24)), children: [
      const SectionLabel('Diagnostics'),
      grid([
        tile(Section.live, 'Live data', sub: 'Gauges & sensors'),
        tile(Section.codes, 'Read & clear faults', sub: 'Codes, freeze frame'),
        tile(Section.vehicle, 'Vehicle information', sub: 'VIN, readiness, adapter'),
        tile(Section.service, 'Service functions', sub: 'Resets, EPB, battery'),
        tile(Section.terminal, 'Terminal', sub: 'Raw AT/OBD console'),
      ]),
      const SizedBox(height: 10),
      RevCard(
        onTap: () async {
          final v = context.read<VehicleRepository>();
          await Clipboard.setData(ClipboardData(text: v.diagnosticsReport()));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Diagnostics copied — paste it to support')),
            );
          }
        },
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Icon(Icons.bug_report_rounded, color: t.muted, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Copy diagnostics',
                style: TextStyle(color: t.text, fontWeight: FontWeight.w600)),
          ),
          Text('for support', style: TextStyle(color: t.muted, fontSize: 12)),
        ]),
      ),
      const SectionLabel('Driving'),
      grid([
        tile(Section.drives, 'Drives', sub: 'Recorded drives & history'),
        tile(Section.dash, 'Dash', sub: '5 full-screen clusters'),
        tile(Section.care, 'Maintenance', sub: 'Service schedule'),
      ]),
      const SectionLabel('App'),
      grid([
        tile(Section.link, 'Desktop link', sub: 'Stream to your PC'),
        tile(Section.settings, 'Settings', sub: 'Style, units'),
      ]),
    ]);
  }
}
