import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/services/log/debug_log.dart';
import '../../core/tokens.dart';
import 'log_style.dart';

/// The last [DebugLog.ringSize] records as they arrive: level chips, an area
/// filter, search, pause, long-press to copy. Refreshes at most 4 times a
/// second.
class LogLiveView extends StatefulWidget {
  const LogLiveView({super.key, required this.log});
  final DebugLog log;

  @override
  State<LogLiveView> createState() => _LogLiveViewState();
}

class _LogLiveViewState extends State<LogLiveView> {
  static const _letters = ['E', 'W', 'I', 'D', 'V'];
  static const _refresh = Duration(milliseconds: 250);

  final _scroll = ScrollController();
  final _search = TextEditingController();
  final Set<String> _shown = {..._letters};
  String? _area; // null: every area
  bool _paused = false;
  late List<LogLine> _lines = widget.log.recent;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Polled rather than per notification: the ring fills before the log
    // has a file too, when there are no notifications.
    _timer = Timer.periodic(_refresh, (_) => _pull());
    WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _pull() {
    if (_paused || !mounted) return;
    final now = widget.log.recent;
    if (now.length == _lines.length && (now.isEmpty || identical(now.last, _lines.last))) return;
    setState(() => _lines = now);
    WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
  }

  void _toEnd() {
    if (!_scroll.hasClients || _paused) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  List<LogLine> get _filtered {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final l in _lines)
        if (_shown.contains(RevLog.letter(l.level)) &&
            (_area == null || l.area == _area) &&
            (q.isEmpty || l.text.toLowerCase().contains(q)))
          l,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final areas = {...RevLog.areas, for (final l in _lines) l.area}.toList();
    final shown = _filtered;
    return Column(children: [
      Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final letter in _letters)
            FilterChip(
              key: ValueKey('live:level:$letter'),
              label: Text(letter, style: logTextStyle(t, color: logLetterColor(t, letter)).copyWith(fontWeight: FontWeight.w700, fontSize: 13)),
              selected: _shown.contains(letter),
              showCheckmark: false,
              selectedColor: t.surfaceHigh,
              backgroundColor: Colors.transparent,
              visualDensity: VisualDensity.compact,
              onSelected: (on) => setState(() => on ? _shown.add(letter) : _shown.remove(letter)),
            ),
          DropdownButton<String?>(
            key: const ValueKey('live:area'),
            value: _area,
            underline: const SizedBox(),
            hint: const Text('All areas'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('All areas')),
              for (final a in areas) DropdownMenuItem<String?>(value: a, child: Text(a)),
            ],
            onChanged: (a) => setState(() => _area = a),
          ),
          SizedBox(
            width: 200,
            child: TextField(
              key: const ValueKey('live:search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                hintText: 'Search',
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('live:pause'),
            tooltip: _paused ? 'Resume' : 'Pause',
            onPressed: () {
              setState(() => _paused = !_paused);
              if (!_paused) _pull();
            },
            icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
          ),
          Text('${shown.length} of ${_lines.length}', style: TextStyle(color: t.muted, fontSize: 12)),
        ]),
      ),
      const Divider(height: 1),
      Expanded(
        child: shown.isEmpty
            ? Center(child: Text('Nothing to show', style: TextStyle(color: t.muted)))
            : Scrollbar(
                controller: _scroll,
                child: ListView.builder(
                  key: const ValueKey('live:list'),
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final l = shown[i];
                    return GestureDetector(
                      onLongPress: () {
                        Clipboard.setData(ClipboardData(text: l.text));
                        ScaffoldMessenger.maybeOf(context)
                            ?.showSnackBar(const SnackBar(content: Text('Line copied'), duration: Duration(seconds: 1)));
                      },
                      child: Text(l.text, style: logTextStyle(t, color: logLetterColor(t, RevLog.letter(l.level)))),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}
