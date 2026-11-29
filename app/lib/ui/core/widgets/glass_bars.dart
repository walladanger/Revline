import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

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

/// The Grok-style edge blur: sharp where the bar meets the page, strongest at
/// the screen edge, with no visible steps.
///
/// Built from thin horizontal strips that do not overlap, each with a little
/// more blur than the one before it, plus a tint that fades the same way. The
/// first [rampPx] (where the bar meets the page) get [rampStrips] very thin
/// strips, so the blur rises from nothing to medium in steps too small to see;
/// the rest of the bar goes from medium to full in [restStrips] strips. The
/// bar's own text therefore always sits on medium-to-full blur. A true
/// variable blur needs `ImageFilter.shader`, which only Impeller has, so it
/// would not work on the desktop builds.
///
/// The strips use [BackdropFilter.grouped]: under the [BackdropGroup] that
/// [GlassFrame] puts around the screen, every strip of both bars reads one
/// shared copy of the page per frame instead of one copy each.
class EdgeBlur extends StatelessWidget {
  const EdgeBlur({super.key, required this.top, required this.child});

  /// True for the top bar (strongest at the top edge), false for the bottom.
  final bool top;
  final Widget child;

  /// How far the fade reaches past the bar into the page: a little below the
  /// header (where its text would otherwise meet sharp content), nothing above
  /// the bottom bar (its icons start well below its top edge).
  static double featherFor({required bool top}) => top ? 12 : 0;

  /// Height of the ramp from no blur to [midSigma], measured from the page
  /// side of the blur zone.
  static double rampFor({required bool top}) => top ? 20 : 14;

  static const rampStrips = 8;
  static const restStrips = 6;
  static const midSigma = 6.0;

  /// Blur at the screen edge (Gaussian sigma, logical px).
  static double maxSigmaFor({required bool top}) => top ? 16 : 14;

  /// Blur at [depth] px from the page side of a zone [h] px tall: smoothstep
  /// from 0 to [midSigma] over the ramp, then rising evenly to the maximum.
  static double sigmaAt(double depth, double h, {required bool top}) {
    final ramp = math.min(rampFor(top: top), h * 0.6);
    if (depth <= ramp) {
      final x = (depth / ramp).clamp(0.0, 1.0);
      return midSigma * x * x * (3 - 2 * x);
    }
    final x = ((depth - ramp) / math.max(1, h - ramp)).clamp(0.0, 1.0);
    return midSigma + (maxSigmaFor(top: top) - midSigma) * x;
  }

  /// Tint opacity (0..1 of the preset's strength) at the same depth.
  static double tintAt(double depth, double h, {required bool top}) {
    final ramp = math.min(rampFor(top: top), h * 0.6);
    if (depth <= ramp) {
      final x = (depth / ramp).clamp(0.0, 1.0);
      return 0.45 * x * x * (3 - 2 * x);
    }
    final x = ((depth - ramp) / math.max(1, h - ramp)).clamp(0.0, 1.0);
    return 0.45 + 0.55 * math.pow(x, 1.2);
  }

  /// Strip edges as depths from the page side (0) to the screen edge (h),
  /// snapped to device pixels so neighbouring strips meet exactly.
  static List<double> stripEdges(double h, double dpr, {required bool top}) {
    final ramp = math.min(rampFor(top: top), h * 0.6);
    double snap(double v) => (v * dpr).roundToDouble() / dpr;
    final edges = <double>[
      for (var i = 0; i <= rampStrips; i++) snap(ramp * i / rampStrips),
      for (var i = 1; i <= restStrips; i++) snap(ramp + (h - ramp) * i / restStrips),
    ];
    return edges;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final tint = t.bg;
    final strong = t.brightness == Brightness.light ? 0.82 : 0.84;
    final feather = featherFor(top: top);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: 0,
        right: 0,
        top: top ? 0 : -feather,
        bottom: top ? -feather : 0,
        child: IgnorePointer(
          child: LayoutBuilder(builder: (context, c) {
            final h = c.maxHeight;
            final edges = stripEdges(h, dpr, top: top);
            // Tint sampled at 12 depths, listed from the screen edge inward.
            const n = 12;
            final stops = [for (var i = 0; i <= n; i++) i / n];
            final colors = [
              for (final s in stops) tint.withValues(alpha: strong * tintAt(h * (1 - s), h, top: top)),
            ];
            return Stack(fit: StackFit.expand, children: [
              for (var i = 0; i + 1 < edges.length; i++)
                if (edges[i + 1] > edges[i])
                  Positioned(
                    left: 0,
                    right: 0,
                    // Depth runs from the page side: up from the bottom of
                    // the top bar's zone, down from the top of the bottom's.
                    top: top ? h - edges[i + 1] : edges[i],
                    height: edges[i + 1] - edges[i],
                    child: ClipRect(
                      child: BackdropFilter.grouped(
                        filter: () {
                          final sigma = sigmaAt((edges[i] + edges[i + 1]) / 2, h, top: top);
                          return ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror);
                        }(),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                    end: top ? Alignment.bottomCenter : Alignment.topCenter,
                    colors: colors,
                    stops: stops,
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
/// its own bottom inset, like [NavigationBar]). The blur covers the bars (plus
/// a 12 px fade below the header), so at rest a page starts just below the
/// header and ends right above the bottom bar. When [scrollsUnder] is false the page is padded clear of
/// the bars instead (pages that don't scroll, such as the terminal's input
/// row), so the bars only blur the background.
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

    return BackdropGroup(
      child: Stack(children: [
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
      ]),
    );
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
