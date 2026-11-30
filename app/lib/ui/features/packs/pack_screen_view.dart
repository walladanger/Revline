import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../core/tokens.dart';
import '../../core/widgets/gauges.dart';

/// Resolves a pack [PackBinding] to a live reading in display units.
///
/// The pack's [PackBlock] carries the binding + style + range; this resolver
/// supplies the actual value. Returns null when the binding has no live source
/// (the renderer then shows the block's label / a `--` placeholder).
typedef PackValueResolver = GaugeData? Function(PackBinding binding);

/// Resolves a binding to a short text value (for text runs that are live slots).
typedef PackTextResolver = String Function(PackBinding binding);

/// Renders a pack-defined [PackScreen] as a grid of gauges / text / buttons,
/// using the app's existing gauge widgets (`ArcGauge`, `NeedleGauge`, ...).
///
/// This is the app-side consumer of the clean-room `PackScreen` schema: a brand
/// pack can declare a screen, and this widget draws it — no per-screen code.
class PackScreenView extends StatelessWidget {
  const PackScreenView({
    super.key,
    required this.screen,
    required this.resolve,
    this.resolveText,
    this.onButton,
  });

  final PackScreen screen;
  final PackValueResolver resolve;
  final PackTextResolver? resolveText;
  final void Function(String action)? onButton;

  static GaugeStyle styleOf(String? s) => switch (s) {
        'needle' => GaugeStyle.needle,
        'digital' => GaugeStyle.digital,
        'bar' => GaugeStyle.bar,
        _ => GaugeStyle.arc,
      };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in screen.rows) _row(context, row),
      ],
    );
  }

  Widget _row(BuildContext context, PackRow row) => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final cell in row.cells)
            Expanded(flex: cell.colSpan, child: _block(context, cell.block)),
        ],
      );

  Widget _block(BuildContext context, PackBlock b) => switch (b.kind) {
        PackBlockKind.text => _text(context, b),
        PackBlockKind.value => _value(context, b),
        PackBlockKind.bar => _value(context, b, force: GaugeStyle.bar),
        PackBlockKind.button => _button(context, b),
        PackBlockKind.grid => _grid(context, b),
        PackBlockKind.progress => _progress(context, b),
        PackBlockKind.input => _input(context, b),
      };

  Widget _text(BuildContext context, PackBlock b) {
    final t = context.rev;
    if (b.runs.isEmpty) return const SizedBox.shrink();
    final spans = <InlineSpan>[];
    for (final run in b.runs) {
      final live = run.binding != null && resolveText != null ? resolveText!(run.binding!) : run.text;
      spans.add(TextSpan(
        text: run.binding != null ? live : run.text,
        style: TextStyle(
          color: run.color == 0 ? t.text : Color(run.color),
          fontSize: 15,
        ),
      ));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text.rich(TextSpan(children: spans), textAlign: TextAlign.center),
    );
  }

  Widget _value(BuildContext context, PackBlock b, {GaugeStyle? force}) {
    final d = b.binding == null ? null : resolve(b.binding!);
    if (d == null) {
      return _placeholder(context, b.label ?? b.binding?.ref ?? '--');
    }
    final overridden = GaugeData(
      label: b.label ?? d.label,
      unit: d.unit,
      min: b.min ?? d.min,
      max: b.max ?? d.max,
      value: d.value,
      text: d.text,
      warn: b.warnAbove ?? d.warn,
      lo: d.lo,
      hi: d.hi,
      decimals: d.decimals,
      pidTag: d.pidTag,
    );
    return gaugeFor(force ?? styleOf(b.style), overridden);
  }

  Widget _button(BuildContext context, PackBlock b) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: FilledButton(
        onPressed: b.action == null || onButton == null ? null : () => onButton!(b.action!),
        style: FilledButton.styleFrom(backgroundColor: t.accent),
        child: Text(b.label ?? b.action ?? ''),
      ),
    );
  }

  Widget _grid(BuildContext context, PackBlock b) {
    if (b.cells == null || b.cells!.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [for (final c in b.cells!) _block(context, c.block)],
    );
  }

  Widget _progress(BuildContext context, PackBlock b) {
    final t = context.rev;
    final d = b.binding == null ? null : resolve(b.binding!);
    final fraction = d?.fraction ?? 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(b.label ?? d?.label ?? '', style: t.labelStyle),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: fraction, color: t.accent, backgroundColor: t.track),
        ),
      ]),
    );
  }

  Widget _input(BuildContext context, PackBlock b) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextField(
        decoration: InputDecoration(
          labelText: b.label,
          filled: true,
          fillColor: t.surfaceHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(t.radius * 0.4)),
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context, String label) {
    final t = context.rev;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: t.labelStyle),
          const SizedBox(height: 2),
          Text('--', style: t.number(28, color: t.muted)),
        ]),
      ),
    );
  }
}
