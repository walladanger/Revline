import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/drives/drive_io.dart' show isDesktopPlatform, revealInFolder;
import '../../../data/services/log/debug_log.dart';
import '../../core/tokens.dart';
import '../../core/widgets/pill_tabs.dart';
import '../../core/widgets/surfaces.dart';
import '../debuglog/debug_export_sheet.dart';
import '../debuglog/debug_log_view.dart' show LogFilesTab, debugLogOf;
import '../debuglog/log_live_view.dart';
import 'logging_view.dart';

/// The debug log, restyled: settings, the live view and the files.
class DebugTab extends StatefulWidget {
  const DebugTab({super.key});

  @override
  State<DebugTab> createState() => _DebugTabState();
}

class _DebugTabState extends State<DebugTab> {
  int _sub = 0;
  static const _names = ['settings', 'live', 'files'];

  @override
  Widget build(BuildContext context) {
    final log = debugLogOf(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: PillTabs(
          labels: const ['Settings', 'Live', 'Files'],
          index: _sub,
          onTap: (i) => setState(() => _sub = i),
          keyOf: (i, _) => ValueKey('debug:tab:${_names[i]}'),
        ),
      ),
      Expanded(
        child: switch (_sub) {
          0 => _DebugSettings(log: log),
          1 => LogLiveView(log: log),
          _ => LogFilesTab(log: log),
        },
      ),
    ]);
  }
}

class _DebugSettings extends StatelessWidget {
  const _DebugSettings({required this.log});
  final DebugLog log;

  static const _blurbs = {
    DebugLevel.basic: 'Connections, results, warnings and errors. Small files.',
    DebugLevel.detailed: 'Plus each step with timings, polling rates and settings changes.',
    DebugLevel.verbose: 'Plus every adapter message and raw bytes. Big files; use it when asked.',
  };

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final s = context.watch<SettingsRepository>();
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) {
        final path = log.currentPath;
        return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          if (log.writeError != null) ...[
            RevCard(
              key: const ValueKey('debug:writeError'),
              highlight: t.danger,
              child: Text(
                "Can't write the debug log file (${log.writeError}). New lines are kept in memory and show under Live.",
                style: TextStyle(color: t.text, height: 1.4),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (log.previousRunClean == false) ...[
            RevCard(
              key: const ValueKey('debug:endedEarly'),
              highlight: t.warn,
              child: Text(
                'The last run ended without closing (a crash, or the system closed the app). '
                'Its log is under Files, marked “ended early”.',
                style: TextStyle(color: t.text, height: 1.4),
              ),
            ),
            const SizedBox(height: 8),
          ],
          const SectionLabel('Level'),
          RevCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              for (final l in DebugLevel.values)
                CheckRow(
                  key: ValueKey('debug:level:${l.name}'),
                  title: l.label,
                  subtitle: _blurbs[l],
                  selected: s.debugLevel == l,
                  onTap: () => s.setDebugLevel(l),
                ),
            ]),
          ),
          const SectionLabel('Size limit'),
          RevCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ChoiceRow<int>(
              key: const ValueKey('debug:cap'),
              title: 'All debug logs together',
              subtitle: 'Older logs are deleted past this. The run being written and the one before it are always kept. '
                  'A new file starts each launch and every 20 MB.',
              values: SettingsRepository.debugCapChoicesMb,
              selected: s.debugCapMb,
              label: (mb) => '$mb MB',
              onChanged: s.setDebugCapMb,
              keyPrefix: 'debug:cap',
            ),
          ),
          const SectionLabel('This run'),
          RevCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                path == null ? 'Not writing to a file yet — lines are kept in memory.' : 'Writing to',
                style: TextStyle(color: t.muted),
              ),
              if (path != null) ...[
                const SizedBox(height: 4),
                SelectableText(path, style: TextStyle(color: t.text, height: 1.35)),
              ],
              if (path != null && isDesktopPlatform) ...[
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () => revealInFolder(path),
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: const Text('Show in folder'),
                ),
              ],
            ]),
          ),
          const SectionLabel('Share'),
          RevCard(
            child: Row(children: [
              Expanded(
                child: Text(
                  'Export makes a zip you can send. You choose whether to hide your VIN, adapter IDs, '
                  'network addresses and folder paths.',
                  style: TextStyle(color: t.muted, height: 1.4),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonal(onPressed: () => showDebugExport(context, log), child: const Text('Export…')),
            ]),
          ),
        ]);
      },
    );
  }
}
