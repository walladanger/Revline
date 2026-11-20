import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/services/reminder_service.dart';

void main() {
  final now = DateTime(2026, 11, 19);
  (ServiceItem, ServiceStatus) at(double odo, {double last = 0}) {
    final item = ServiceItem(id: 'oil', name: 'Oil', intervalKm: 10000, lastKm: last, lastDate: now);
    return (item, evaluateService(item, odometerKm: odo, now: now));
  }

  test('notifies once per worsening step, again after a service is recorded', () {
    var state = <String, String>{};
    List<(ServiceItem, ServiceStatus)> due;

    (due, state) = reminderTransitions([at(5000)], state);
    expect(due, isEmpty, reason: 'ok: nothing to say');

    (due, state) = reminderTransitions([at(9500)], state);
    expect(due.single.$2.state, ServiceState.dueSoon);

    (due, state) = reminderTransitions([at(9700)], state);
    expect(due, isEmpty, reason: 'still due soon: no repeat');

    (due, state) = reminderTransitions([at(10200)], state);
    expect(due.single.$2.state, ServiceState.overdue);

    (due, state) = reminderTransitions([at(10900)], state);
    expect(due, isEmpty, reason: 'still overdue: no repeat');

    // Oil changed at 10 900: back to ok, and it can remind again later.
    (due, state) = reminderTransitions([at(10900, last: 10900)], state);
    expect(due, isEmpty);
    expect(state['oil'], 'ok');
    (due, state) = reminderTransitions([at(20400, last: 10900)], state);
    expect(due.single.$2.state, ServiceState.dueSoon);
  });
}
