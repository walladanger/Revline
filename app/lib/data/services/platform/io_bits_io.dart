import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:obd_core/obd_core.dart';
import 'package:path_provider/path_provider.dart';

import 'io_api.dart';

const bool platformHasIo = true;

// ───────────── Wi-Fi ELM327 (TCP, usually 192.168.0.10:35000) ─────────────

class WifiObdTransport implements ObdTransport {
  WifiObdTransport(this.host, this.port);
  final String host;
  final int port;
  Socket? _s;
  final _in = StreamController<Uint8List>.broadcast();
  final _done = Completer<void>();
  bool _connected = false;

  @override
  TransportKind get kind => TransportKind.wifi;
  @override
  String get name => 'Wi-Fi $host:$port';
  @override
  Stream<Uint8List> get incoming => _in.stream;
  @override
  bool get isConnected => _connected;
  @override
  Future<void> get done => _done.future;

  @override
  Future<void> connect() async {
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 6));
    s.setOption(SocketOption.tcpNoDelay, true);
    _s = s;
    _connected = true;
    s.listen(_in.add, onDone: _closed, onError: (Object _) => _closed(), cancelOnError: true);
  }

  void _closed() {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> write(Uint8List data) async {
    final s = _s;
    if (s == null) throw StateError('not connected');
    s.add(data);
    await s.flush();
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    try {
      await _s?.close();
    } catch (_) {}
    _s?.destroy();
    if (!_done.isCompleted) _done.complete();
  }
}

ObdTransport createWifiTransport(String host, int port) => WifiObdTransport(host, port);

// ───────────── Link: desktop host ─────────────

class _IoLinkHost implements LinkHost {
  HttpServer? _server;
  final _clients = <WebSocket>{};
  final _msgs = StreamController<LinkMessage>.broadcast();
  final _changes = StreamController<void>.broadcast();
  @override
  final String code = (100000 + math.Random.secure().nextInt(900000)).toString();
  @override
  List<String> addresses = const [];
  @override
  int port = 35100;

  @override
  bool get running => _server != null;
  @override
  int get clientCount => _clients.length;
  @override
  Stream<LinkMessage> get messages => _msgs.stream;
  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> start() async {
    if (_server != null) return;
    HttpServer? s;
    for (var p = 35100; p < 35110 && s == null; p++) {
      try {
        s = await HttpServer.bind(InternetAddress.anyIPv4, p);
        port = p;
      } catch (_) {}
    }
    if (s == null) throw StateError('No free port in 35100-35109');
    _server = s;
    final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    addresses = [
      for (final i in ifs)
        for (final a in i.addresses)
          if (!a.isLoopback && !a.address.startsWith('169.254')) a.address,
    ];
    s.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.text
          ..write('Revline link host. Open Revline on your phone → Link.');
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      var authed = false;
      ws.listen((raw) {
        Map<String, dynamic> m;
        try {
          m = jsonDecode(raw as String) as Map<String, dynamic>;
        } catch (_) {
          return;
        }
        if (!authed) {
          if (m['t'] == 'hello' && m['code'] == code) {
            authed = true;
            _clients.add(ws);
            ws.add(jsonEncode({'t': 'welcome', 'host': Platform.localHostname}));
            _changes.add(null);
          } else {
            ws.add(jsonEncode({'t': 'denied'}));
            ws.close();
            return;
          }
        }
        _msgs.add(LinkMessage(m));
      }, onDone: () {
        _clients.remove(ws);
        _changes.add(null);
      });
    });
    _changes.add(null);
  }

  @override
  Future<void> stop() async {
    for (final c in _clients.toList()) {
      await c.close();
    }
    _clients.clear();
    await _server?.close(force: true);
    _server = null;
    _changes.add(null);
  }
}

LinkHost createLinkHost() => _IoLinkHost();

// ───────────── Link: phone client ─────────────

class _IoLinkClient implements LinkClient {
  WebSocket? _ws;
  final _closed = StreamController<void>.broadcast();
  @override
  String hostName = '';

  @override
  bool get connected => _ws != null && _ws!.readyState == WebSocket.open;
  @override
  Stream<void> get closed => _closed.stream;

  @override
  Future<void> connect(String host, int port, String code, {required String deviceName}) async {
    final ws = await WebSocket.connect('ws://$host:$port/').timeout(const Duration(seconds: 6));
    final first = Completer<Map<String, dynamic>>();
    ws.listen((raw) {
      final m = jsonDecode(raw as String) as Map<String, dynamic>;
      if (!first.isCompleted) first.complete(m);
    }, onDone: () {
      _ws = null;
      _closed.add(null);
      if (!first.isCompleted) first.completeError(StateError('closed'));
    });
    ws.add(jsonEncode({'t': 'hello', 'code': code, 'name': deviceName}));
    final reply = await first.future.timeout(const Duration(seconds: 5));
    if (reply['t'] != 'welcome') {
      await ws.close();
      throw StateError('Pairing code rejected');
    }
    hostName = (reply['host'] as String?) ?? host;
    _ws = ws;
  }

  @override
  void send(Map<String, Object?> m) {
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) ws.add(jsonEncode(m));
  }

  @override
  Future<void> close() async {
    await _ws?.close();
    _ws = null;
  }
}

LinkClient createLinkClient() => _IoLinkClient();

// ───────────── CSV log files ─────────────

class _IoLogSink implements LogSink {
  IOSink? _sink;
  String? _path;
  int _rows = 0;

  @override
  int get rows => _rows;

  @override
  Future<String> open(String fileName, List<String> header) async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}Revline${Platform.pathSeparator}logs');
    await dir.create(recursive: true);
    final f = File('${dir.path}${Platform.pathSeparator}$fileName');
    _sink = f.openWrite();
    _path = f.path;
    _sink!.writeln(header.map(_esc).join(','));
    return f.path;
  }

  @override
  void row(List<String> cells) {
    _sink?.writeln(cells.map(_esc).join(','));
    _rows++;
    if (_rows % 50 == 0) _sink?.flush();
  }

  @override
  Future<String?> close() async {
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    return _path;
  }

  static String _esc(String s) => s.contains(',') || s.contains('"') ? '"${s.replaceAll('"', '""')}"' : s;
}

LogSink createLogSink() => _IoLogSink();
