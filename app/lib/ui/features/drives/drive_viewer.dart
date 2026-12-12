import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/repositories/drive_library.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/services/drives/drive_io.dart';
import '../../core/tokens.dart';
import '../../core/units.dart';
import '../../core/widgets/surfaces.dart';
import 'drive_chart.dart';
import 'quality_badge.dart';
import 'share_drive.dart';

enum DriveTab { chart, codes, freeze, readiness, modules, system, info }

/// One recorded drive: stacked strip chart plus what was read from the car
/// during it. A second drive can be overlaid (dashed) and shifted in time.
class DriveViewer extends StatefulWidget {
  const DriveViewer({super.key, required this.path, this.compact = false});
  final String path;

  /// Phone layout: narrower label and value columns, actions in a menu.
  final bool compact;

  @override
  State<DriveViewer> createState() => _DriveViewerState();
}

class _DriveViewerState extends State<DriveViewer> {
  DriveSession? _a, _b;
  String? _aPath, _bPath;
  Object? _error;
  bool _loading = false;
  DriveTab _tab = DriveTab.chart;

  /// Channel keys shown (null until a drive is loaded → default set).
  List<String>? _shown;
  final _chartKey = GlobalKey<DriveChartState>();

  // Display-unit copies of each drive's series, rebuilt when units change.
  final _display = <(String, UnitSystem), List<Float64List>>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(DriveViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _shown = null;
      _tab = DriveTab.chart;
    }
    _sync();
  }

  /// Load the open drive and the compared one when either changes.
  Future<void> _sync() async {
    final lib = context.read<DriveLibrary>();
    final want = widget.path, wantB = lib.comparePath;
    if (_loading || (want == _aPath && wantB == _bPath)) return;
    _loading = true;
    try {
      final a = want == _aPath ? _a : await lib.load(want);
      final b = wantB == null ? null : (wantB == _bPath ? _b : await lib.load(wantB));
      if (!mounted || widget.path != want) return;
      setState(() {
        _a = a;
        _aPath = want;
        _b = b;
        _bPath = wantB;
        _error = null;
        _shown ??= _defaultChannels(a!);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _aPath = want;
        _a = null;
      });
    } finally {
      _loading = false;
    }
  }

  static List<String> _defaultChannels(DriveSession s) {
    final keys = [for (final c in s.channels) c.key];
    if (keys.length <= 8) return keys;
    // "Every supported sensor" recordings: start with the usual suspects.
    const first = ['0C', '0D', '05', '04', '11', '0B', '10', '0F', '42', 'volt'];
    final pick = [
      for (final k in first)
        if (keys.contains(k)) k,
    ];
    for (final k in keys) {
      if (pick.length >= 6) break;
      if (!pick.contains(k)) pick.add(k);
    }
    return pick.take(6).toList();
  }

  List<Float64List> _displayData(String path, DriveSession s, Units u) {
    return _display.putIfAbsent((path, u.system), () {
      return [
        for (var i = 0; i < s.channels.length; i++)
          () {
            final p = s.channels[i].pidDef;
            final src = s.data[i];
            if (p == null || !u.imperial) return src;
            final out = Float64List(src.length);
            for (var j = 0; j < src.length; j++) {
              out[j] = src[j].isNaN ? double.nan : u.convert(p, src[j]);
            }
            return out;
          }(),
      ];
    });
  }

  static String _unit(SessionChannel c, Units u) => c.pidDef == null ? c.unit : u.unit(c.pidDef!);
  static int _decimals(SessionChannel c, Units u) => c.pidDef == null ? c.decimals : u.decimals(c.pidDef!);

  /// Line breaks where samples are further apart than 4 × the usual spacing (min 2 s).
  static double _gapFor(DriveSession s) {
    if (s.length < 3) return 2.0;
    final step = math.max(1, s.length ~/ 400);
    final d = <double>[for (var i = step; i < s.length; i += step) (s.t[i] - s.t[i - step]) / step]..sort();
    return math.max(2.0, d[d.length ~/ 2] * 4);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final lib = context.watch<DriveLibrary>();
    final u = context.watch<SettingsRepository>().unitsHelper;
    if (lib.comparePath != _bPath || widget.path != _aPath) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sync();
      });
    }
    if (_error != null && _aPath == widget.path) {
      return EmptyState(
        icon: Icons.error_outline_rounded,
        title: 'Could not open this drive',
        body: _error.toString().replaceFirst('FormatException: ', ''),
      );
    }
    final a = _a;
    if (a == null || _aPath != widget.path) {
      return Center(child: CircularProgressIndicator(color: t.accent));
    }
    final entry = lib.entry(widget.path);
    final b = _bPath == lib.comparePath ? _b : null;
    final shift = b == null ? 0.0 : lib.compareShift;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          path: widget.path,
          a: a,
          entry: entry,
          compact: widget.compact,
          onChannels: () => _pickChannels(a),
          onExport: () => _exportCsv(a, u),
        ),
        if (b != null) _CompareBar(b: b, entry: lib.entry(lib.comparePath), shift: shift),
        Padding(
          padding: EdgeInsets.fromLTRB(widget.compact ? 12 : 20, 6, 12, 6),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: _tabs(a)),
        ),
        Expanded(child: _body(a, b, shift, u)),
      ],
    );
  }

  Widget _tabs(DriveSession a) {
    final codes = a.codes;
    final mods = a.modules;
    return SegmentedButton<DriveTab>(
      showSelectedIcon: false,
      segments: [
        const ButtonSegment(value: DriveTab.chart, label: Text('Chart'), icon: Icon(Icons.stacked_line_chart_rounded, size: 18)),
        ButtonSegment(value: DriveTab.codes, label: Text(codes == null ? 'Codes' : 'Codes (${codes.length})')),
        const ButtonSegment(value: DriveTab.freeze, label: Text('Freeze frame')),
        const ButtonSegment(value: DriveTab.readiness, label: Text('Readiness')),
        if (mods != null) ButtonSegment(value: DriveTab.modules, label: Text('Modules (${mods.where((m) => m.present).length})')),
        if (a.system) const ButtonSegment(value: DriveTab.system, label: Text('System')),
        const ButtonSegment(value: DriveTab.info, label: Text('Info')),
      ],
      selected: {
        (_tab == DriveTab.modules && mods == null) || (_tab == DriveTab.system && !a.system) ? DriveTab.chart : _tab,
      },
      onSelectionChanged: (s) => setState(() => _tab = s.first),
    );
  }

  Widget _body(DriveSession a, DriveSession? b, double shift, Units u) {
    switch (_tab) {
      case DriveTab.codes:
        return _CodesTab(s: a);
      case DriveTab.freeze:
        return _FreezeTab(s: a, u: u);
      case DriveTab.readiness:
        return _ReadinessTab(s: a);
      case DriveTab.modules:
        return _ModulesTab(s: a);
      case DriveTab.system:
        if (!a.system) break;
        return _SystemTab(
          s: a,
          onPick: (at) {
            setState(() => _tab = DriveTab.chart);
            WidgetsBinding.instance.addPostFrameCallback((_) => _chartKey.currentState?.showAt(at));
          },
        );
      case DriveTab.info:
        return _InfoTab(s: a, path: widget.path, entry: context.read<DriveLibrary>().entry(widget.path));
      case DriveTab.chart:
        break;
    }
    final shown = _shown ?? _defaultChannels(a);
    final aData = _displayData(widget.path, a, u);
    final bData = b == null ? null : _displayData(_bPath!, b, u);
    final channels = <ChartChannel>[];
    for (final key in shown) {
      final ai = a.channelIndex(key);
      final bi = b?.channelIndex(key) ?? -1;
      if (ai < 0 && bi < 0) continue;
      final c = ai >= 0 ? a.channels[ai] : b!.channels[bi];
      // Compare only when both drives stored this channel in the same unit.
      final bOk = bi >= 0 && (ai < 0 || b!.channels[bi].unit == c.unit);
      channels.add(
        ChartChannel(
          key: key,
          label: c.label,
          unit: _unit(c, u),
          decimals: _decimals(c, u),
          aT: ai >= 0 ? a.t : null,
          aV: ai >= 0 ? aData[ai] : null,
          bT: bOk ? b!.t : null,
          bV: bOk ? bData![bi] : null,
        ),
      );
    }
    if (channels.isEmpty) {
      return EmptyState(
        icon: Icons.stacked_line_chart_rounded,
        title: a.channels.isEmpty ? 'No live data in this drive' : 'No channels picked',
        body: a.channels.isEmpty ? 'This file only holds the car details and codes.' : 'Use Channels to choose what to chart.',
      );
    }
    final duration = math.max(a.duration, b == null ? 0.0 : b.duration + shift);
    return DriveChart(
      key: _chartKey,
      channels: channels,
      duration: duration,
      markers: _markers(a),
      started: a.header.started,
      shift: shift,
      gap: _gapFor(a),
      labelWidth: widget.compact ? 112 : 172,
      readoutWidth: widget.compact ? 76 : 116,
      cursorHint: widget.compact ? 'Tap the chart' : 'Move over the chart',
    );
  }

  static List<ChartMarker> _markers(DriveSession s) {
    final out = <ChartMarker>[
      for (final e in s.events)
        ChartMarker(
          e.s,
          e.text.startsWith('reconnected') ? 'reconnected' : e.text,
          e.isLinkLost ? ChartMarkerKind.lost : (e.text.startsWith('reconnected') ? ChartMarkerKind.back : ChartMarkerKind.note),
        ),
      for (final sn in s.snapshots)
        if (sn.kind == SnapKind.codes)
          ChartMarker(sn.s, 'codes read (${(sn.data['dtcs'] as List? ?? const []).length})', ChartMarkerKind.snapshot)
        else if (sn.kind == SnapKind.modules)
          ChartMarker(sn.s, 'module scan', ChartMarkerKind.snapshot),
    ]..sort((x, y) => x.s.compareTo(y.s));
    return out;
  }

  Future<void> _pickChannels(DriveSession a) async {
    final current = {...?_shown};
    final picked = await showDialog<List<String>>(
      context: context,
      builder: (c) => _ChannelDialog(channels: a.channels, selected: current),
    );
    if (picked != null && mounted) setState(() => _shown = picked);
  }

  Future<void> _exportCsv(DriveSession a, Units u) async {
    final lib = context.read<DriveLibrary>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = '${sessionBaseName(a.header.started)}.csv';
    try {
      final text = await lib.csvFor(
        widget.path,
        unitOf: (c) => _unit(c, u),
        convert: (c, v) => c.pidDef == null ? v : u.convert(c.pidDef!, v),
      );
      if (isDesktopPlatform) {
        final loc = await getSaveLocation(
          suggestedName: name,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'CSV', extensions: ['csv']),
          ],
        );
        if (loc == null) return;
        await writeText(loc.path, text);
        messenger?.showSnackBar(SnackBar(content: Text('CSV saved: ${loc.path}')));
      } else {
        final path = await writeTemp(name, text);
        await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
      }
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }
}

