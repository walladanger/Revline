Never _unsupported() => throw UnsupportedError('Data packs need the mobile or desktop app');

bool get packsSupported => false;
Future<String> packsDir() async => _unsupported();
Future<List<String>> listPackFiles([String? dir]) async => const [];
Future<List<int>> readFileBytes(String path) async => _unsupported();
Future<void> writeFileBytes(String path, List<int> bytes) async => _unsupported();
Future<void> deleteFile(String path) async => _unsupported();
Future<List<int>> httpGetBytes(Uri url, {void Function(int got, int? total)? onProgress}) async => _unsupported();
String gunzipToString(List<int> bytes) => _unsupported();
String sha256Hex(List<int> bytes) => _unsupported();
