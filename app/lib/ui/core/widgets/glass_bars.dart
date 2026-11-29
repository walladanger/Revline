import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../tokens.dart';

/// How much of the page is covered by the see-through bars (top: status bar +
/// header, bottom: navigation bar). Pages that scroll under the bars add this
/// to their list padding so nothing is hidden at rest. Zero when the bars are
/// solid, or outside the shell (pushed routes, sheets).
class BarInsets extends InheritedWidget {
  const BarInsets({super.key, required this.insets, required super.child});
  final EdgeInsets insets;

  static EdgeInsets of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BarInsets>()?.insets ?? EdgeInsets.zero;

  @override
  bool updateShouldNotify(BarInsets old) => old.insets != insets;
}

/// [base] plus the space under the see-through bars, for a page's list padding.
EdgeInsets underBars(BuildContext context, EdgeInsets base) {
  final b = BarInsets.of(context);
  return base.copyWith(top: base.top + b.top, bottom: base.bottom + b.bottom);
}

/// The Grok-style edge blur: page content behind [child] is blurred and tinted
/// most at the screen edge and fades to sharp toward the content, with no hard
/// line where the bar ends. Built from stacked blur bands (each one blurs what
/// the one before left, so the steps blend) plus a tint gradient, because a
/// true variable blur needs a custom shader that not every renderer has.
class EdgeBlur extends StatelessWidget {
  const EdgeBlur({super.key, required this.top, required this.child});

  /// True for the top bar (strongest at the top edge), false for the bottom.
  final bool top;
  final Widget child;

  /// How far the fade reaches past the bar into the page, so the bar has no
  /// edge: the blur is still medium where the bar's own content ends and is
  /// gone [feather] px further on. Pages are padded by bar + feather, so
  /// nothing is blurred at rest.
  static double featherFor({required bool top}) => top ? 24 : 16;

  /// Band coverage (fraction of the zone from the screen edge) and blur sigma.
  /// Stacked, they add up to about 17 at the very edge, about 5 where the
  /// bar's content ends and under 3 in the feather.
  static const _bands = [(1.0, 1.5), (0.9, 2.5), (0.75, 4.0), (0.55, 6.0), (0.35, 9.0), (0.18, 12.0)];

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final tint = t.bg;
    final strong = t.brightness == Brightness.light ? 0.82 : 0.84;
    final feather = featherFor(top: top);
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: 0,
        right: 0,
        top: top ? 0 : -feather,
        bottom: top ? -feather : 0,
        child: IgnorePointer(
          child: LayoutBuilder(builder: (context, c) {
            final h = c.maxHeight;
            // Where the bar's own content ends, as a fraction of the zone.
            final barEnd = h <= 0 ? 1.0 : ((h - feather) / h).clamp(0.3, 1.0);
            return Stack(fit: StackFit.expand, children: [
              for (final (f, sigma) in _bands)
                Positioned(
                  left: 0,
                  right: 0,
                  top: top ? 0 : h * (1 - f),
                  bottom: top ? h * (1 - f) : 0,
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                    end: top ? Alignment.bottomCenter : Alignment.topCenter,
                    colors: [
                      tint.withValues(alpha: strong),
                      tint.withValues(alpha: strong * 0.78),
                      tint.withValues(alpha: strong * 0.45),
                      tint.withValues(alpha: 0),
                    ],
                    stops: [0, barEnd * 0.5, barEnd, 1],
                  ),
                ),
              ),
            ]);
          }),
        ),
      ),
      child,
    ]);
  }
}

/// Page content full-screen with the bars floating over it. [header] goes at
/// the top (inside the status-bar inset), [bottom] at the bottom (it handles
/// its own bottom inset, like [NavigationBar]). When [scrollsUnder] is false
/// the page is padded clear of the bars instead (for pages that don't scroll,
/// such as the terminal's input row), so the bars only blur the background.
class GlassFrame extends StatefulWidget {
  const GlassFrame({super.key, this.header, this.bottom, required this.body, this.scrollsUnder = true});
  final Widget? header;
  final Widget? bottom;
  final Widget body;
  final bool scrollsUnder;

  @override
  State<GlassFrame> createState() => _GlassFrameState();
}

class _GlassFrameState extends State<GlassFrame> {
  double? _head, _foot;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Measured after the first layout; until then a close guess avoids a jump.
    final head = widget.header == null
        ? mq.padding.top
        : (_head ?? mq.padding.top + 62) + EdgeBlur.featherFor(top: true);
    final foot = widget.bottom == null
        ? mq.padding.bottom
        : (_foot ?? mq.padding.bottom + 66) + EdgeBlur.featherFor(top: false);
    final insets = EdgeInsets.only(top: head, bottom: foot);

    // The page gets no top/bottom screen padding (as inside the old
    // SafeArea), so lists and grids that size their padding from MediaQuery
    // don't pad twice; the bar heights reach the page only through BarInsets.
    Widget body = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      child: SafeArea(top: false, bottom: false, child: widget.body),
    );
    body = widget.scrollsUnder ? BarInsets(insets: insets, child: body) : Padding(padding: insets, child: body);

    return Stack(children: [
      Positioned.fill(child: body),
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        child: _MeasureHeight(
          onHeight: (h) => setState(() => _head = h),
          child: EdgeBlur(
            top: true,
            child: SafeArea(bottom: false, child: widget.header ?? const SizedBox(width: double.infinity)),
          ),
        ),
      ),
      if (widget.bottom != null)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _MeasureHeight(
            onHeight: (h) => setState(() => _foot = h),
            child: EdgeBlur(top: false, child: widget.bottom!),
          ),
        ),
    ]);
  }
}

/// Reports its child's height after layout whenever it changes.
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureHeight r) => r.onHeight = onHeight;
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight(this.onHeight);
  ValueChanged<double> onHeight;
  double? _last;

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if (h == _last) return;
    _last = h;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeight(h);
    });
  }
}
