import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/tokens.dart';

/// One strip: display-unit values of the open drive (a) and, optionally, the
/// drive it is compared with (b, drawn dashed and shifted in time).
class ChartChannel {
  ChartChannel({
    required this.key,
    required this.label,
    required this.unit,
    required this.decimals,
    this.aT,
    this.aV,
    this.bT,
    this.bV,
  });

  final String key;
  final String label;
  final String unit;
  final int decimals;
  final Float64List? aT, aV;
  final Float64List? bT, bV;

  bool get hasA => aT != null && aV != null && aT!.isNotEmpty;
  bool get hasB => bT != null && bV != null && bT!.isNotEmpty;

  String format(double? v) => v == null || v.isNaN ? '--' : v.toStringAsFixed(decimals);
}

/// A marker on the time line (link lost, reconnected, codes read …).
class ChartMarker {
  const ChartMarker(this.s, this.label, this.kind);
  final double s;
  final String label;
  final ChartMarkerKind kind;
}

enum ChartMarkerKind { lost, back, note, snapshot }

/// The visible time window, in seconds of the open drive.
class ChartWindow {
  const ChartWindow(this.start, this.end);
  final double start, end;
  double get span => end - start;
  @override
  bool operator ==(Object other) => other is ChartWindow && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
}

/// Stacked strip charts on one shared time axis (efi2000 / log-viewer style):
/// one cursor reads every channel at the same moment.
///
/// Mouse: wheel zooms around the pointer, drag pans, double-click fits the
/// whole drive. Touch: pinch to zoom, drag to pan, tap sets the cursor.
/// Keys: ← → move the cursor, + − zoom, 0 fits.
class DriveChart extends StatefulWidget {
  const DriveChart({
    super.key,
    required this.channels,
    required this.duration,
    required this.markers,
    this.started,
    this.shift = 0,
    this.gap = 2.0,
    this.overviewKey,
    this.labelWidth = 168,
    this.readoutWidth = 112,
    this.onCursor,
    this.cursorHint = 'Move over the chart',
  });

  /// Shown under the strips until a cursor is placed ("Tap the chart" on phones).
  final String cursorHint;

  final List<ChartChannel> channels;

  /// Seconds covered (both drives, compare shift included).
  final double duration;
  final List<ChartMarker> markers;
  final DateTime? started;

  /// Seconds the compared drive (b) is moved by.
  final double shift;

  /// A time gap longer than this breaks the line (link lost, paused polling).
  final double gap;

  /// Channel drawn in the overview strip (default: speed, else the first).
  final String? overviewKey;
  final double labelWidth, readoutWidth;
  final void Function(double s)? onCursor;

  @override
  State<DriveChart> createState() => DriveChartState();
}

class DriveChartState extends State<DriveChart> {
  late ChartWindow view = ChartWindow(0, _full);
  double? cursor;
  final _focus = FocusNode(debugLabel: 'drive chart');
  final _scroll = ScrollController();

  // Stats cache for the visible window.
  ChartWindow? _statsFor;
  List<ChartChannel>? _statsChannels;
  double? _statsShift;
  List<_Stats> _stats = const [];

  // Pinch / pan bookkeeping.
  ChartWindow? _gestureStart;
  double _gestureFocusS = 0;

  double get _full => widget.duration <= 0 ? 1 : widget.duration;

