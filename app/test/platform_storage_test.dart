import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:revline/data/services/storage/platform_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];

  void mock(
    Map<String, Object?> info, {
    Object? free,
    bool granted = false,
    bool requestResult = true,
  }) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformStorage.channel, (c) async {
          calls.add(c.method);
          switch (c.method) {
            case 'info':
              return info;
            case 'checkWritePermission':
              return granted;
            case 'requestWritePermission':
              return requestResult;
            case 'free':
              return free;
            case 'machine':
              return 'iPhone15,2';
          }
          return null;
        });
  }

  Map<String, Object?> pixel({
    int sdk = 34,
    String? appExternal = '/a/files',
  }) => {
    'sdk': sdk,
    'manufacturer': 'Google',
    'model': 'Pixel 7',
    'documents': '/storage/emulated/0/Documents',
    'download': '/storage/emulated/0/Download',
    'appExternal': appExternal,
    'sdCards': [
      '/storage/1234-5678/Android/data/x/files',
      '/storage/ABCD-0001/Android/data/x/files',
    ],
  };

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlatformStorage.channel, null);
  });

  test('info map parses, with a null appExternal and two SD cards', () async {
    mock(pixel(appExternal: null));
    final i = (await PlatformStorage().androidInfo())!;
    expect(i.sdk, 34);
    expect(i.manufacturer, 'Google');
    expect(i.model, 'Pixel 7');
    expect(i.documents, '/storage/emulated/0/Documents');
    expect(i.download, '/storage/emulated/0/Download');
    expect(i.appExternal, isNull);
    expect(i.sdCards, hasLength(2));
  });

  test('parseDfAvailableKb reads the Available column', () {
    expect(
      parseDfAvailableKb(
        'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda1 100 40 52341 44% /\n',
      ),
      52341,
    );
    expect(parseDfAvailableKb('garbage'), isNull);
  });

  test('deviceDescription on Android uses the mocked values', () async {
    mock(pixel());
    expect(
      await PlatformStorage().deviceDescription(),
      'Google Pixel 7, Android SDK 34',
    );
  });

  test(
    'deviceDescription on iOS uses machine and the OS version',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      mock(pixel());
      expect(
        await PlatformStorage().deviceDescription(),
        matches(r'^iPhone15,2, iOS \d+(\.\d+)*$'),
      );
    },
    skip: Platform.isLinux || Platform.isWindows || Platform.isMacOS
        ? false
        : 'host only',
  );

  test('deviceDescription on desktop is "<OS> <version> (<arch>)"', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(
      await PlatformStorage().deviceDescription(),
      matches(r'^Linux \d+(\.\d+)? \((x86_64|arm64|x86|arm)\)$'),
    );
  }, skip: Platform.isLinux ? false : 'Linux host only');

  test('ensureWritePermission on API 30+ is true without asking', () async {
    for (final sdk in [30, 34]) {
      mock(pixel(sdk: sdk));
      expect(await PlatformStorage().ensureWritePermission(), isTrue);
      expect(calls, ['info']);
    }
    mock(pixel(sdk: 34));
    expect(await PlatformStorage().ensureWritePermission(), isTrue);
    expect(calls, ['info']);
  });

  test('ensureWritePermission on API 29 asks, and honours a refusal', () async {
    mock(pixel(sdk: 29), granted: false, requestResult: false);
    expect(await PlatformStorage().ensureWritePermission(), isFalse);
    expect(calls, ['info', 'checkWritePermission', 'requestWritePermission']);
    mock(pixel(sdk: 29), granted: true);
    expect(await PlatformStorage().ensureWritePermission(), isTrue);
    expect(calls, ['info', 'checkWritePermission']);
  });

  test('freeBytes on Android goes through the channel', () async {
    mock(pixel(), free: 123456789);
    expect(await freeBytes('/storage/emulated/0/Documents/Revline'), 123456789);
  });

  test('freeBytes on Linux reports a positive number for a temp dir', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final d = Directory.systemTemp.createTempSync('free_');
    addTearDown(() => d.deleteSync(recursive: true));
    expect(await freeBytes('${d.path}/not/yet/created'), greaterThan(0));
  }, skip: Platform.isLinux ? false : 'Linux host only');
}
