import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

enum BadgeLevel { green, amber, red }

/// Traffic-light colours for data quality. Fixed on every preset: the
/// monochrome Studio presets draw ok/warn in grey, and here the colour is
/// the message.
const qualityGreen = Color(0xFF4ADE80);
const qualityAmber = Color(0xFFF5B942);

/// Green from [greenPct] fresh (default 90 %), amber from 80 %, red below.
/// Null for drives with no saved quality (before PROD-040.18).
BadgeLevel? badgeLevel(QualitySummary? q, int greenPct) {
  if (q == null) return null;
  final pct = q.fresh * 100;
  if (pct >= greenPct) return BadgeLevel.green;
  if (pct >= 80) return BadgeLevel.amber;
  return BadgeLevel.red;
}

String badgeText(QualitySummary q) => '${(q.fresh * 100).floor()} % fresh';

/// "92 % fresh" in green, amber or red.
class QualityBadge extends StatelessWidget {
  const QualityBadge({super.key, required this.q, required this.greenPct});
  final QualitySummary? q;
  final int greenPct;

  @override
  Widget build(BuildContext context) {
    final level = badgeLevel(q, greenPct);
    if (level == null) return const SizedBox.shrink();
    final t = context.rev;
    final color = switch (level) {
      BadgeLevel.green => qualityGreen,
      BadgeLevel.amber => qualityAmber,
      BadgeLevel.red => t.danger,
    };
    final spells = q!.lowSpells;
    return Tooltip(
      message: spells == 0
          ? 'Data quality: ${badgeText(q!)}'
          : 'Data quality: ${badgeText(q!)} · $spells low spell${spells == 1 ? '' : 's'}, ${q!.lowSeconds.round()} s',
      child: Pill(label: badgeText(q!), icon: Icons.verified_outlined, color: color),
    );
  }
}
