import 'dart:async';
import 'dart:io';

import 'package:obd_core/obd_core.dart';

import 'simulator_server_models.dart';

export 'simulator_server_models.dart';

/// Opt-in LAN TCP ELM endpoint for the synthetic simulator. Loopback-only by
/// default; non-loopback private LAN binds must be explicitly warned. It never
/// forwards to a physical vehicle and rejects public/WAN/all-interface binds.
class SimulatorTcpServer {
  SimulatorTcpServer({required this.onCommand, required this.onChanged});

  final SimCommandResult Function(String command, String source) onCommand;
  final void Function() onChanged;

  ServerSocket? _socket;
  bool _running = false;
  String _bindAddress = '127.0.0.1';
  int _port = 35000;
  bool _allowMultiple = false;
  int _nextId = 0;
  int _rejected = 0;
  final _active = <int, _Client>{};
  final _history = <SimulatorClientSession>[];

  bool get running => _running;
  String get bindAddress => _bindAddress;
  int get port => _port;
  bool get allowMultipleConnections => _allowMultiple;
  List<SimulatorClientSession> get sessions => List.unmodifiable(_history);
  int get rejectedClients => _rejected;

  Future<void> start({
    String bindAddress = '127.0.0.1',
    int port = 35000,
    bool allowMultipleConnections = false,
  }) async {
    if (_running) await stop();
    final trimmed = bindAddress.trim();
    final problem = validateSimBindAddress(trimmed);
    if (problem != null) throw ArgumentError(problem);
    if (port < 0 || port > 65535) throw ArgumentError('Port must be 0–65535.');
    final socket = await ServerSocket.bind(trimmed, port, shared: false);
    _socket = socket;
    _bindAddress = trimmed;
    _port = socket.port;
    _allowMultiple = allowMultipleConnections;
    _running = true;
    socket.listen(_onConnection, onError: (Object _) {
      onChanged();
    });
    onChanged();
  }

  void _onConnection(Socket socket) {
    final maxClients = _allowMultiple ? 64 : 1;
    if (_active.length >= maxClients) {
      _rejected++;
      try {
        socket.write('SIMULATOR BUSY — one client at a time\r\n>');
        socket.flush().whenComplete(socket.destroy);
      } catch (_) {
        socket.destroy();
      }
      onChanged();
      return;
    }
    final id = ++_nextId;
    final session = SimulatorClientSession(
      id: id,
      remoteAddress: '${socket.remoteAddress.address}:${socket.remotePort}',
      connectedAt: DateTime.now(),
    );
    _history.add(session);
    final client = _Client(session, socket);
    _active[id] = client;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    socket.listen(
      (bytes) => _onData(client, bytes),
      onDone: () => _close(client),
      onError: (Object _) => _close(client),
      cancelOnError: true,
    );
    onChanged();
  }

  void _onData(_Client client, List<int> bytes) {
    if (!client.session.active) return;
    for (final byte in bytes) {
      if (byte == 0x0D || byte == 0x0A) {
        final cmd = client.line.toString();
        client.line.clear();
        client.chain = client.chain.then((_) => _handleLine(client, cmd));
      } else {
        client.line.writeCharCode(byte);
      }
    }
  }

  Future<void> _handleLine(_Client client, String cmd) async {
    if (!client.session.active) return;
    final trimmed = cmd.trim();
    if (trimmed.isEmpty) {
      try {
        client.socket.write('\r>');
      } catch (_) {
        _close(client);
      }
      return;
    }
    client.session
      ..commands += 1
      ..lastCommand = trimmed;
    final result = onCommand(trimmed, 'tcp');
    if (!client.session.active) return;
    if (result.disconnect) {
      _close(client, destroy: true);
      return;
    }
    if (result.reply != null) {
      try {
        client.socket.write('${result.reply}\r>');
        await client.socket.flush();
      } catch (_) {
        _close(client);
      }
    }
    onChanged();
  }

  void _close(_Client client, {bool destroy = false}) {
    if (!client.session.active) return;
    client.session
      ..active = false
      ..disconnectedAt = DateTime.now();
    _active.remove(client.session.id);
    if (destroy) client.socket.destroy();
    try {
      client.socket.close();
    } catch (_) {}
    onChanged();
  }

  Future<void> stop() async {
    if (!_running && _active.isEmpty) return;
    _running = false;
    final socket = _socket;
    _socket = null;
    try {
      await socket?.close();
    } catch (_) {}
    for (final client in _active.values.toList()) {
      _close(client, destroy: true);
    }
    _active.clear();
    onChanged();
  }
}

class _Client {
  _Client(this.session, this.socket);
  final SimulatorClientSession session;
  final Socket socket;
  final line = StringBuffer();
  Future<void> chain = Future.value();
}
