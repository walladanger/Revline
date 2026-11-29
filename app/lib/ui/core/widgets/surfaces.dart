import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'glass_bars.dart';

/// Page background: flat colour, or gradient + blurred blobs for Glass.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    if (!t.glass) return ColoredBox(color: t.bg, child: child);
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [t.bg, t.bg2],
            ),
          ),
        ),
        for (var i = 0; i < t.blobs.length; i++)
          Align(
            alignment: [const Alignment(-0.9, -0.8), const Alignment(0.95, -0.1), const Alignment(-0.3, 1.0)][i % 3],
            child: IgnorePointer(
              child: Container(
                width: 420,
                height: 420,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [t.blobs[i].withValues(alpha: 0.38), t.blobs[i].withValues(alpha: 0)]),
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

/// The one card container. Honors radius/border/glass of the active preset.
class RevCard extends StatelessWidget {
  const RevCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.onLongPress,
    this.highlight,
    this.selected = false,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Optional state colour for the border (e.g. danger when overdue).
  final Color? highlight;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final radius = BorderRadius.circular(t.radius);
    final highlight = t.mono ? null : this.highlight;
    final borderColor = highlight ?? (selected ? t.selection : t.outline);
    final borderWidth = selected ? 1.6 : (highlight != null ? 1.2 : t.borderWidth);
    Widget body = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(padding: padding, child: child),
      ),
    );
    final deco = BoxDecoration(
      color: t.surface,
      borderRadius: radius,
      border: borderWidth > 0 ? Border.all(color: borderColor, width: borderWidth) : null,
      gradient: t.glass
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Colors.white.withValues(alpha: 0.10), Colors.white.withValues(alpha: 0.03)],
            )
          : null,
      boxShadow: t.glass
          ? [BoxShadow(color: (highlight ?? t.accent).withValues(alpha: 0.10), blurRadius: 24, spreadRadius: -6)]
          : null,
    );
    body = DecoratedBox(decoration: deco, child: body);
    if (t.glass) {
      body = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: body),
      );
    }
    return body;
  }
}

/// Small rounded status pill, e.g. "13.9 V" or "● REC".
class Pill extends StatelessWidget {
  const Pill({super.key, required this.label, this.color, this.icon, this.onTap});
  final String label;
  final Color? color;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final c = color ?? t.accent;
    return Material(
      // Mono (Studio): flat grey pill, no outline — like efi2000's chips.
      color: t.mono ? t.surfaceHigh : c.withValues(alpha: 0.14),
      shape: StadiumBorder(side: BorderSide(color: t.mono ? Colors.transparent : c.withValues(alpha: t.borderWidth > 0 ? 0.6 : 0.0))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 14, color: c), const SizedBox(width: 6)],
            Text(t.label(label),
                style: TextStyle(
                    color: c,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    letterSpacing: t.upperLabels ? 0.8 : 0,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Row(children: [
        Expanded(
          child: Text(t.brightness == Brightness.light && !t.upperLabels ? text : text.toUpperCase(),
              style: t.brightness == Brightness.light && !t.upperLabels
                  ? TextStyle(color: t.text, fontSize: 17, fontWeight: FontWeight.w700)
                  : t.labelStyle.copyWith(letterSpacing: 1.4, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
        ?trailing,
      ]),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    // Centre in the part not covered by see-through bars.
    return Padding(
      padding: BarInsets.of(context),
      child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 44, color: t.muted),
          const SizedBox(height: 14),
          Text(title, style: TextStyle(color: t.text, fontSize: 18, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(body, style: TextStyle(color: t.muted, height: 1.4), textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ]),
      ),
      ),
    );
  }
}
