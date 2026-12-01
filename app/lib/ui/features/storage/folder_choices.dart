import 'package:material_ui/material_ui.dart';

import '../../../data/services/storage/data_folder.dart';
import '../../core/tokens.dart';
import '../../core/widgets/surfaces.dart';
import 'deliver.dart' show formatBytes;

/// The places the data folder can go: path, free space, and greyed out with
/// the reason when it can't be used. A *Choose a folder…* entry (desktop)
/// calls [onPick]; a picked folder that isn't one of [choices] shows as an
/// extra selected row.
class FolderChoiceList extends StatelessWidget {
  const FolderChoiceList({
    super.key,
    required this.choices,
    required this.selected,
    required this.onSelect,
    this.onPick,
  });

  final List<FolderChoice> choices;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback? onPick;

  @override
  Widget build(BuildContext context) {
    final listed = choices.where((c) => !c.isPicker).map((c) => c.path).toSet();
    final custom = selected != null && selected!.isNotEmpty && !listed.contains(selected);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in choices)
        if (!c.isPicker)
          _ChoiceTile(
            key: ValueKey('choice:${c.path}'),
            title: c.label,
            path: c.path,
            free: c.freeBytes,
            why: c.whyNot,
            note: c.note,
            isDefault: c.isDefault,
            selected: c.path == selected,
            onTap: c.writable ? () => onSelect(c.path) : null,
          ),
      if (custom)
        _ChoiceTile(
          key: const ValueKey('choice:custom'),
          title: 'Your folder',
          path: selected!,
          selected: true,
          onTap: () => onSelect(selected!),
        ),
      for (final c in choices)
        if (c.isPicker)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('choice:pick'),
                onPressed: onPick,
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(c.label.isEmpty ? 'Choose a folder…' : c.label),
              ),
            ),
          ),
    ]);
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    super.key,
    required this.title,
    required this.path,
    required this.selected,
    required this.onTap,
    this.free,
    this.why,
    this.note,
    this.isDefault = false,
  });

  final String title, path;
  final int? free;
  final String? why, note;
  final bool isDefault, selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final enabled = onTap != null;
    final fg = enabled ? t.text : t.muted.withValues(alpha: 0.7);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: enabled ? 1 : 0.6,
        child: RevCard(
          selected: selected,
          onTap: onTap,
          padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 20,
                color: selected ? t.accent : t.muted,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(title, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  ),
                  if (isDefault) ...[
                    const SizedBox(width: 8),
                    Text('recommended', style: TextStyle(color: t.muted, fontSize: 12)),
                  ],
                ]),
                const SizedBox(height: 3),
                Text(path, style: TextStyle(color: t.muted, fontSize: 12.5, height: 1.3)),
                if (why != null) ...[
                  const SizedBox(height: 4),
                  Text(why!, style: TextStyle(color: t.warn, fontSize: 12.5, height: 1.3)),
                ] else if (note != null) ...[
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1, right: 4),
                      child: Icon(Icons.warning_amber_rounded, size: 14, color: t.warn),
                    ),
                    Expanded(child: Text(note!, style: TextStyle(color: t.warn, fontSize: 12.5, height: 1.3))),
                  ]),
                ],
              ]),
            ),
            if (free != null) ...[
              const SizedBox(width: 10),
              Text('${formatBytes(free!)} free', style: TextStyle(color: t.muted, fontSize: 12.5)),
            ],
          ]),
        ),
      ),
    );
  }
}
