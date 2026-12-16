import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

import '../../../data/repositories/vehicle_repository.dart' show packLiveKey;
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';

/// Manufacturer live values from the car's installed pack, one card per group
/// (Engine, Climate …). Reading is on request, a group at a time: each value is
/// a separate `22` request to its own module, and live polling pauses while a
/// group is read, so the whole pack is never polled at once.
class PackLiveView extends StatelessWidget {
  const PackLiveView({
    super.key,
    required this.title,
    required this.notice,
    required this.rows,
    required this.readings,
    required this.readingGroup,
    required this.onRead,
    this.readAt = const {},
    this.error,
  });

  final String title;

  /// The pack's licence/credit line (shown under the title).
  final String notice;
  final List<BrandLivePid> rows;
  final Map<String, BrandLiveReading> readings;

  /// The group being read, if any.
  final String? readingGroup;
  final Map<String, DateTime> readAt;
  final String? error;
  final void Function(String group) onRead;

  static const other = 'Other';

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final groups = <String, List<BrandLivePid>>{};
    for (final r in rows) {
      final g = (r.group == null || r.group!.trim().isEmpty) ? other : r.group!.trim();
      groups.putIfAbsent(g, () => []).add(r);
    }
    final names = groups.keys.toList()
      ..sort((a, b) => a == other ? 1 : b == other ? -1 : a.compareTo(b));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 16)),
      const SizedBox(height: 4),
      Text(
        '${rows.length} values from the installed pack. Tap Read on a group: Revline asks each module once '
        'and pauses the gauges meanwhile.',
        style: TextStyle(color: t.muted, fontSize: 13),
      ),
      if (notice.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(notice, style: TextStyle(color: t.muted, fontSize: 11)),
      ],
      if (error != null) ...[
        const SizedBox(height: 8),
        Text(error!, style: TextStyle(color: t.danger)),
      ],
      const SizedBox(height: 12),
      for (final g in names) ...[
        _GroupCard(
          name: g,
          rows: groups[g]!,
          readings: readings,
          busy: readingGroup == g,
          blocked: readingGroup != null && readingGroup != g,
          readAt: readAt[g],
          onRead: () => onRead(g),
        ),
        const SizedBox(height: 12),
      ],
    ]);
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.name,
    required this.rows,
    required this.readings,
    required this.busy,
    required this.blocked,
    required this.readAt,
    required this.onRead,
  });

  final String name;
  final List<BrandLivePid> rows;
  final Map<String, BrandLiveReading> readings;
  final bool busy;
  final bool blocked;
  final DateTime? readAt;
  final VoidCallback onRead;

  String _time(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}:${d.second.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    return RevCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: TextStyle(color: t.text, fontWeight: FontWeight.w700)),
                Text(
                  '${rows.length} values${readAt == null ? '' : ' · read ${_time(readAt!)}'}',
                  style: TextStyle(color: t.muted, fontSize: 12),
                ),
              ]),
            ),
            if (busy)
              Padding(
                padding: const EdgeInsets.all(10),
                child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: t.accent)),
              )
            else
              TextButton.icon(
                key: ValueKey('pack-live-read-$name'),
                onPressed: blocked ? null : onRead,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(readAt == null ? 'Read' : 'Read again'),
              ),
          ]),
        ),
        for (final r in rows) ...[
          Divider(height: 1, color: t.outline),
          _Row(pid: r, reading: readings[packLiveKey(r)]),
        ],
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.pid, required this.reading});
  final BrandLivePid pid;
  final BrandLiveReading? reading;

  static String _hex(int v, int w) => v.toRadixString(16).toUpperCase().padLeft(w, '0');

  /// Short, plain reason for a value that didn't come back.
  static String failure(BrandLiveReading r) => switch (r.nrc) {
        0x31 || 0x12 || 0x11 => 'Not supported by this module',
        0x22 => 'Not available right now',
        0x33 => 'Locked by the module',
        0x7F || 0x7E => 'Needs another session',
        null => r.error ?? 'No answer',
        final n => 'Refused (NRC ${_hex(n, 2)})',
      };

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final r = reading;
    final where = '22 ${_hex(pid.did, 4)}${pid.tx == null ? '' : ' · ${_hex(pid.tx!, 3)}'}';
    final String value;
    if (r == null) {
      value = '--';
    } else if (!r.ok) {
      value = '';
    } else if (r.text != null) {
      value = r.text!;
    } else {
      final v = r.value!;
      final whole = pid.scale == pid.scale.roundToDouble() && pid.offset == pid.offset.roundToDouble();
      value = whole ? v.toStringAsFixed(0) : v.toStringAsFixed(v.abs() >= 10 ? 1 : 2);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(pid.name, style: TextStyle(color: t.text)),
            Text(
              r != null && !r.ok ? '$where · ${failure(r)}' : where,
              style: TextStyle(color: t.muted, fontSize: 12),
            ),
          ]),
        ),
        Text(value, style: t.number(18)),
        const SizedBox(width: 6),
        SizedBox(width: 44, child: Text(r?.text != null ? '' : pid.unit, style: TextStyle(color: t.muted, fontSize: 12))),
      ]),
    );
  }
}
