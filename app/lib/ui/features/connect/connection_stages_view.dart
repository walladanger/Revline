import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../core/tokens.dart';

/// Conspicuous label for every demo/simulator connection.
class SimulatedConnectionBanner extends StatelessWidget {
  const SimulatedConnectionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Container(
      key: const ValueKey('simulated-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: t.warn.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(t.radius * 0.55),
        border: Border.all(color: t.warn.withValues(alpha: 0.8)),
      ),
      child: Row(children: [
        Icon(Icons.science_rounded, color: t.warn, semanticLabel: 'Simulated connection'),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'SIMULATED / DEMO — NOT REAL VEHICLE HARDWARE',
            style: TextStyle(color: t.warn, fontWeight: FontWeight.w800, letterSpacing: 0.3),
          ),
        ),
      ]),
    );
  }
}

/// Vertical eight-stage checklist driven by a redacted [HandshakeAttemptSnapshot].
///
/// Each row is expandable and reports real TX/RX evidence, unsupported
/// optional commands, error and recovery text, and per-stage elapsed time.
class ConnectionStagesChecklist extends StatelessWidget {
  const ConnectionStagesChecklist({super.key, required this.snapshot});

  final HandshakeAttemptSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot.isSimulated) ...[
          const SimulatedConnectionBanner(),
          const SizedBox(height: 10),
        ],
        for (final stage in snapshot.stages) ...[
          _StageTile(stage: stage),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _StageTile extends StatefulWidget {
  const _StageTile({required this.stage});
  final HandshakeStageSnapshot stage;

  @override
  State<_StageTile> createState() => _StageTileState();
}

class _StageTileState extends State<_StageTile> {
  bool _expanded = false;

  IconData _icon(HandshakeStageStatus status) => switch (status) {
        HandshakeStageStatus.pending => Icons.radio_button_unchecked_rounded,
        HandshakeStageStatus.running => Icons.sync_rounded,
        HandshakeStageStatus.passed => Icons.check_circle_rounded,
        HandshakeStageStatus.failed => Icons.error_rounded,
        HandshakeStageStatus.skipped => Icons.skip_next_rounded,
        HandshakeStageStatus.retrying => Icons.replay_rounded,
      };

  Color _color(RevTokens t, HandshakeStageStatus status) => switch (status) {
        HandshakeStageStatus.passed => t.ok,
        HandshakeStageStatus.failed => t.danger,
        HandshakeStageStatus.running || HandshakeStageStatus.retrying => t.accent,
        HandshakeStageStatus.skipped => t.muted,
        HandshakeStageStatus.pending => t.muted,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final stage = widget.stage;
    final statusColor = _color(t, stage.status);
    final elapsed = formatHandshakeDuration(stage.elapsed);
    final summary = stage.summary.trim().isEmpty ? 'Waiting…' : stage.summary.trim();
    final statusText = stage.status.label;
    final semanticLabel =
        '${stage.id.order} of 8, ${stage.id.title}, $statusText, $summary, elapsed $elapsed';
    final hasDetails = stage.evidence.isNotEmpty ||
        stage.unsupportedOptional.isNotEmpty ||
        (stage.error?.trim().isNotEmpty ?? false) ||
        (stage.recovery?.trim().isNotEmpty ?? false);

    return Semantics(
      container: true,
      button: true,
      expanded: _expanded,
      label: semanticLabel,
      child: Container(
        key: ValueKey('stage-tile-${stage.id.name}'),
        decoration: BoxDecoration(
          color: t.surfaceHigh,
          borderRadius: BorderRadius.circular(t.radius * 0.55),
          border: Border.all(
            color: stage.status == HandshakeStageStatus.failed
                ? t.danger.withValues(alpha: 0.7)
                : (stage.isActive ? t.accent.withValues(alpha: 0.65) : t.outline),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            key: ValueKey('stage-toggle-${stage.id.name}'),
            borderRadius: BorderRadius.circular(t.radius * 0.55),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(_icon(stage.status), color: statusColor, size: 22, semanticLabel: statusText),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      '${stage.id.order}. ${stage.id.title}',
                      style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 14.5),
                    ),
                    const SizedBox(height: 3),
                    Row(children: [
                      Text(
                        statusText,
                        key: ValueKey('stage-status-${stage.id.name}'),
                        style: TextStyle(color: statusColor, fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          elapsed,
                          style: TextStyle(color: t.muted, fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    Text(summary, style: TextStyle(color: t.muted, fontSize: 13, height: 1.35)),
                  ]),
                ),
                const SizedBox(width: 6),
                Icon(
                  hasDetails ? (_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded) : Icons.remove_rounded,
                  color: t.muted,
                  size: 20,
                ),
              ]),
            ),
          ),
          if (_expanded)
            Padding(
              key: ValueKey('stage-details-${stage.id.name}'),
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Divider(color: t.outline, height: 8),
                if (stage.evidence.isEmpty)
                  Text('No TX/RX evidence recorded for this stage.',
                      style: TextStyle(color: t.muted, fontSize: 12.5))
                else
                  for (final (i, line) in stage.evidence.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '[${line.prefix}] ${line.text}',
                        key: ValueKey('stage-evidence-${stage.id.name}-$i'),
                        style: TextStyle(
                          color: line.direction == HandshakeEvidenceDirection.info ? t.muted : t.text,
                          fontSize: 12.5,
                          fontFamily: 'monospace',
                          height: 1.3,
                        ),
                      ),
                    ),
                if (stage.unsupportedOptional.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('Unsupported optional: ${stage.unsupportedOptional.join(', ')}',
                      style: TextStyle(color: t.warn, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ],
                if (stage.error?.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: 6),
                  Text('Error: ${stage.error!.trim()}', style: TextStyle(color: t.danger, fontSize: 12.5, height: 1.3)),
                ],
                if (stage.recovery?.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: 6),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lightbulb_outline_rounded, color: t.accent, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text('Recovery: ${stage.recovery!.trim()}',
                          style: TextStyle(color: t.text, fontSize: 12.5, height: 1.35)),
                    ),
                  ]),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}