String driveTitle(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]} ${d.year} · ${two(d.hour)}:${two(d.minute)}';
}

class _Header extends StatelessWidget {
  const _Header({
    required this.path,
    required this.a,
    required this.entry,
    required this.compact,
    required this.onChannels,
    required this.onExport,
  });
  final String path;
  final DriveSession a;
  final DriveEntry? entry;
  final bool compact;
  final VoidCallback onChannels, onExport;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final lib = context.watch<DriveLibrary>();
    final car = a.header.demo
        ? 'Demo car'
        : SessionSummary.carLabelFor((a.car.vin ?? '').isEmpty ? 'unknown' : a.car.vin!, a.car.vin);
    final sub = [
      formatElapsed(a.duration),
      '${a.channels.length} channel${a.channels.length == 1 ? '' : 's'}',
      if (a.header.adapter.name.isNotEmpty) a.header.adapter.name,
      if (a.header.source != 'csv') car,
    ].join(' · ');
    final badges = <Widget>[
      if (!a.complete) Pill(label: 'Cut short', icon: Icons.content_cut_rounded, color: t.warn),
      if (a.header.source == 'csv') Pill(label: 'CSV log', color: t.muted),
      if ((a.codes ?? const []).isNotEmpty)
        Pill(label: '${a.codes!.length} code${a.codes!.length == 1 ? '' : 's'}', color: t.danger),
      if (a.qualitySummary != null)
        QualityBadge(q: a.qualitySummary, greenPct: context.select<SettingsRepository, int>((x) => x.greenPct)),
    ];
    final others = [
      for (final e in lib.entries)
        if (e.path != path && e.summary.error == null) e,
    ];
    final sameCar = entry == null
        ? <DriveEntry>[]
        : [
            for (final e in others)
              if (e.summary.carKey == entry!.summary.carKey) e,
          ];
    final rest = [
      for (final e in others)
        if (!sameCar.contains(e)) e,
    ];

