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

  /// How far the blur zone reaches past the bar into the page; negative
  /// starts it inside the bar. Warwick (2026-11-29): the blur started too
  /// soon and too abruptly. The top zone now reaches 8 px below the header
  /// (was 12): the header's second line sits only ~10 px above its bottom
  /// edge, so the blur must already be medium there or the page shows through
  /// the text. The bottom zone starts 8 px below the top of the navigation
  /// bar (its icons begin about 12 px down).
  static double featherFor({required bool top}) => top ? 8 : -8;

  /// Height of the ramp from no blur to [midSigma], measured from the page
  /// side of the blur zone. Ease-in, so the start is barely noticeable; the
  /// bottom ramp is longer and softer still (1/10 of the way in about 0.04 px
  /// of blur, half way 1.3).
  static double rampFor({required bool top}) => top ? 24 : 36;

  /// Ease-in power of the ramp (higher = softer start).
  static double rampPowerFor({required bool top}) => top ? 1.8 : 2.2;

  static const rampStrips = 10;
  static const restStrips = 6;
  static const midSigma = 6.0;

  /// Blur at the screen edge (Gaussian sigma, logical px).
  static double maxSigmaFor({required bool top}) => 16;

  /// Blur at [depth] px from the page side of a zone [h] px tall: ease-in
  /// from 0 to [midSigma] over the ramp, then rising evenly to the maximum.
  static double sigmaAt(double depth, double h, {required bool top}) {
    final ramp = math.min(rampFor(top: top), h * 0.6);
    if (depth <= ramp) {
      final x = (depth / ramp).clamp(0.0, 1.0);
      return midSigma * math.pow(x, rampPowerFor(top: top));
    }
    final x = ((depth - ramp) / math.max(1, h - ramp)).clamp(0.0, 1.0);
    return midSigma + (maxSigmaFor(top: top) - midSigma) * x;
  }

  /// Darkening (tint) ramp length. Shorter than the blur ramp: a colour
  /// gradient never looks stepped, and it dims what sits behind the bar's
  /// own text while the blur there is still light.
  static const tintRamp = 22.0;

  /// Tint opacity (0..1 of the preset's strength) at the same depth:
  /// smoothstep to 0.6 over [tintRamp], then up to full at the screen edge.
  static double tintAt(double depth, double h, {required bool top}) {
    final ramp = math.min(tintRamp, h * 0.5);
    if (depth <= ramp) {
      final x = (depth / ramp).clamp(0.0, 1.0);
      return 0.6 * x * x * (3 - 2 * x);
    }
    final x = ((depth - ramp) / math.max(1, h - ramp)).clamp(0.0, 1.0);
    return 0.6 + 0.4 * math.pow(x, 1.2);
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
/// its own bottom inset, like [NavigationBar]). The blur stays inside the
/// bars, so at rest a page starts right below the header and ends right above
/// the bottom bar. When [scrollsUnder] is false the page is padded clear of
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
        : (_head ?? mq.padding.top + 62) + math.max(0, EdgeBlur.featherFor(top: true));
    final foot = widget.bottom == null
        ? mq.padding.bottom
        : (_foot ?? mq.padding.bottom + 66) + math.max(0, EdgeBlur.featherFor(top: false));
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
