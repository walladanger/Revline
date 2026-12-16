import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:obd_core/obd_core.dart';

import '../services/simulator_server.dart';

/// App-facing owner of the synthetic Vehicle Simulator core and its opt-in LAN
/// TCP endpoint. The repository lives above the shell so an active session
/// survives navigation, while explicit stop/shutdown tears down the server,
/// transport and any running handshake safely.
class SimulatorRepository extends ChangeNotifier {
  SimulatorRepository({VehicleSimulator? simulator}) : simulator = simulator ?? VehicleSimulator() {
    _changesSub = this.simulator.changes.listen((_) {
      if (!_disposed) notifyListeners();
    });
    _server = SimulatorTcpServer(
      onCommand: (command, source) => this.simulator.handleCommand(command, source: source),
      onChanged: () {
        if (!_disposed) notifyListeners();
      },
    );
  }

  final VehicleSimulator simulator;
  late final SimulatorTcpServer _server;
  StreamSubscription<void>? _changesSub;

  String serverBind = '127.0.0.1';
  int serverPort = 35000;
  bool allowMultipleClients = false;
  String? serverError;
  bool _disposed = false;
  bool _shutdownDone = false;

  SimVehicleProfile get profile => simulator.profile;
  List<SimVehicleProfile> get profileList => simulator.profileList;
  Set<int> get supportedPids => simulator.supportedPids;
  List<SimFault> get faults => List.unmodifiable(simulator.faults);
  List<SimTraceEntry> get traffic => List.unmodifiable(simulator.traffic);
  List<SimStageLogEntry> get stageLog => List.unmodifiable(simulator.stageLog);
  List<SimSessionHistoryEntry> get history => List.unmodifiable(simulator.history);
  Map<String, String> get adapterState => simulator.adapterState;
  HandshakeAttemptSnapshot? get lastSnapshot => simulator.lastConnectionSnapshot;
  SimScenarioRun? get lastRun => simulator.lastScenarioRun;
  bool get ignitionOn => simulator.ignitionOn;
  double get batteryVoltage => simulator.batteryVoltage;
  int get seed => simulator.seed;
  bool get sessionActive => simulator.sessionActive;
  bool get connectionRunning => simulator.connectionRunning;
  bool get hasActiveWork => simulator.sessionActive || simulator.connectionRunning || serverRunning;

  bool get serverRunning => _server.running;
  String get currentBind => serverRunning ? _server.bindAddress : serverBind;
  int get currentPort => serverRunning ? _server.port : serverPort;
  bool get effectiveAllowMultiple => serverRunning ? _server.allowMultipleConnections : allowMultipleClients;
  List<SimulatorClientSession> get clients => _server.sessions;
  int get rejectedClients => _server.rejectedClients;
  bool get lanExposureWarning => simLanExposureWarning(currentBind);
  String? get bindProblem => validateSimBindAddress(serverBind);

  void startSession() {
    simulator.startSession();
  }

  Future<void> stopSession({bool emergency = false}) async {
    serverError = null;
    await _server.stop();
    await simulator.stopSession(summary: emergency ? 'Emergency stop — simulator halted' : 'Session stopped by operator');
    notifyListeners();
  }

  /// Called by app exit and tests: stops TCP clients, cancels handshakes and
  /// releases the core change stream.
  Future<void> shutdown() async {
    if (_shutdownDone) return;
    _shutdownDone = true;
    serverError = null;
    try {
      await _server.stop();
    } catch (_) {}
    try {
      await simulator.cancelConnectionTest();
      if (simulator.sessionActive) {
        await simulator.stopSession(summary: 'Application exit — simulator shut down');
      }
    } catch (_) {}
    await _changesSub?.cancel();
    _changesSub = null;
    _disposed = true;
    await simulator.dispose();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }

  Future<bool> startServer({String? bindAddress, int? port, bool? allowMultiple}) async {
    serverError = null;
    if (bindAddress != null) serverBind = bindAddress.trim().isEmpty ? '127.0.0.1' : bindAddress.trim();
    if (port != null) serverPort = port;
    if (allowMultiple != null) allowMultipleClients = allowMultiple;
    serverPort = serverPort.clamp(0, 65535);
    if (bindProblem != null) {
      serverError = bindProblem;
      notifyListeners();
      return false;
    }
    try {
      await _server.start(
        bindAddress: serverBind,
        port: serverPort,
        allowMultipleConnections: allowMultipleClients,
      );
      serverBind = _server.bindAddress;
      serverPort = _server.port;
      if (!simulator.sessionActive) simulator.startSession();
      serverError = null;
      notifyListeners();
      return true;
    } on ArgumentError catch (e) {
      serverError = '${e.message}';
    } catch (e) {
      serverError = 'Could not start simulator server: $e';
    }
    notifyListeners();
    return false;
  }

