import 'package:obd_core/obd_core.dart';

import 'serial_api.dart';

/// Web build: browsers cannot open serial ports this way.
const bool desktopSerialAvailable = false;

Future<List<DesktopPort>> listDesktopPorts() async => const [];

SerialLink createDesktopSerialLink(String path) =>
    throw UnsupportedError('Serial ports need the desktop app.');
