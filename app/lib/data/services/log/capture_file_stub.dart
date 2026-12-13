import 'capture_file.dart';

Future<void> writeCaptureFile(String path, String text) async =>
    throw UnsupportedError('Scan capture needs a device build');

Future<List<CaptureFile>> listCaptureFiles(String dir, {String prefix = 'tp20-scan-', String suffix = '.log'}) async =>
    const [];

Future<void> deleteCaptureFile(String path) async {}
