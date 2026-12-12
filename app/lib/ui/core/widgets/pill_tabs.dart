import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

/// The app's tab strip: a rounded track with the selected tab raised, as on
/// the car page (Overview · Service · Codes · Details).
class PillTabs extends StatelessWidget {
  const PillTabs({super.key, required this.labels, required this.index, required this.onTap, this.keyOf});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;

  /// Test keys for each tab.
  final Key Function(int index, String label)? keyOf;

  @override
  Widget build(BuildContext context) {
    final t = context.rev;
    final r = BorderRadius.circular(t.radius * 0.6 + 2);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: t.track, borderRadius: r),
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              key: keyOf?.call(i, labels[i]),
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == index ? t.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(t.radius * 0.6),
                  border: i == index && t.borderWidth > 0 ? Border.all(color: t.outline) : null,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(t.label(labels[i]),
                      style: TextStyle(
                        color: i == index ? t.text : t.muted,
                        fontSize: 13,
                        fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                        letterSpacing: t.upperLabels ? 0.8 : 0,
                      )),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