    MenuItemButton driveItem(DriveEntry e) => MenuItemButton(
      leadingIcon: Icon(lib.comparePath == e.path ? Icons.check_rounded : Icons.show_chart_rounded, size: 18),
      onPressed: () => lib.compare(e.path),
      child: Text('${driveTitle(e.summary.started)}  ·  ${formatElapsed(e.summary.duration)}'),
    );
    Widget heading(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
      child: Text(s, style: TextStyle(color: t.muted, fontSize: 12)),
    );
    final compare = MenuAnchor(
      menuChildren: [
        if (lib.comparePath != null) MenuItemButton(onPressed: () => lib.compare(null), child: const Text('Stop comparing')),
        if (sameCar.isNotEmpty) heading('Same car'),
        for (final e in sameCar.take(30)) driveItem(e),
        if (rest.isNotEmpty) heading('Other drives'),
        for (final e in rest.take(30)) driveItem(e),
      ],
      builder: (context, ctl, _) => Tooltip(
        message: 'Overlay another drive (dashed)',
        child: OutlinedButton.icon(
          onPressed: others.isEmpty ? null : () => ctl.isOpen ? ctl.close() : ctl.open(),
          icon: const Icon(Icons.compare_arrows_rounded, size: 18),
          label: Text(compact ? 'Compare' : (lib.comparePath == null ? 'Compare…' : 'Compare: on')),
        ),
      ),
    );

