import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/platform/io_bits.dart';

/// Phone ↔ desktop link over the LAN. Desktop hosts; phone streams frames.
class LinkRepository extends ChangeNotifier {
  LinkHost? _host;
  LinkClient? _client;
  StreamSubscription<LinkMessage>? _msgSub;
  StreamSubscription<void>? _chgSub;

  String? error;

  // Host side
  bool get hosting => _host?.running ?? false;
  String get code => _host?.code ?? '';
  List<String> get addresses => _host?.addresses ?? const [];
  int get port => _host?.port ?? 35100;
  int get clients => _host?.clientCount ?? 0;
  final remoteValues = <int, double>{};
  double? remoteVoltage;
  double remoteHz = 0;
  String remoteName = '';
  DateTime? remoteAt;

  String get qrPayload => 'revline://link?h=${addresses.isEmpty ? '' : addresses.first}&p=$port&k=$code';

  Future<void> startHosting() async {
    error = null;
    try {
      _host ??= createLinkHost();
      await _host!.start();
      _chgSub ??= _host!.changes.listen((_) => notifyListeners());
      _msgSub ??= _host!.messages.listen(_onMessage);
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
  }

  void _onMessage(LinkMessage m) {
    switch (m.type) {
      case 'hello':
        remoteName = (m.data['name'] as String?) ?? 'Phone';
      case 'frame':
        final v = (m.data['v'] as Map?) ?? const {};
        v.forEach((k, val) {
          final id = int.tryParse('$k', radix: 16);
          if (id != null && val is num) remoteValues[id] = val.toDouble();
        });
        remoteVoltage = (m.data['volt'] as num?)?.toDouble();
        remoteHz = (m.data['hz'] as num?)?.toDouble() ?? 0;
        remoteAt = DateTime.now();
    }
    notifyListeners();
  }

  Future<void> stopHosting() async {
    await _host?.stop();
    remoteValues.clear();
    notifyListeners();
  }

  // Phone side
  bool get linked => _client?.connected ?? false;
  String get linkedTo => _client?.hostName ?? '';

  Future<bool> connectTo(String host, int port, String code, {required String deviceName}) async {
    error = null;
    try {
      _client = createLinkClient();
      await _client!.connect(host, port, code, deviceName: deviceName);
      _client!.closed.listen((_) => notifyListeners());
      notifyListeners();
      return true;
    } catch (e) {
      error = 'Could not link: ${'$e'.replaceFirst('Bad state: ', '')}';
      _client = null;
      notifyListeners();
      return false;
    }
  }

  /// Parse "revline://link?h=1.2.3.4&p=35100&k=123456".
  static (String, int, String)? parseQr(String raw) {
    final u = Uri.tryParse(raw.trim());
    if (u == null || u.scheme != 'revline') return null;
    final h = u.queryParameters['h'], k = u.queryParameters['k'];
    final p = int.tryParse(u.queryParameters['p'] ?? '');
    if (h == null || h.isEmpty || k == null || p == null) return null;
    return (h, p, k);
  }

  void sendFrame(Map<String, Object?> frame) => _client?.send(frame);

  Future<void> unlink() async {
    await _client?.close();
    _client = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _msgSub?.cancel();
    _chgSub?.cancel();
    _host?.stop();
    _client?.close();
    super.dispose();
  }
}
