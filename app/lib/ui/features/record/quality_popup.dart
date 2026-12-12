import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../core/tokens.dart';
import '../drives/quality_badge.dart' show qualityAmber;

/// Once per low-quality spell, unless muted for this recording or turned
/// off in Settings → Data logging & diagnostics → Quality.
class QualityWarnings {
  DateTime? _mutedFor;

  bool shouldShow({required bool popupOn, required DateTime? recordingStart}) =>
      popupOn && recordingStart != null && recordingStart != _mutedFor;

  void mute(DateTime? recordingStart) => _mutedFor = recordingStart;
}

/// The low-quality warning. Recording carries on underneath whatever is
/// picked; the same warning is already written into the drive.
Future<void> showQualityPopup(
  BuildContext context,
  QualityLow low,
  List<String> worst, {
  required VoidCallback onStop,
  required VoidCallback onSettings,
  required VoidCallback onMute,
}) async {
  var mute = false;
  final pick = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final t = ctx.rev;
      return StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          key: const ValueKey('quality-popup'),
          icon: const Icon(Icons.warning_amber_rounded, color: qualityAmber),
          title: const Text('Data quality is low'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '${low.staleCount} of ${low.total} sensors stale, ${low.timeouts} timeouts in 10 s. '
              'The adapter isn\'t keeping up, so some values in this recording are old or missing. '
              'They\'re marked in the drive, not repeated.',
              style: TextStyle(color: t.text, height: 1.4),
            ),
            if (worst.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Slowest: ${worst.join(', ')}', style: TextStyle(color: t.muted)),
            ],
            const SizedBox(height: 6),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: mute,
              onChanged: (v) => set(() => mute = v ?? false),
              title: const Text("Don't warn again this recording"),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop('settings'), child: const Text('Open settings')),
            TextButton(onPressed: () => Navigator.of(ctx).pop('stop'), child: const Text('Stop')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop('keep'), child: const Text('Keep recording')),
          ],
        ),
      );
    },
  );
  if (mute) onMute();
  if (pick == 'stop') onStop();
  if (pick == 'settings') onSettings();
}
