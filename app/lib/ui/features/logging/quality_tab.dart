import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'logging_view.dart';

/// When a value counts as stale, when a recording warns, and badge colours.
class QualityTab extends StatelessWidget {
  const QualityTab({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      const SectionLabel('Values'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ChoiceRow<int>(
          title: 'Stale after',
          subtitle: 'A value older than this is written blank and marked stale, not repeated.',
          values: SettingsRepository.staleAfterChoices,
          selected: s.staleAfterSec,
          label: (v) => '$v s',
          onChanged: s.setStaleAfterSec,
          keyPrefix: 'q:stale',
        ),
      ),
      const SectionLabel('Low-quality warning'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ChoiceRow<int>(
            title: 'Warn below',
            subtitle: 'Share of fresh values over 10 s.',
            values: const [70, 80, 90],
            selected: s.lowFreshPct,
            label: (v) => '$v %',
            onChanged: s.setLowFreshPct,
            keyPrefix: 'q:low',
          ),
          ChoiceRow<int>(
            title: 'Or this many timeouts in 10 s',
            values: const [2, 3, 5],
            selected: s.lowTimeouts,
            label: (v) => '$v',
            onChanged: s.setLowTimeouts,
            keyPrefix: 'q:timeouts',
          ),
          ChoiceRow<int>(
            title: 'Clear the warning at',
            subtitle: 'Fresh share held for 10 s.',
            values: const [85, 90, 95],
            selected: s.recoverFreshPct,
            label: (v) => '$v %',
            onChanged: s.setRecoverFreshPct,
            keyPrefix: 'q:recover',
          ),
          SwitchListTile(
            key: const ValueKey('q:popup'),
            title: Text('Pop-up warning', style: TextStyle(color: t.text)),
            subtitle: Text('Once per low spell. The warning is written into the drive either way.', style: TextStyle(color: t.muted)),
            value: s.qualityPopup,
            onChanged: s.setQualityPopup,
          ),
        ]),
      ),
      const SectionLabel('Drive badge'),
      RevCard(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ChoiceRow<int>(
          title: 'Green from',
          subtitle: 'Amber from 80 %, red below. Raise it for a car that needs a higher bar.',
          values: const [85, 90, 95],
          selected: s.greenPct,
          label: (v) => '$v %',
          onChanged: s.setGreenPct,
          keyPrefix: 'q:green',
        ),
      ),
    ]);
  }
}
