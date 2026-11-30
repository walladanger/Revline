import 'dart:async';

import 'package:obd_core/obd_core.dart';

import 'io_api.dart';

/// Web build: no raw sockets or files. Demo + BLE (Web Bluetooth) still work.
const bool platformHasIo = false;

ObdTransport createWifiTransport(String host, int port) =>
    throw UnsupportedError('Wi-Fi adapters need the installed app (browsers cannot open raw sockets).');

Future<List<FoundWifiAdapter>> findWifiAdapters({
  Duration connectTimeout = const Duration(milliseconds: 900),
  Duration answerTimeout = const Duration(milliseconds: 1500),
  List<(String, int)>? candidates,
}) async =>
    const [];

List<(String, int)> wifiCandidates({String? gateway, List<String> localAddresses = const []}) => const [];

LinkHost createLinkHost() => throw UnsupportedError('Link host needs the desktop app.');
LinkClient createLinkClient() => throw UnsupportedError('Link needs the installed app.');

class _MemLogSink implements LogSink {
  final lines = <String>[];
  @override
  int get rows => lines.length - 1;
  @override
  Future<String> open(String fileName, List<String> header, {String? dir}) async {
    lines
      ..clear()
      ..add(header.join(','));
    return '(memory) $fileName';
  }

  @override
  void row(List<String> cells) => lines.add(cells.join(','));
  @override
  Future<String?> close() async => null;
}

LogSink createLogSink() => _MemLogSink();

/// No home folder in the browser preview.
(String?, String?) homeAndUser() => (null, null);
