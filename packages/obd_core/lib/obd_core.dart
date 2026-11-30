/// Transport-agnostic OBD-II core (ELM327 text + binary-framed dongles),
/// shared by the mobile and desktop apps.
library;

export 'src/care/service_schedule.dart';
export 'src/computed/alarms.dart';
export 'src/computed/trip_computer.dart';
export 'src/demo/demo_elm.dart';
export 'src/dongle/data_object.dart';
export 'src/dongle/dongle_client.dart';
export 'src/dongle/dongle_session.dart';
export 'src/dongle/framing.dart';
export 'src/dongle/pack_loader.dart';
export 'src/dongle/vag_uds.dart';
export 'src/dtc.dart';
export 'src/elm/adapter_test.dart';
export 'src/elm/elm_response.dart';
export 'src/elm/elm_session.dart';
export 'src/elm/protocols.dart';
export 'src/obd_client.dart';
export 'src/packs/data_pack.dart';
export 'src/packs/pack_screen.dart';
export 'src/pids/pid_table.dart';
export 'src/transport.dart';
export 'src/uds/module_scan.dart';
export 'src/vehicle/vin.dart';
