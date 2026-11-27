import 'log_store.dart';

/// Web preview: no files. The debug log lives in the live ring only.
LogStore createLogStore() => _MemoryLogStore();

String get logPathSeparator => '/';

/// No isolates on the web.
void listenIsolateErrors(void Function(Object error, StackTrace? st) onError) {}

class _MemoryLogStore implements LogStore {
  @override
  Future<void> open(String path) async {}

  @override
  int get length => 0;

  @override
  void append(String text) {}

  @override
  Future<void> close() async {}

  @override
  Future<List<(String, int, DateTime)>> list(String dir) async => const [];

  @override
  Future<String> tail(String path, int bytes) async => '';

  @override
  Future<void> delete(String path) async {}

  @override
  Future<void> move(String from, String to) async {}
}
