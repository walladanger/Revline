import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/widgets/gauges.dart';

/// Glow behind the gauges' filled parts: Studio's (tuned by Warwick on
/// 2026-11-30) follows the value and reaches the rpm bar; Glass keeps the
/// fixed glow it always had; the other presets have none.
void main() {
  Future<RenderObject> arc(WidgetTester tester, String preset, double value) async {
    await tester.pumpWidget(MaterialApp(
      theme: Presets.byId(preset).toTheme(),
      home: Scaffold(
        body: SizedBox(
          width: 250,
          child: ArcGauge(GaugeData(label: 'Engine load', unit: '%', min: 0, max: 100, value: value, text: '$value')),
        ),
      ),
    ));
    return tester.renderObject(find.descendant(of: find.byType(ArcGauge), matching: find.byType(CustomPaint)).first);
  }

  Future<RenderObject> rpmBar(WidgetTester tester, String preset, double rpm) async {
    await tester.pumpWidget(MaterialApp(
      theme: Presets.byId(preset).toTheme(),
      home: Scaffold(
        body: SizedBox(width: 600, child: RpmLedBar(rpm: rpm, redline: 6500, maxRpm: 8000, text: '$rpm')),
      ),
    ));
    await tester.pumpAndSettle(); // the bar animates from the last reading
    return tester.renderObject(find.descendant(of: find.byType(RpmLedBar), matching: find.byType(CustomPaint)).first);
  }

  test('Studio: 9 px, 58 %, 1.5x, stronger as the value rises, rpm bar too', () {
    final g = Presets.studio.gaugeGlow!;
    expect([g.sigma, g.strength, g.width, g.followsValue, g.rpmBar], [9, 0.58, 1.5, true, true]);
    expect(g.alphaAt(0), closeTo(0.145, 1e-9));
    expect(g.alphaAt(0.5), closeTo(0.3625, 1e-9));
    expect(g.alphaAt(1), closeTo(0.58, 1e-9));
    expect(g.alphaAt(1.4), closeTo(0.58, 1e-9), reason: 'clamped');
  });

  test('Glass keeps its fixed glow; Garage, Telemetry and Workshop have none', () {
    final g = Presets.glass.gaugeGlow!;
    expect([g.sigma, g.strength, g.width, g.followsValue, g.rpmBar], [8, 0.25, 1.8, false, false]);
    expect(g.alphaAt(0.1), 0.25);
    for (final p in [Presets.garage, Presets.telemetry, Presets.workshop]) {
      expect(p.gaugeGlow, isNull, reason: p.id);
    }
  });

  testWidgets('Studio arc: track, then the glow in the fill colour, then the fill', (tester) async {
    final ro = await arc(tester, 'studio', 60);
    final slate = Presets.studio.accent;
    expect(ro, paintsExactlyCountTimes(#drawArc, 3));
    expect(
      ro,
      paints
        ..arc(color: Presets.studio.track)
        ..arc(color: slate.withValues(alpha: Presets.studio.gaugeGlow!.alphaAt(0.6)))
        ..arc(color: slate),
    );
  });

  testWidgets('Studio arc at zero: no glow (nothing filled)', (tester) async {
    expect(await arc(tester, 'studio', 0), paintsExactlyCountTimes(#drawArc, 1));
  });

  testWidgets('Glass arc: the same glow as before (25 %, whatever the value)', (tester) async {
    final ro = await arc(tester, 'glass', 30);
    expect(ro, paints..arc(color: Presets.glass.track)..arc(color: Presets.glass.accent.withValues(alpha: 0.25))..arc(color: Presets.glass.accent));
  });

  testWidgets('Garage arc: track and fill only', (tester) async {
    expect(await arc(tester, 'garage', 60), paintsExactlyCountTimes(#drawArc, 2));
  });

  testWidgets('rpm bar: a glow under each lit cell in Studio, none in Garage or Glass', (tester) async {
    // 40 cells; 2400 of 8000 rpm lights 12
    expect(await rpmBar(tester, 'studio', 2400), paintsExactlyCountTimes(#drawRRect, 40 + 12));
    expect(await rpmBar(tester, 'garage', 2400), paintsExactlyCountTimes(#drawRRect, 40));
    expect(await rpmBar(tester, 'glass', 2400), paintsExactlyCountTimes(#drawRRect, 40));
    expect(await rpmBar(tester, 'studio', 0), paintsExactlyCountTimes(#drawRRect, 40));
  });
}
