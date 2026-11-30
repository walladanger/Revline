import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/core/widgets/gauges.dart';
import 'package:revline/ui/features/packs/pack_screen_view.dart';

void main() {
  GaugeData rpm(double? v) => GaugeData(
        label: 'RPM',
        unit: 'rpm',
        min: 0,
        max: 8000,
        value: v,
        text: v == null ? '--' : v.round().toString(),
        warn: 6500,
      );

  const screen = PackScreen(
    id: 'measuring_blocks',
    cols: 2,
    rows: [
      PackRow([
        PackCell(
          PackBlock(
            kind: PackBlockKind.value,
            binding: PackBinding('pid', '010C'),
            style: 'arc',
            min: 0,
            max: 8000,
            warnAbove: 6500,
          ),
        ),
        PackCell(
          PackBlock(
            kind: PackBlockKind.text,
            runs: [
              PackTextRun(text: 'Engine speed '),
              PackTextRun(binding: PackBinding('pid', '010C')),
              PackTextRun(text: ' rpm'),
            ],
          ),
        ),
      ]),
      PackRow([
        PackCell(
          PackBlock(kind: PackBlockKind.button, label: 'Oil reset', action: 'oil_reset'),
          colSpan: 2,
        ),
      ]),
    ],
  );

  Widget wrap(Widget child) => MaterialApp(
        theme: Presets.garage.toTheme(),
        home: Scaffold(body: child),
      );

  testWidgets('renders a value gauge, live text slot and a button', (tester) async {
    String? tapped;
    await tester.pumpWidget(wrap(PackScreenView(
      screen: screen,
      resolve: (b) => b.ref == '010C' ? rpm(2500) : null,
      resolveText: (b) => b.ref == '010C' ? '2500' : '--',
      onButton: (a) => tapped = a,
    )));

    expect(find.text('2500'), findsOneWidget); // the gauge value
    expect(find.text('Engine speed 2500 rpm'), findsOneWidget); // text runs joined
    expect(find.text('Oil reset'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Oil reset'));
    expect(tapped, 'oil_reset');
  });

  testWidgets('shows a placeholder when a binding has no live value', (tester) async {
    await tester.pumpWidget(wrap(PackScreenView(
      screen: screen,
      resolve: (_) => null, // nothing live
    )));
    expect(find.text('--'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