  @override
  void didUpdateWidget(DriveChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (old.duration != widget.duration ||
        !identical(
          old.channels.isEmpty ? null : old.channels.first.aT,
          widget.channels.isEmpty ? null : widget.channels.first.aT,
        )) {
      // A different drive (or a compare that lengthens it): keep the zoom if it still fits.
      if (view.end > _full || view.span >= (old.duration <= 0 ? 1 : old.duration) - 1e-9) {
        view = ChartWindow(0, _full);
      }
      if (cursor != null && cursor! > _full) cursor = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void showWholeDrive() => setState(() => view = ChartWindow(0, _full));

  void _setView(double start, double end) {
    final minSpan = math.min(2.0, _full);
    var span = (end - start).clamp(minSpan, _full).toDouble();
    var s = start;
    if (end - start < minSpan) s = (start + end) / 2 - span / 2;
    s = s.clamp(0.0, math.max(0.0, _full - span)).toDouble();
    setState(() => view = ChartWindow(s, s + span));
  }

  void zoomAround(double atS, double factor) {
    final f = factor.clamp(0.05, 20.0);
    final start = atS - (atS - view.start) * f;
    final end = atS + (view.end - atS) * f;
    _setView(start, end);
  }

  void panBy(double seconds) => _setView(view.start + seconds, view.end + seconds);

  /// Put the cursor at [s] and bring it into view (System tab → chart).
  void showAt(double s) {
    if (s < view.start || s > view.end) {
      final half = view.span / 2;
      _setView(s - half, s + half);
    }
    _setCursor(s);
  }

  void _setCursor(double s) {
    final c = s.clamp(0.0, _full).toDouble();
    setState(() => cursor = c);
    widget.onCursor?.call(c);
  }

  /// Step the cursor to the previous / next sample of the open drive.
  void stepCursor(int dir) {
    final ch = widget.channels.where((c) => c.hasA).firstOrNull;
    if (ch == null) return;
    final t = ch.aT!;
    final c = cursor ?? view.start;
    var i = _lowerBound(t, c);
    if (dir > 0) {
      while (i < t.length && t[i] <= c + 1e-9) {
        i++;
      }
      if (i >= t.length) i = t.length - 1;
    } else {
      i = math.max(0, i - 1);
    }
    _setCursor(t[i]);
    if (t[i] < view.start || t[i] > view.end) panBy(t[i] - (view.start + view.span / 2));
  }

  List<_Stats> _statsNow() {
    if (_statsFor == view && identical(_statsChannels, widget.channels) && _statsShift == widget.shift) return _stats;
    _statsFor = view;
    _statsChannels = widget.channels;
    _statsShift = widget.shift;
    _stats = [
      for (final c in widget.channels)
        _Stats.of(
          c.hasA ? _rangeStats(c.aT!, c.aV!, view.start, view.end) : const _Range.empty(),
          c.hasB ? _rangeStats(c.bT!, c.bV!, view.start - widget.shift, view.end - widget.shift) : const _Range.empty(),
          c.decimals,
        ),
    ];
    return _stats;
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight) {
      stepCursor(1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      stepCursor(-1);
    } else if (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.numpadAdd) {
      zoomAround(cursor ?? view.start + view.span / 2, 0.7);
    } else if (k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract) {
      zoomAround(cursor ?? view.start + view.span / 2, 1.4);
    } else if (k == LogicalKeyboardKey.digit0 || k == LogicalKeyboardKey.home) {
      showWholeDrive();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final stats = _statsNow();
    // Canvas text gets no theme by itself; hand it the app's font.
    final font = DefaultTextStyle.of(context).style.fontFamily;
    final colorA = t.selection;
    final colorB = t.mono
        ? t.muted
        : t.accent2 == t.accent
        ? t.warn
        : t.accent2;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, box) {
          final chartW = math.max(40.0, box.maxWidth - widget.labelWidth - widget.readoutWidth);
          double sAt(double localX) => view.start + ((localX - widget.labelWidth) / chartW).clamp(0.0, 1.0) * view.span;

          // Strips share the height; past ~7 channels the list scrolls.
          const laneH = 26.0, axisH = 24.0, overviewH = 40.0;
          final avail = box.maxHeight.isFinite ? box.maxHeight - laneH - axisH - overviewH - 12 : 600;
          final n = math.max(1, widget.channels.length);
          final stripH = (avail / n).clamp(64.0, 132.0).toDouble();

          // Wheel over a chart zooms (sideways scroll pans). Claimed inside each
          // strip so it wins over the strip list's own scrolling; wheel over the
          // label or value columns still scrolls a long list.
          void onWheel(PointerSignalEvent e, double chartX) {
            if (e is! PointerScrollEvent) return;
            GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
              final se = ev as PointerScrollEvent;
              if (se.scrollDelta.dx.abs() > se.scrollDelta.dy.abs()) {
                panBy(se.scrollDelta.dx / chartW * view.span);
              } else {
                zoomAround(
                  view.start + (chartX / chartW).clamp(0.0, 1.0) * view.span,
                  math.pow(1.0015, se.scrollDelta.dy).toDouble(),
                );
              }
            });
          }

          final area = Listener(
            onPointerSignal: (e) {
              final x = e.localPosition.dx;
              if (x >= widget.labelWidth && x <= widget.labelWidth + chartW) onWheel(e, x - widget.labelWidth);
            },
            onPointerHover: (e) {
              final x = e.localPosition.dx;
              if (x >= widget.labelWidth && x <= widget.labelWidth + chartW) _setCursor(sAt(x));
            },
            onPointerDown: (e) {
              _focus.requestFocus();
              final x = e.localPosition.dx;
              if (x >= widget.labelWidth && x <= widget.labelWidth + chartW) _setCursor(sAt(x));
            },
            child: Column(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onDoubleTap: showWholeDrive,
                    onScaleStart: (d) {
                      _gestureStart = view;
                      _gestureFocusS = sAt(d.localFocalPoint.dx);
                    },
                    onScaleUpdate: (d) {
                      final g = _gestureStart;
                      if (g == null) return;
                      final scale = d.horizontalScale <= 0 ? 1.0 : d.horizontalScale;
                      final span = g.span / scale;
                      // Keep the time under the fingers / pointer where it started.
                      final frac = ((d.localFocalPoint.dx - widget.labelWidth) / chartW).clamp(0.0, 1.0);
                      final start = _gestureFocusS - frac * span;
                      _setView(start, start + span);
                    },
                    onScaleEnd: (_) => _gestureStart = null,
                    child: Column(
                      children: [
                        Expanded(
                          child: Scrollbar(
                            controller: _scroll,
                            child: ListView.builder(
                              controller: _scroll,
                              physics: stripH * n <= avail + 1 ? const NeverScrollableScrollPhysics() : null,
                              itemCount: widget.channels.length,
                              itemExtent: stripH,
                              itemBuilder: (context, i) => _StripRow(
                                ch: widget.channels[i],
                                stats: stats[i],
                                view: view,
                                shift: widget.shift,
                                gap: widget.gap,
                                cursor: cursor,
                                markers: widget.markers,
                                labelWidth: widget.labelWidth,
                                readoutWidth: widget.readoutWidth,
                                colorA: colorA,
                                colorB: colorB,
                                last: i == widget.channels.length - 1,
                                onWheel: onWheel,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: laneH,
                          child: Row(
                            children: [
                              SizedBox(width: widget.labelWidth),
                              Expanded(
                                child: ClipRect(
                                  child: CustomPaint(
                                    size: Size.infinite,
                                    painter: _MarkerLanePainter(markers: widget.markers, view: view, t: t, font: font),
                                  ),
                                ),
                              ),
                              SizedBox(width: widget.readoutWidth),
                            ],
                          ),
                        ),
                        SizedBox(
                          height: axisH,
                          child: Row(
                            children: [
                              SizedBox(
                                width: widget.labelWidth,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 12),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      _cursorText(),
                                      style: t.number(12, color: t.text),
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: CustomPaint(
                                  size: Size.infinite,
                                  painter: _AxisPainter(view: view, cursor: cursor, t: t, font: font),
                                ),
                              ),
                              SizedBox(width: widget.readoutWidth),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: overviewH,
                  child: Row(
                    children: [
                      SizedBox(
                        width: widget.labelWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(_spanText(), style: TextStyle(color: t.muted, fontSize: 12), maxLines: 1),
                          ),
                        ),
                      ),
                      Expanded(
                        child: _Overview(chart: this, channel: _overviewChannel(), colorA: colorA),
                      ),
                      SizedBox(
                        width: widget.readoutWidth,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            tooltip: 'Show the whole drive (double-click, or 0)',
                            onPressed: view.span >= _full - 1e-6 ? null : showWholeDrive,
                            icon: const Icon(Icons.fit_screen_outlined, size: 20),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
          return area;
        },
      ),
    );
  }

  ChartChannel? _overviewChannel() {
    final want = widget.overviewKey;
    for (final k in [?want, '0D', '0C']) {
      for (final c in widget.channels) {
        if (c.key == k && c.hasA) return c;
      }
    }
    return widget.channels.where((c) => c.hasA).firstOrNull;
  }

  String _cursorText() {
    final c = cursor;
    if (c == null) return widget.cursorHint;
    final clock = widget.started == null ? '' : '  ${_clock(widget.started!.add(Duration(milliseconds: (c * 1000).round())))}';
    return '${formatElapsed(c, precise: view.span < 120)}$clock';
  }

  String _spanText() => view.span >= _full - 1e-6 ? 'Whole drive' : 'Showing ${formatElapsed(view.span)}';
}

String _clock(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// 75.2 → "1:15" (or "1:15.2" with [precise]); 3725 → "1:02:05".
String formatElapsed(double s, {bool precise = false}) {
  if (s.isNaN || s.isInfinite) return '--';
  final neg = s < 0;
  final a = s.abs();
  final h = a ~/ 3600;
  final m = (a % 3600) ~/ 60;
  final sec = a % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  final secText = precise ? (sec < 10 ? '0' : '') + sec.toStringAsFixed(1) : two(sec.floor());
  final body = h > 0 ? '$h:${two(m)}:$secText' : '$m:$secText';
  return neg ? '−$body' : body;
}

// ── one strip ──

class _StripRow extends StatelessWidget {
  const _StripRow({
    required this.ch,
    required this.stats,
    required this.view,
    required this.shift,
    required this.gap,
    required this.cursor,
    required this.markers,
    required this.labelWidth,
    required this.readoutWidth,
    required this.colorA,
    required this.colorB,
    required this.last,
    required this.onWheel,
  });

  final void Function(PointerSignalEvent e, double chartX) onWheel;
  final ChartChannel ch;
  final _Stats stats;
  final ChartWindow view;
  final double shift, gap;
  final double? cursor;
  final List<ChartMarker> markers;
  final double labelWidth, readoutWidth;
  final Color colorA, colorB;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final a = cursor == null || !ch.hasA ? null : _valueAt(ch.aT!, ch.aV!, cursor!, gap);
    final b = cursor == null || !ch.hasB ? null : _valueAt(ch.bT!, ch.bV!, cursor! - shift, gap);
    final small = TextStyle(color: t.muted, fontSize: 11.5);
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: t.outline.withValues(alpha: last ? 0.0 : 0.6)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: labelWidth,
            child: LayoutBuilder(
              builder: (context, box) {
                // Short strips (many channels, compare bar open): one line each.
                final tight = box.maxHeight < 84;
                final stat = stats.a.isEmpty
                    ? 'no data here'
                    : labelWidth < 140
                    ? '${ch.format(stats.a.min)} – ${ch.format(stats.a.max)}'
                    : tight
                    ? '${ch.format(stats.a.min)} – ${ch.format(stats.a.max)} · avg ${ch.format(stats.a.avg)}'
                    : 'min ${ch.format(stats.a.min)} · avg ${ch.format(stats.a.avg)} · max ${ch.format(stats.a.max)}';
                final title = TextStyle(color: t.text, fontWeight: FontWeight.w600, fontSize: 13.5);
                return ClipRect(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(12, tight ? 4 : 8, 8, tight ? 4 : 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (tight)
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: ch.label, style: title),
                                if (ch.unit.isNotEmpty) TextSpan(text: '  ${ch.unit}', style: small),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        else ...[
                          Text(ch.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: title),
                          Text(ch.unit.isEmpty ? ' ' : ch.unit, maxLines: 1, style: small),
                          const SizedBox(height: 2),
                        ],
                        Text(
                          stat,
                          maxLines: tight ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: small.copyWith(fontSize: 10.5, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Expanded(
            child: Listener(
              onPointerSignal: (e) => onWheel(e, e.localPosition.dx),
              child: ClipRect(
                child: CustomPaint(
                  painter: _StripPainter(
                    ch: ch,
                    view: view,
                    shift: shift,
                    gap: gap,
                    yMin: stats.yMin,
                    yMax: stats.yMax,
                    cursor: cursor,
                    markers: markers,
                    colorA: colorA,
                    colorB: colorB,
                    grid: t.outline,
                    lost: t.danger,
                    bg: t.track.withValues(alpha: 0.25),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: readoutWidth,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(ch.hasA ? ch.format(a) : '—', maxLines: 1, style: t.number(18, color: ch.hasA ? t.text : t.muted)),
                  if (ch.hasB)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _DashSwatch(color: colorB),
                        const SizedBox(width: 4),
                        Text(ch.format(b), maxLines: 1, style: t.number(13, color: colorB)),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashSwatch extends StatelessWidget {
  const _DashSwatch({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 14,
    height: 6,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Container(width: 5, height: 2, color: color),
        Container(width: 5, height: 2, color: color),
      ],
    ),
  );
}

class _StripPainter extends CustomPainter {
  _StripPainter({
    required this.ch,
    required this.view,
    required this.shift,
    required this.gap,
    required this.yMin,
    required this.yMax,
    required this.cursor,
    required this.markers,
    required this.colorA,
    required this.colorB,
    required this.grid,
    required this.lost,
    required this.bg,
  });

  final ChartChannel ch;
  final ChartWindow view;
  final double shift, gap, yMin, yMax;
  final double? cursor;
  final List<ChartMarker> markers;
  final Color colorA, colorB, grid, lost, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    const padT = 8.0, padB = 6.0;
    final ph = h - padT - padB;
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    // Quarter grid lines.
    final gp = Paint()
      ..color = grid.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = padT + ph * i / 4;
      canvas.drawLine(Offset(0, y), Offset(w, y), gp);
    }

    // Link-lost stretches shaded, other markers as thin lines.
    double xOf(double s) => (s - view.start) / view.span * w;
    for (var i = 0; i < markers.length; i++) {
      final m = markers[i];
      if (m.kind == ChartMarkerKind.lost) {
        final back = markers.skip(i + 1).where((x) => x.kind == ChartMarkerKind.back).firstOrNull;
        final x0 = xOf(m.s), x1 = back == null ? xOf(m.s) + 2 : xOf(back.s);
        if (x1 >= 0 && x0 <= w) {
          canvas.drawRect(Rect.fromLTRB(x0, 0, x1, h), Paint()..color = lost.withValues(alpha: 0.08));
          canvas.drawLine(Offset(x0, 0), Offset(x0, h), Paint()..color = lost.withValues(alpha: 0.6));
        }
      } else if (m.kind == ChartMarkerKind.snapshot || m.kind == ChartMarkerKind.note) {
        final x = xOf(m.s);
        if (x >= 0 && x <= w) {
          canvas.drawLine(Offset(x, 0), Offset(x, h), Paint()..color = grid.withValues(alpha: 0.9));
        }
      }
    }

    double yOf(double v) => padT + ph - (v - yMin) / (yMax - yMin) * ph;
    if (ch.hasB) {
      final p = buildSeriesPath(ch.bT!, ch.bV!, shift, view.start, view.end, w, yOf, gap);
      canvas.drawPath(
        dashPath(p),
        Paint()
          ..color = colorB
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (ch.hasA) {
      final p = buildSeriesPath(ch.aT!, ch.aV!, 0, view.start, view.end, w, yOf, gap);
      canvas.drawPath(
        p,
        Paint()
          ..color = colorA
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Scale labels (top / bottom).

    final c = cursor;
    if (c != null) {
      final x = xOf(c);
      if (x >= 0 && x <= w) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, h),
          Paint()
            ..color = colorA.withValues(alpha: 0.85)
            ..strokeWidth = 1,
        );
        if (ch.hasA) {
          final v = _valueAt(ch.aT!, ch.aV!, c, gap);
          if (v != null) canvas.drawCircle(Offset(x, yOf(v)), 3.2, Paint()..color = colorA);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_StripPainter o) =>
      o.view != view ||
      o.cursor != cursor ||
      o.shift != shift ||
      o.yMin != yMin ||
      o.yMax != yMax ||
      !identical(o.ch, ch) ||
      o.colorA != colorA ||
      o.colorB != colorB ||
      !identical(o.markers, markers);
}

/// Line through the samples inside [t0, t1] (times moved by [shift]).
///
/// More than two samples per pixel → each pixel column becomes its first, min,
/// max and last value, so spikes stay visible however far you zoom out.
/// A time gap longer than [gap] lifts the pen; NaN samples are skipped.
Path buildSeriesPath(
  Float64List t,
  Float64List v,
  double shift,
  double t0,
  double t1,
  double w,
  double Function(double) yOf,
  double gap,
) {
  final path = Path();
  final span = t1 - t0;
  if (t.isEmpty || span <= 0 || w <= 0) return path;
  final lo = math.max(0, _lowerBound(t, t0 - shift) - 1);
  final hi = math.min(t.length, _lowerBound(t, t1 - shift) + 1);
  if (hi <= lo) return path;
  double xOf(double s) => (s + shift - t0) / span * w;

  var pen = false;
  var prevT = double.negativeInfinity;
  if (hi - lo <= w * 2) {
    for (var i = lo; i < hi; i++) {
      final val = v[i];
      if (val.isNaN) continue;
      if (t[i] - prevT > gap) pen = false;
      final p = Offset(xOf(t[i]), yOf(val));
      if (pen) {
        path.lineTo(p.dx, p.dy);
      } else {
        path.moveTo(p.dx, p.dy);
      }
      pen = true;
      prevT = t[i];
    }
    return path;
  }

  var col = -1 << 30;
  double first = 0, mn = 0, mx = 0, last = 0;
  var has = false;
  void flush() {
    if (!has) return;
    final x = col.toDouble();
    if (pen) {
      path.lineTo(x, yOf(first));
    } else {
      path.moveTo(x, yOf(first));
    }
    path
      ..lineTo(x, yOf(mn))
      ..lineTo(x, yOf(mx))
      ..lineTo(x, yOf(last));
    pen = true;
    has = false;
  }

  for (var i = lo; i < hi; i++) {
    final val = v[i];
    if (val.isNaN) continue;
    if (t[i] - prevT > gap) {
      flush();
      pen = false;
    }
    prevT = t[i];
    final c = xOf(t[i]).floor();
    if (c != col) {
      flush();
      col = c;
      first = mn = mx = last = val;
      has = true;
    } else {
      if (val < mn) mn = val;
      if (val > mx) mx = val;
      last = val;
    }
  }
  flush();
  return path;
}

/// [src] as dashes ([on] px drawn, [off] px gap).
Path dashPath(Path src, {double on = 6, double off = 4}) {
  final out = Path();
  for (final m in src.computeMetrics()) {
    var d = 0.0;
    while (d < m.length) {
      out.addPath(m.extractPath(d, math.min(d + on, m.length)), Offset.zero);
      d += on + off;
    }
  }
  return out;
}

/// First index with t[i] >= s.
int _lowerBound(Float64List t, double s) {
  var lo = 0, hi = t.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (t[mid] < s) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// Value of the nearest sample to [s] (none if the nearest is further than [gap]).
double? _valueAt(Float64List t, Float64List v, double s, double gap) {
  if (t.isEmpty) return null;
  final i = _lowerBound(t, s);
  double? best;
  var bestD = gap;
  for (var j = i; j < t.length && t[j] - s <= bestD; j++) {
    if (!v[j].isNaN) {
      best = v[j];
      bestD = t[j] - s;
      break;
    }
  }
  for (var j = i - 1; j >= 0 && s - t[j] <= bestD; j--) {
    if (!v[j].isNaN) {
      if (s - t[j] <= bestD) best = v[j];
      break;
    }
  }
  return best;
}

class _Range {
  const _Range(this.min, this.avg, this.max);
  const _Range.empty() : min = double.nan, avg = double.nan, max = double.nan;
  final double min, avg, max;
  bool get isEmpty => min.isNaN;
}

_Range _rangeStats(Float64List t, Float64List v, double t0, double t1) {
  var lo = double.infinity, hi = double.negativeInfinity, sum = 0.0;
  var n = 0;
  for (var i = _lowerBound(t, t0); i < t.length && t[i] <= t1; i++) {
    final x = v[i];
    if (x.isNaN) continue;
    if (x < lo) lo = x;
    if (x > hi) hi = x;
    sum += x;
    n++;
  }
  return n == 0 ? const _Range.empty() : _Range(lo, sum / n, hi);
}

class _Stats {
  _Stats(this.a, this.b, this.yMin, this.yMax);
  final _Range a, b;
  final double yMin, yMax;

  /// Y range covering both drives in the window, padded; flat lines get ±1.
  ///
  /// The range is never narrower than a few steps of the channel's display
  /// resolution (or 2 % of its level), so a value settling at 91 °C doesn't
  /// get its last 0.01 ° stretched into a full-height step.
  factory _Stats.of(_Range a, _Range b, int decimals) {
    var lo = double.infinity, hi = double.negativeInfinity;
    for (final r in [a, b]) {
      if (r.isEmpty) continue;
      lo = math.min(lo, r.min);
      hi = math.max(hi, r.max);
    }
    if (!lo.isFinite) return _Stats(a, b, 0, 1);
    final mid = (lo + hi) / 2;
    final minSpan = math.max(4 * math.pow(10, -decimals.clamp(0, 6)).toDouble(), mid.abs() * 0.02);
    if (hi - lo < minSpan) {
      return _Stats(a, b, mid - minSpan / 2 - minSpan * 0.08, mid + minSpan / 2 + minSpan * 0.08);
    }
    final pad = (hi - lo) * 0.08;
    return _Stats(a, b, lo - pad, hi + pad);
  }
}

// ── time axis, markers, overview ──

class _AxisPainter extends CustomPainter {
  _AxisPainter({required this.view, required this.cursor, required this.t, this.font});
  final String? font;
  final ChartWindow view;
  final double? cursor;
  final RevTokens t;

  static const _steps = [0.5, 1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0, 900.0, 1800.0, 3600.0, 7200.0];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final step = _steps.firstWhere((s) => s / view.span * w >= 80, orElse: () => _steps.last);
    final line = Paint()
      ..color = t.outline
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, 0.5), Offset(w, 0.5), line);
    final style = TextStyle(color: t.muted, fontSize: 11, fontFamily: font, fontFeatures: const [FontFeature.tabularFigures()]);
    var s = (view.start / step).ceil() * step;
    while (s <= view.end + 1e-9) {
      final x = (s - view.start) / view.span * w;
      canvas.drawLine(Offset(x, 0), Offset(x, 5), line);
      final tp = TextPainter(
        text: TextSpan(
          text: formatElapsed(s, precise: step < 1),
          style: style,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final lx = (x - tp.width / 2).clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      tp.paint(canvas, Offset(lx, 7));
      s += step;
    }
  }

  @override
  bool shouldRepaint(_AxisPainter o) => o.view != view || o.cursor != cursor || o.t != t;
}

class _MarkerLanePainter extends CustomPainter {
  _MarkerLanePainter({required this.markers, required this.view, required this.t, this.font});
  final String? font;
  final List<ChartMarker> markers;
  final ChartWindow view;
  final RevTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    var freeFrom = -1e9;
    for (final m in markers) {
      final x = (m.s - view.start) / view.span * w;
      if (x < -2 || x > w + 2) continue;
      final color = switch (m.kind) {
        ChartMarkerKind.lost => t.danger,
        ChartMarkerKind.back => t.ok,
        ChartMarkerKind.snapshot => t.selection,
        ChartMarkerKind.note => t.muted,
      };
      final p = Path();
      if (m.kind == ChartMarkerKind.snapshot) {
        p
          ..moveTo(x, 4)
          ..lineTo(x + 4, 8)
          ..lineTo(x, 12)
          ..lineTo(x - 4, 8)
          ..close();
      } else {
        p
          ..moveTo(x - 4.5, 3)
          ..lineTo(x + 4.5, 3)
          ..lineTo(x, 11)
          ..close();
      }
      canvas.drawPath(p, Paint()..color = color);
      if (x - 4 >= freeFrom) {
        final tp = TextPainter(
          text: TextSpan(
            text: m.label,
            style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w500, fontFamily: font),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 150);
        if (x + 7 + tp.width <= w) {
          tp.paint(canvas, Offset(x + 7, 1));
          freeFrom = x + 7 + tp.width + 6;
        } else {
          freeFrom = x + 8;
        }
      }
    }
  }

  @override
  bool shouldRepaint(_MarkerLanePainter o) => o.view != view || !identical(o.markers, markers) || o.t != t;
}

/// Whole-drive thumbnail with the visible window; drag the window or click to jump.
class _Overview extends StatelessWidget {
  const _Overview({required this.chart, required this.channel, required this.colorA});
  final DriveChartState chart;
  final ChartChannel? channel;
  final Color colorA;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final full = chart._full;
        void jumpTo(double x) {
          final mid = (x / w).clamp(0.0, 1.0) * full;
          chart._setView(mid - chart.view.span / 2, mid + chart.view.span / 2);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => jumpTo(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => chart.panBy(d.delta.dx / w * full),
          child: CustomPaint(
            size: Size.infinite,
            painter: _OverviewPainter(channel: channel, view: chart.view, full: full, t: t, color: colorA),
          ),
        );
      },
    );
  }
}

class _OverviewPainter extends CustomPainter {
  _OverviewPainter({required this.channel, required this.view, required this.full, required this.t, required this.color});
  final ChartChannel? channel;
  final ChartWindow view;
  final double full;
  final RevTokens t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = t.track.withValues(alpha: 0.5));
    final c = channel;
    if (c != null && c.hasA) {
      final st = _rangeStats(c.aT!, c.aV!, 0, full);
      if (!st.isEmpty) {
        final lo = st.min, hi = st.max <= st.min ? st.min + 1 : st.max;
        double yOf(double v) => size.height - 4 - (v - lo) / (hi - lo) * (size.height - 8);
        final p = buildSeriesPath(c.aT!, c.aV!, 0, 0, full, size.width, yOf, double.infinity);
        canvas.drawPath(
          p,
          Paint()
            ..color = t.muted.withValues(alpha: 0.8)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }
    final x0 = view.start / full * size.width, x1 = view.end / full * size.width;
    final win = Rect.fromLTRB(x0, 1, math.max(x1, x0 + 3), size.height - 1);
    canvas.drawRect(win, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawRect(
      win,
      Paint()
        ..color = color.withValues(alpha: 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(_OverviewPainter o) => o.view != view || !identical(o.channel, channel) || o.full != full || o.t != t;
}