    final actions = compact
        ? [
            compare,
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (k) {
                if (k == 'channels') onChannels();
                if (k == 'csv') onExport();
                if (k == 'share') shareDrive(context, path, system: a.system);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'channels', child: Text('Channels…')),
                PopupMenuItem(value: 'share', child: Text('Share drive file')),
                PopupMenuItem(value: 'csv', child: Text('Share as CSV')),
              ],
            ),
          ]
        : [
            OutlinedButton.icon(
              onPressed: onChannels,
              icon: const Icon(Icons.checklist_rounded, size: 18),
              label: const Text('Channels'),
            ),
            const SizedBox(width: 8),
            compare,
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: onExport,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('Export CSV'),
            ),
            if (isDesktopPlatform)
              IconButton(
                tooltip: 'Show in folder',
                onPressed: () => revealInFolder(path),
                icon: const Icon(Icons.folder_open_outlined),
              ),
          ];

    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, compact ? 6 : 12, 12, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  driveTitle(a.header.started),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.text, fontSize: compact ? 16 : 19, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.muted, fontSize: 13),
                ),
                if (badges.isNotEmpty) ...[const SizedBox(height: 6), Wrap(spacing: 6, runSpacing: 4, children: badges)],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// "Comparing with … (dashed) · shift −10 −1 +3.0 s +1 +10 · reset · ×".
class _CompareBar extends StatelessWidget {
  const _CompareBar({required this.b, required this.entry, required this.shift});
  final DriveSession b;
  final DriveEntry? entry;
  final double shift;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final lib = context.read<DriveLibrary>();
    final colorB = t.mono
        ? t.muted
        : t.accent2 == t.accent
        ? t.warn
        : t.accent2;
    Widget nudge(String label, double by) => TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(40, 32), padding: const EdgeInsets.symmetric(horizontal: 8)),
      // Read the live value: two quick taps must both count.
      onPressed: () => lib.shiftCompare(((lib.compareShift + by) * 10).round() / 10),
      child: Text(label),
    );
    final swatch = SizedBox(
      width: 22,
      child: Row(
        children: [
          Container(width: 8, height: 2.5, color: colorB),
          const SizedBox(width: 4),
          Container(width: 8, height: 2.5, color: colorB),
        ],
      ),
    );
    final label = Text(
      'Compared with ${driveTitle(b.header.started)} (${formatElapsed(b.duration)})',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: t.text, fontWeight: FontWeight.w500),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Shift', style: TextStyle(color: t.muted)),
        const SizedBox(width: 4),
        nudge('−10', -10),
        nudge('−1', -1),
        nudge('−0.1', -0.1),
        SizedBox(
          width: 70,
          child: Text(
            '${shift >= 0 ? '+' : '−'}${shift.abs().toStringAsFixed(1)} s',
            textAlign: TextAlign.center,
            style: t.number(14, color: colorB),
          ),
        ),
        nudge('+0.1', 0.1),
        nudge('+1', 1),
        nudge('+10', 10),
        // Kept in the layout when hidden so the row doesn't jump.
        Visibility(
          visible: shift != 0,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: TextButton(onPressed: () => lib.shiftCompare(0), child: const Text('Reset')),
        ),
      ],
    );
    final close = IconButton(
      tooltip: 'Stop comparing',
      visualDensity: VisualDensity.compact,
      onPressed: () => lib.compare(null),
      icon: const Icon(Icons.close_rounded, size: 20),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 12, 0),
      padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
      decoration: BoxDecoration(
        color: t.surfaceHigh,
        borderRadius: BorderRadius.circular(t.radius * 0.6),
        border: Border.all(color: t.outline),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 860) {
            return Row(
              children: [
                swatch,
                const SizedBox(width: 6),
                Expanded(child: label),
                controls,
                close,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  swatch,
                  const SizedBox(width: 6),
                  Expanded(child: label),
                  close,
                ],
              ),
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: controls),
            ],
          );
        },
      ),
    );
  }
}

