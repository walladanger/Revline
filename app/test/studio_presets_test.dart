import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:revline/ui/core/tokens.dart';

/// Studio comes in a day and a night version (Warwick, 2026-11-30).
void main() {
  double contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
  }

  test('named Studio Day and Studio Night; the day id stays "studio" so a saved choice carries over', () {
    expect(Presets.studio.name, 'Studio Day');
    expect(Presets.studioNight.name, 'Studio Night');
    expect(Presets.byId('studio'), same(Presets.studio));
    expect(Presets.byId('studioNight'), same(Presets.studioNight));
    expect(Presets.all.map((p) => p.id), ['garage', 'telemetry', 'workshop', 'studio', 'studioNight', 'glass']);
    expect(Presets.all.map((p) => p.id).toSet(), hasLength(Presets.all.length), reason: 'ids are unique');
  });

  test('both are Studio: same layout, font, grey-only fills and gauge glow; one light, one dark', () {
    for (final p in [Presets.studio, Presets.studioNight]) {
      expect([p.isStudio, p.mono, p.extendedRail, p.fontFamily, p.defaultStyle], [true, true, true, 'DMSans', GaugeStyle.arc],
          reason: p.id);
    }
    expect(Presets.studio.brightness, Brightness.light);
    expect(Presets.studioNight.brightness, Brightness.dark);
    final d = Presets.studio.gaugeGlow!, n = Presets.studioNight.gaugeGlow!;
    expect([n.sigma, n.strength, n.width, n.followsValue, n.rpmBar], [d.sigma, d.strength, d.width, d.followsValue, d.rpmBar]);
    expect(Presets.garage.isStudio, isFalse);
  });

  test('Studio Night reads well: text 4.5:1 or better, gauge fills 3:1, links 4.5:1 on its panels', () {
    final n = Presets.studioNight;
    expect(contrast(n.text, n.surface), greaterThan(12));
    expect(contrast(n.muted, n.surface), greaterThanOrEqualTo(4.5));
    expect(contrast(n.accent, n.surface), greaterThanOrEqualTo(3));
    expect(contrast(n.accent, n.track), greaterThanOrEqualTo(3), reason: 'arc fill against its track');
    expect(contrast(n.selection, n.surface), greaterThanOrEqualTo(4.5));
    expect(contrast(n.danger, n.surface), greaterThanOrEqualTo(4.5));
  });

  testWidgets('Studio Night builds a dark theme', (tester) async {
    final theme = Presets.studioNight.toTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, Presets.studioNight.bg);
    expect(theme.extension<RevTokens>(), same(Presets.studioNight));
  });
}
