/// Transport-agnostic OBD-II core (ELM327 text + binary-framed dongles),
/// shared by the mobile and desktop apps.
library;

export 'src/care/service_schedule.dart';
export 'src/computed/alarms.dart';
export 'src/computed/trip_computer.dart';
export 'src/demo/demo_elm.dart';
export 'src/demo/tp20_sim.dart';
export 'src/demo/kline_sim.dart';
export 'src/kline/kline_port.dart';
export 'src/kline/kline_scan.dart';
export 'src/kline/kline_sessions.dart';
export 'src/tp20/can_port.dart';
export 'src/tp20/elm_can_port.dart';
export 'src/tp20/kwp2000.dart';
export 'src/tp20/tp20_channel.dart';
export 'src/dongle/dongle_client.dart';
export 'src/dongle/dongle_session.dart';
export 'src/dongle/framing.dart';
export 'src/dongle/vag_uds.dart';
export 'src/dtc.dart';
export 'src/elm/adapter_test.dart';
export 'src/elm/elm_response.dart';
export 'src/elm/elm_session.dart';
export 'src/elm/protocols.dart';
export 'src/log/redact.dart';
export 'src/log/rev_log.dart';
export 'src/obd_client.dart';
export 'src/packs/data_pack.dart';
export 'src/pids/pid_table.dart';
export 'src/serial/demo_serial_link.dart';
export 'src/serial/serial_link.dart';
export 'src/session/drive_session.dart';
export 'src/transport.dart';
export 'src/uds/module_scan.dart';
export 'src/uds/service_function.dart';
export 'src/vehicle/vin.dart';
export 'package:logging/logging.dart' show Level, Logger, LogRecord;
