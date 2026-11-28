/// Platform-neutral interfaces for things that need dart:io
/// (sockets, servers, files). Implemented in io_bits_io.dart; the web build
/// (used for the browser preview) gets the stubs in io_bits_stub.dart.
library;

class LinkMessage {
  LinkMessage(this.data);
  final Map<String, dynamic> data;
  String get type => data['t'] as String? ?? '';
}

abstract class LinkHost {
  String get code;
  List<String> get addresses;
  int get port;
  bool get running;
  int get clientCount;
  Stream<LinkMessage> get messages;
  Stream<void> get changes;
  Future<void> start();
  Future<void> stop();
}

abstract class LinkClient {
  bool get connected;
  String get hostName;
  Stream<void> get closed;
  Future<void> connect(String host, int port, String code, {required String deviceName});
  void send(Map<String, Object?> m);
  Future<void> close();
}

abstract class LogSink {
  int get rows;

  /// Opens `<dir>/<fileName>`; with [dir] null, `<Documents>/Revline/logs`.
  Future<String> open(String fileName, List<String> header, {String? dir});
  void row(List<String> cells);
  Future<String?> close();
}

/// A Wi-Fi adapter that answered the finder.
class FoundWifiAdapter {
  FoundWifiAdapter(this.host, this.port, this.reply);
  final String host;
  final int port;

  /// Its answer to ATI, e.g. "ELM327 v1.5".
  final String reply;
}