class _ChannelDialog extends StatefulWidget {
  const _ChannelDialog({required this.channels, required this.selected});
  final List<SessionChannel> channels;
  final Set<String> selected;
  @override
  State<_ChannelDialog> createState() => _ChannelDialogState();
}

class _ChannelDialogState extends State<_ChannelDialog> {
  late final Set<String> sel = {...widget.selected};

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return AlertDialog(
      title: const Text('Channels to chart'),
      content: SizedBox(
        width: 380,
        height: math.min(460, 56.0 * widget.channels.length + 8),
        child: ListView(
          children: [
            for (final c in widget.channels)
              CheckboxListTile(
                dense: true,
                value: sel.contains(c.key),
                onChanged: (v) => setState(() => v == true ? sel.add(c.key) : sel.remove(c.key)),
                title: Text(c.label, style: TextStyle(color: t.text)),
                subtitle: Text(
                  '${c.name == c.label ? '' : '${c.name} · '}${c.unit}',
                  style: TextStyle(color: t.muted, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(
            () => sel
              ..clear()
              ..addAll(widget.channels.map((c) => c.key)),
          ),
          child: const Text('All'),
        ),
        TextButton(onPressed: () => setState(sel.clear), child: const Text('None')),
        FilledButton(
          // Keep the file's channel order.
          onPressed: () => Navigator.pop(context, [
            for (final c in widget.channels)
              if (sel.contains(c.key)) c.key,
          ]),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

// ── tabs ──

/// System data: link stats, then every adapter message with its time.
/// Tapping a message shows that moment on the chart.
class _SystemTab extends StatelessWidget {
  const _SystemTab({required this.s, required this.onPick});
  final DriveSession s;
  final ValueChanged<double> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final links = [for (final x in s.snapshots) if (x.kind == 'link') x];
    final mono = TextStyle(color: t.text, fontFamily: 'monospace', fontSize: 13);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: 2 + links.length + s.traffic.length,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              links.isEmpty ? 'No link stats in this drive.' : 'Link, every 10 s',
              style: TextStyle(color: t.muted, fontSize: 12),
            ),
          );
        }
        if (i <= links.length) {
          final d = links[i - 1].data;
          num? n(String k) => d[k] as num?;
          return Text(
            '${formatElapsed(links[i - 1].s)}  ${(n('hz') ?? 0).toStringAsFixed(1)} Hz · ${n('cycles') ?? 0} cycles · '
            '${n('timeouts') ?? 0} timeouts · slowest ${n('slowestMs') ?? 0} ms'
            '${n('volt') == null ? '' : ' · ${n('volt')!.toStringAsFixed(1)} V'}',
            style: TextStyle(color: t.text, fontSize: 13, height: 1.6),
          );
        }
        if (i == links.length + 1) {
          return Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text('Adapter traffic (${s.traffic.length} lines)', style: TextStyle(color: t.muted, fontSize: 12)),
          );
        }
        final m = s.traffic[i - links.length - 2];
        final color = switch (m.dir) {
          '>' => t.accent,
          '!' => t.warn,
          _ => t.text,
        };
        return InkWell(
          onTap: () => onPick(m.s),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              SizedBox(width: 64, child: Text(formatElapsed(m.s, precise: true), style: TextStyle(color: t.muted, fontSize: 12))),
              SizedBox(width: 18, child: Text(m.dir, style: mono.copyWith(color: color))),
              Expanded(child: Text(m.text, style: mono.copyWith(color: color))),
              if (m.ms != null) Text('${m.ms} ms', style: TextStyle(color: t.muted, fontSize: 12)),
            ]),
          ),
        );
      },
    );
  }
}

