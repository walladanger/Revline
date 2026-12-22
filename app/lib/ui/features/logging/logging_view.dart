import 'package:material_ui/material_ui.dart';

import '../../core/tokens.dart';
import '../../core/widgets/pill_tabs.dart';
import '../debuglog/debug_export_sheet.dart';
import '../debuglog/debug_log_view.dart' show debugLogOf;
import 'benchmark_tab.dart';
import 'debug_tab.dart';
import 'quality_tab.dart';
import 'recording_tab.dart';

/// Opens Settings → Data logging & diagnostics on [tab]
/// (0 Recording, 1 Quality, 2 Benchmark, 3 Debug log).
Future<void> openLoggingView(BuildContext context, {int tab = 0}) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'Data logging & diagnostics'),
        builder: (_) => LoggingView(initialTab: tab),
      ),
    );

/// Settings → Data logging & diagnostics (PROD-040.47): what Record records,
/// data quality, the adapter benchmark and the debug log, in the app's own
/// cards and pill tabs (the old Debug log page had its own Material look).
class LoggingView extends StatefulWidget {
  const LoggingView({super.key, this.initialTab = 0});
  final int initialTab;

  static const tabs = ['Recording', 'Quality', 'Benchmark', 'Debug log'];

  @override
  State<LoggingView> createState() => _LoggingViewState();
}

class _LoggingViewState extends State<LoggingView> {
  late int _tab = widget.initialTab.clamp(0, LoggingView.tabs.length - 1);

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: t.bg,
        foregroundColor: t.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text('Data logging & diagnostics'),
        actions: [
          if (_tab == 3)
            TextButton.icon(
              key: const ValueKey('debug:export'),
              onPressed: () => showDebugExport(context, debugLogOf(context)),
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('Export…'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: PillTabs(
                labels: LoggingView.tabs,
                index: _tab,
                onTap: (i) => setState(() => _tab = i),
                keyOf: (i, _) => ValueKey('logging:tab:$i'),
              ),
            ),
            Expanded(
              child: switch (_tab) {
                0 => const RecordingTab(),
                1 => const QualityTab(),
                2 => const BenchmarkTab(),
                _ => const DebugTab(),
              },
            ),
          ]),
        ),
      ),
    );
  }
}

/// A row of fixed choices, in the same segmented style as Settings → Units.
/// Each choice's label carries the key `<keyPrefix>:<value>`.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
    required this.keyPrefix,
  });
  final String title;
  final String? subtitle;
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(color: t.text, fontSize: 16)),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(subtitle!, style: TextStyle(color: t.muted, height: 1.35)),
        ],
        const SizedBox(height: 8),
        SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final v in values) ButtonSegment(value: v, label: Text(label(v), key: ValueKey('$keyPrefix:$v'))),
          ],
          selected: {selected},
          onSelectionChanged: (x) => onChanged(x.first),
        ),
      ]),
    );
  }
}

/// One choice of a list, as a card row with a check (no radio buttons).
class CheckRow extends StatelessWidget {
  const CheckRow({super.key, required this.title, this.subtitle, required this.selected, required this.onTap});
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return ListTile(
      onTap: onTap,
      title: Text(title, style: TextStyle(color: t.text, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
      subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: t.muted)),
      trailing: Icon(
        selected ? Icons.check_circle_rounded : Icons.circle_outlined,
        color: selected ? t.accent : t.muted.withValues(alpha: 0.5),
      ),
    );
  }
}
