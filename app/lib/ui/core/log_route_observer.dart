import 'package:material_ui/material_ui.dart';
import 'package:obd_core/obd_core.dart';

/// Writes pushed and popped pages to the debug log (area `ui`, FINE), so a
/// log shows which screen the user was on when something went wrong.
class LogRouteObserver extends NavigatorObserver {
  static final _log = RevLog.of('ui');

  static String _name(Route<dynamic>? r) {
    if (r == null) return '-';
    final n = r.settings.name;
    if (n != null && n.isNotEmpty) return n;
    if (r is PopupRoute) return 'popup';
    return r.runtimeType.toString().split('<').first;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log.fine('page pushed: ${_name(route)} (over ${_name(previousRoute)})');

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log.fine('page popped: ${_name(route)} (back to ${_name(previousRoute)})');

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _log.fine('page replaced: ${_name(oldRoute)} → ${_name(newRoute)}');
}
