import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart';

bool get packsSupported => true;

/// `<app support>/packs` — private to Revline, survives app updates, never in the APK.
Future<String> packsDir() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory('${base.path}${Platform.pathSeparator}packs');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

/// `.pack` files in [dir] (default [packsDir]), sorted.
Future<List<String>> listPackFiles([String? dir]) async {
  final d = Directory(dir ?? await packsDir());
  if (!d.existsSync()) return const [];
  return [
    for (final f in d.listSync())
      if (f is File && f.path.endsWith('.pack')) f.path,
  ]..sort();
}

Future<List<int>> readFileBytes(String path) => File(path).readAsBytes();

/// Write via a temp file + rename so a failed download never leaves half a pack.
Future<void> writeFileBytes(String path, List<int> bytes) async {
  final tmp = File('$path.part');
  await tmp.writeAsBytes(bytes, flush: true);
  final dest = File(path);
  if (dest.existsSync()) dest.deleteSync();
  await tmp.rename(path);
}

Future<void> deleteFile(String path) async {
  final f = File(path);
  if (f.existsSync()) await f.delete();
}

/// Plain HTTP(S) GET with progress. Works with a LAN server (desktop, NAS) or any
/// static host. Follows redirects; 30 s connect timeout, 10 min transfer cap.
Future<List<int>> httpGetBytes(Uri url, {void Function(int got, int? total)? onProgress}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final req = await client.getUrl(url);
    req.headers.set(HttpHeaders.userAgentHeader, 'Revline');
    final res = await req.close().timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode} for $url', uri: url);
    }
    final total = res.contentLength >= 0 ? res.contentLength : null;
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(const Duration(minutes: 10))) {
      out.add(chunk);
      onProgress?.call(out.length, total);
    }
    return out.takeBytes();
  } finally {
    client.close(force: true);
  }
}

String gunzipToString(List<int> bytes) => utf8.decode(gzip.decode(bytes));

String sha256Hex(List<int> bytes) => crypto.sha256.convert(bytes).toString();
