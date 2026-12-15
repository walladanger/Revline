import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';
import 'package:provider/provider.dart';
import 'package:revline/data/repositories/vehicle_repository.dart';
import 'package:revline/ui/core/tokens.dart';
import 'package:revline/ui/features/terminal/can_workspace_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('desktop workspace shares traffic, trace inspector and console', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1200, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final vehicle = VehicleRepository();
    addTearDown(vehicle.dispose);
    vehicle.traffic.add(TrafficEntry(TrafficDir.tx, '010C'));
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: vehicle,
      child: MaterialApp(
        theme: ThemeData(extensions: const [Presets.garage]),
        home: const Scaffold(body: CanWorkspaceView()),
      ),
    ));
    expect(find.text('Adapter traffic'), findsOneWidget);
    expect(find.text('010C'), findsOneWidget);
    await tester.tap(find.text('Pause view'));
    await tester.pump();
    expect(find.text('View paused'), findsOneWidget);
    await tester.tap(find.text('Resume view'));
    await tester.tap(find.text('Trace analysis'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '(10.000) can0 123#AABB\n(10.100) can0 123#AACC');
    await tester.tap(find.text('Analyze pasted text'));
    await tester.pump();
    expect(find.text('Frame inspector'), findsOneWidget);
    expect(find.text('0  AA'), findsOneWidget);
    expect(find.text('1  CC'), findsOneWidget);
    await tester.tap(find.text('Adapter console'));
    await tester.pump();
    expect(find.text('Connect to use the console'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
