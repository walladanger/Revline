import 'package:obd_core/obd_core.dart';

import 'simulator_server_models.dart';

export 'simulator_server_models.dart';

/// Web/stub fallback: the LAN TCP endpoint is only available in the installed app.
class SimulatorTcpServer {
  SimulatorTcpServer({required this.onCommand, required this.onChanged});

  final SimCommandResult Function(String command, String source) onCommand;
  final void Function() onChanged;

  bool get running => false;
  String get bindAddress => '127.0.0.1';
  int get port => 0;
  bool get allowMultipleConnections => false;
  List<SimulatorClientSession> get sessions => const [];
  int get rejectedClients => 0;

  Future<void> start({
    String bindAddress = '127.0.0.1',
    int port = 35000,
    bool allowMultipleConnections = false,
  }) async {
    throw UnsupportedError('The LAN TCP simulator endpoint needs the installed desktop app.');
  }

  Future<void> stop() async {}
}