class _TabList extends StatelessWidget {
  const _TabList({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: children);
}

String _at(SessionSnapshot? s) => s == null ? '' : ' · read ${formatElapsed(s.s)} into the drive';

class _CodesTab extends StatelessWidget {
  const _CodesTab({required this.s});
  final DriveSession s;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final codes = s.codes;
    if (codes == null) {
      return EmptyState(
        icon: Icons.warning_amber_rounded,
        title: 'Codes were not read during this drive',
        body: s.header.source == 'csv'
            ? 'CSV logs from 0.1.x only hold live data.'
            : 'Open Codes on the phone while recording and the codes, freeze frame and readiness go into the drive file.',
      );
    }
    final snap = s.latest(SnapKind.codes);
    final mil = s.readiness?.milOn;
    return _TabList(
      children: [
        RevCard(
          child: Row(
            children: [
              Icon(
                codes.isEmpty ? Icons.verified_rounded : Icons.warning_amber_rounded,
                color: codes.isEmpty ? t.ok : t.warn,
                size: 30,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      codes.isEmpty ? 'No trouble codes' : '${codes.length} code${codes.length == 1 ? '' : 's'} stored',
                      style: TextStyle(color: t.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${mil == null
                          ? ''
                          : mil
                          ? 'Check-engine light ON'
                          : 'Check-engine light off'}${_at(snap)}',
                      style: TextStyle(color: t.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        for (final kind in DtcKind.values)
          if (codes.any((d) => d.kind == kind)) ...[
            SectionLabel('${kind.label} codes'),
            for (final d in codes.where((d) => d.kind == kind))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RevCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 78,
                        child: Text(
                          d.code,
                          style: t.number(17, color: kind == DtcKind.pending ? t.warn : t.danger, weight: FontWeight.w700),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(d.description, style: TextStyle(color: t.text, height: 1.3)),
                            const SizedBox(height: 4),
                            Text(
                              '${d.system} · ${d.isGeneric ? 'Generic (SAE)' : 'Manufacturer-specific'}${d.ecu.isEmpty ? '' : ' · ECU ${d.ecu}'}',
                              style: TextStyle(color: t.muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
      ],
    );
  }
}

class _FreezeTab extends StatelessWidget {
  const _FreezeTab({required this.s, required this.u});
  final DriveSession s;
  final Units u;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final f = s.freezeFrame;
    if (f == null) {
      return EmptyState(
        icon: Icons.ac_unit_rounded,
        title: 'No freeze frame',
        body: s.codes == null
            ? 'Codes were not read during this drive.'
            : 'The engine computer had no freeze frame stored (no confirmed code).',
      );
    }
    return _TabList(
      children: [
        SectionLabel('Freeze frame${f.triggerDtc == null ? '' : ' · ${f.triggerDtc}'}'),
        RevCard(
          child: Column(
            children: [
              Text(
                'Snapshot the engine computer saved when the code was set${_at(s.latest(SnapKind.freeze))}.',
                style: TextStyle(color: t.muted, fontSize: 13),
              ),
              const SizedBox(height: 8),
              for (final e in f.values.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(e.key.name, style: TextStyle(color: t.text)),
                      ),
                      Text('${u.format(e.key, e.value)} ${u.unit(e.key)}', style: t.number(15)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReadinessTab extends StatelessWidget {
  const _ReadinessTab({required this.s});
  final DriveSession s;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final r = s.readiness;
    if (r == null) {
      return const EmptyState(
        icon: Icons.fact_check_outlined,
        title: 'No readiness data',
        body: 'Readiness is read when the phone connects, so drives recorded with 0.1.9 or later carry it.',
      );
    }
    final done = r.monitors.values.where((m) => m.$2).length;
    return _TabList(
      children: [
        RevCard(
          child: Row(
            children: [
              Icon(Icons.fact_check_outlined, color: done == r.monitors.length ? t.ok : t.warn, size: 30),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$done of ${r.monitors.length} monitors complete',
                      style: TextStyle(color: t.text, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${r.milOn ? 'Check-engine light ON' : 'Check-engine light off'} · ${r.isDiesel ? 'diesel' : 'petrol'}${_at(s.latest(SnapKind.readiness))}',
                      style: TextStyle(color: t.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        RevCard(
          child: Column(
            children: [
              for (final e in r.monitors.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Icon(
                        e.value.$2 ? Icons.check_circle_rounded : Icons.timelapse_rounded,
                        size: 18,
                        color: e.value.$2 ? t.ok : t.warn,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(e.key, style: TextStyle(color: t.text)),
                      ),
                      Text(e.value.$2 ? 'Complete' : 'Not complete', style: TextStyle(color: e.value.$2 ? t.muted : t.warn)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModulesTab extends StatelessWidget {
  const _ModulesTab({required this.s});
  final DriveSession s;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final mods = s.modules ?? const [];
    return _TabList(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text('VW-group module scan (read-only)${_at(s.latest(SnapKind.modules))}.', style: TextStyle(color: t.muted)),
        ),
        for (final m in mods.where((m) => m.present))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: RevCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(m.module.address, style: t.number(16, weight: FontWeight.w700)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          m.systemName ?? m.module.name,
                          style: TextStyle(color: t.text, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (m.dtcs.isNotEmpty)
                        Pill(label: '${m.dtcs.length} fault${m.dtcs.length == 1 ? '' : 's'}', color: t.danger),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (m.partNumber != null) 'Part ${m.partNumber}',
                      if (m.softwareVersion != null) 'SW ${m.softwareVersion}',
                      if (m.hardwareNumber != null) 'HW ${m.hardwareNumber}',
                    ].join(' · '),
                    style: TextStyle(color: t.muted, fontSize: 12),
                  ),
                  for (final d in m.dtcs)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${d.code}  ${d.description} — ${d.statusText}', style: TextStyle(color: t.text, fontSize: 13)),
                    ),
                ],
              ),
            ),
          ),
        if (!mods.any((m) => m.present)) Text('No module answered.', style: TextStyle(color: t.muted)),
      ],
    );
  }
}

class _InfoTab extends StatelessWidget {
  const _InfoTab({required this.s, required this.path, required this.entry});
  final DriveSession s;
  final String path;
  final DriveEntry? entry;
  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final h = s.header;
    final car = s.car;
    final rate = s.duration > 0 ? s.length / s.duration : 0;
    Widget row(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(k, style: TextStyle(color: t.muted)),
          ),
          Expanded(
            child: SelectableText(v.isEmpty ? '—' : v, style: TextStyle(color: t.text)),
          ),
        ],
      ),
    );
    return _TabList(
      children: [
        const SectionLabel('Drive'),
        RevCard(
          child: Column(
            children: [
              row('Started', driveTitle(h.started)),
              row('Length', formatElapsed(s.duration)),
              row('Samples', '${s.length} (${rate.toStringAsFixed(1)} per second)'),
              row('Link drops', '${s.events.where((e) => e.isLinkLost).length}'),
              row('File', path),
              row('Complete', s.complete ? 'Yes' : 'No — recording was cut short; everything up to the cut is shown'),
              if (s.skippedLines > 0) row('Unreadable lines', '${s.skippedLines} skipped'),
              row(
                'Recorded on',
                h.source == 'csv' ? 'CSV log (0.1.x)' : '${h.source}${h.app.isEmpty ? '' : ' · Revline ${h.app}'}',
              ),
            ],
          ),
        ),
        const SectionLabel('Car'),
        RevCard(
          child: Column(
            children: [
              row('VIN', car.vin ?? ''),
              row('ECU', car.ecu ?? ''),
              row('Calibration ID', car.calId ?? ''),
              if (h.demo) row('Note', 'Demo car (simulated)'),
            ],
          ),
        ),
        const SectionLabel('Adapter'),
        RevCard(
          child: Column(
            children: [
              row('Name', h.adapter.name),
              row('Connection', h.adapter.kind),
              row('Chip', h.adapter.version),
              row('Protocol', h.adapter.protocol),
            ],
          ),
        ),
      ],
    );
  }
}
