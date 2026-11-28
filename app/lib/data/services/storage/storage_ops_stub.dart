import 'storage_ops.dart';

StorageOps createStorageOps() => _NoStorageOps();

/// Web preview: no folder, every operation does nothing.
class _NoStorageOps implements StorageOps {
  @override
  Future<bool> writable(
    String dir, {
    Duration timeout = const Duration(seconds: 3),
  }) async => false;

  @override
  Future<void> move(String from, String to) async {}

  @override
  Future<void> copy(String from, String to) async {}

  @override
  Future<void> delete(String path) async {}

  @override
  Future<List<String>> files(String dir) async => const [];

  @override
  Future<(int bytes, int files)> usage(String dir) async => (0, 0);

  @override
  Future<void> ensureDir(String dir) async {}

  @override
  Future<bool> dirExists(String dir) async => false;

  @override
  Future<int?> length(String path) async => null;

  @override
  Future<void> removeIfEmpty(String dir) async {}
}
