import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';

import 'debug_log.dart';
import 'log_store.dart' show listenIsolateErrors;

final Logger _app = RevLog.of('app');
DebugLog? _hookedFor;
bool _isolateHooked = false;

/// Sends every uncaught error to the debug log at SEVERE with its stack
/// trace: Flutter framework errors, errors that reach the platform
/// dispatcher, and errors that reach the isolate's top level. [log] must be
/// started; SEVERE records are written at once. Calling it again for the same
/// log does nothing.
void installErrorHooks(DebugLog log) {
  if (identical(_hookedFor, log)) return;
  _hookedFor = log;
  FlutterError.onError = (details) {
    _severe(_describe(details), details.exception, details.stack);
    if (kDebugMode) FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    _severe('uncaught error (platform)', e, st);
    return true;
  };
  if (!_isolateHooked) {
    _isolateHooked = true;
    listenIsolateErrors((e, st) => _severe('uncaught error (isolate)', e, st));
  }
}

/// The `onError` of the `runZonedGuarded` around `main()`.
void onZoneError(Object e, StackTrace st) =>
    _severe('uncaught error (zone)', e, st);

void _severe(String what, Object e, StackTrace? st) {
  try {
    _app.severe(what, e, st);
  } catch (_) {
    // An error while logging (e.g. raised inside a log listener) is dropped.
  }
}

String _describe(FlutterErrorDetails d) {
  try {
    final where = [
      if (d.library != null) d.library!,
      if (d.context != null) d.context!.toDescription(),
    ].where((s) => s.isNotEmpty).join(', ');
    return where.isEmpty ? 'Flutter error' : 'Flutter error ($where)';
  } catch (_) {
    return 'Flutter error';
  }
}