  Future<void> stopServer() async {
    serverError = null;
    await _server.stop();
    notifyListeners();
  }

  void setServerConfig({String? bindAddress, int? port, bool? allowMultiple}) {
    if (serverRunning) return;
    if (bindAddress != null) serverBind = bindAddress.trim().isEmpty ? '127.0.0.1' : bindAddress.trim();
    if (port != null) serverPort = port.clamp(0, 65535);
    if (allowMultiple != null) allowMultipleClients = allowMultiple;
    serverError = null;
    notifyListeners();
  }

  Future<HandshakeAttemptSnapshot?> runConnectionTest({bool reconnect = false}) async {
    if (!simulator.sessionActive) simulator.startSession();
    return simulator.runConnectionTest(reconnect: reconnect);
  }

  Future<void> cancelConnectionTest() => simulator.cancelConnectionTest();

  String sendConsole(String command) => simulator.sendConsole(command);

  void setSeed(int value) => simulator.reseed(value);
  void setProfile(int index) => simulator.setProfile(index);
  void addSyntheticProfile(String name) => simulator.addSyntheticProfile(name);
  void removeSelectedProfile() => simulator.removeSelectedProfile();
  void updateProfile({String? name, String? description, String? vin, String? calId, String? ecuName}) =>
      simulator.updateProfile(name: name, description: description, vin: vin, calId: calId, ecuName: ecuName);
  void setIgnition(bool on) => simulator.setIgnition(on);
  void setBatteryVoltage(double volts) => simulator.setBatteryVoltage(volts);
  void setSensor(int pid, double value) => simulator.setSensor(pid, value);
  void removeSensor(int pid) => simulator.removeSensor(pid);
  void setModuleEnabled(String id, bool enabled) => simulator.setModuleEnabled(id, enabled);
  void updateModule(String id, {String? name, String? requestId, String? responseId, Iterable<int>? supportedPids}) =>
      simulator.updateModule(id,
          name: name, requestId: requestId, responseId: responseId, supportedPids: supportedPids);
  void addModule({String? id, String name = 'New synthetic module', String requestId = '7E2', String responseId = '7EA'}) =>
      simulator.addModule(id: id, name: name, requestId: requestId, responseId: responseId);
  void removeModule(String id) => simulator.removeModule(id);
  void setDtcs({Iterable<String>? stored, Iterable<String>? pending, Iterable<String>? permanent}) =>
      simulator.setDtcs(stored: stored, pending: pending, permanent: permanent);
  void setFreezeFrameValue(int pid, double value) => simulator.setFreezeFrameValue(pid, value);
  void removeFreezeFrameValue(int pid) => simulator.removeFreezeFrameValue(pid);
  void addFault(SimFault fault) => simulator.addFault(fault);
  void updateFault(SimFault fault) => simulator.updateFault(fault);
  void removeFault(String id) => simulator.removeFault(id);
  void clearFaults() => simulator.clearFaults();
  void clearTrace() => simulator.clearTrace();
  void clearHistory() => simulator.clearHistory();

  String exportScenarioJson() => simulator.exportScenario().toPrettyJson();

  String importScenarioJson(String source) {
    final scenario = simulator.importScenarioJson(source);
    return scenario.name;
  }

  SimScenarioRun runScenario([SimScenario? scenario]) => simulator.runScenario(scenario);

  String exportResultsJson() {
    final run = simulator.lastScenarioRun;
    if (run != null) return run.toPrettyJson();
    return '{\n  "synthetic": true,\n  "hardwareVerified": false,\n  "results": []\n}';
  }

  String connectionDiagnostics() =>
      simulator.lastConnectionSnapshot?.formatDiagnosticsReport() ?? 'No simulated connection attempt yet.';

  Future<void> resetSimulator() async {
    await _server.stop();
    simulator.resetSimulator();
    serverError = null;
    notifyListeners();
  }
}
