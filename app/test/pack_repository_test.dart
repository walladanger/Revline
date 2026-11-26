import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obd_core/obd_core.dart';
import 'package:revline/data/repositories/pack_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<int> packBytes(String version) => gzip.encode(utf8.encode(jsonEncode({
      'meta': {
        'format': 'revline-pack',
        'schema': 1,
        'id': 'vag',
        'make': 'VAG',
        'title': 'Volkswagen Group',
        'version': version,
        'wmi': ['WVW'],
        'counts': {'dtc': 1},
      },
      'dtc': [
        ['P0171', 'Fuel Trim,Bank1:System Too Lean'],
      ],
      'obd_dtc': [
        ['P0420', 'Catalyst System Efficiency Below Threshold (Bank 1)'],
      ],
      'models': [
        ['AN', 'CC (USA/CAN)', 2012],
      ],
    })));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // flutter_test fakes HTTP by default; we want a real local server.
  late Directory tmp;
  late HttpServer server;
  var served = packBytes('2026.11.25');
  var advertisedSha = '';
  var version = '2026.11.25';

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('revline_packs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      if (req.uri.path.endsWith('index.json')) {
        req.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'format': 'revline-pack-index',
            'schema': 1,
            'name': 'Test garage',
            'packs': [
              {'id': 'vag', 'make': 'VAG', 'title': 'Volkswagen Group', 'version': version, 'wmi': ['WVW'],
               'url': 'revline-vag.pack', 'size': served.length, 'sha256': advertisedSha},
            ],
          }));
      } else if (req.uri.path.endsWith('revline-vag.pack')) {
        req.response.add(served);
      } else if (req.uri.path.endsWith('share.html')) {
        req.response
          ..headers.contentType = ContentType.html
          ..write('<!doctype html><title>Sign in</title>');
      } else {
        req.response.statusCode = 404;
      }
      req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
    dtcTextLookups.clear();
  });

  test('source → download → verify → install → VIN match → update → remove', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    advertisedSha = sha256.convert(served).toString();

    final repo = PackRepository(prefs);
    await repo.init();
    expect(repo.installed, isEmpty);

    // Bare host:port is normalised to http://…/index.json.
    final src = await repo.addSource('127.0.0.1:${server.port}');
    expect(src.name, 'Test garage');
    expect(prefs.getStringList('packSources'), [src.url]);

    // Connected car is a VW: the source's pack is suggested.
    repo.setVin('WVWBN7AN7EE512345');
    expect(repo.suggestion?.$2.id, 'vag');

    final seen = <double?>[];
    repo.addListener(() => seen.add(repo.progress['vag']));
    final meta = await repo.download(src, src.packs.single);
    expect(meta.version, '2026.11.25');
    expect(repo.installed['vag'], isNotNull);
    expect(File(repo.installed['vag']!.path).existsSync(), isTrue);
    expect(repo.suggestion, isNull);
    expect(repo.activeMatchesVin, isTrue);
    expect(repo.active!.data.modelsForVin('WVWBN7AN7EE512345'), ['CC (USA/CAN) (2012 >)']);
    expect(describeDtc('P0171'), 'Fuel Trim,Bank1:System Too Lean');
    expect(describeDtc('P0420'), contains('Catalyst System Efficiency'));

    // Survives a restart (loaded from disk).
    final again = PackRepository(prefs);
    await again.init();
    expect(again.installed['vag']!.meta.version, '2026.11.25');
    expect(again.sources.single.packs.single.id, 'vag');

    // Tampered download is rejected and the installed pack is untouched.
    served = packBytes('2026.12.01');
    version = '2026.12.01';
    await again.refreshSources();
    expect(again.updateFor('vag')?.version, '2026.12.01');
    await expectLater(again.download(again.sources.single, again.updateFor('vag')!), throwsA(isA<PackFormatException>()));
    expect(again.installed['vag']!.meta.version, '2026.11.25');

    // Correct checksum → update installs.
    advertisedSha = sha256.convert(served).toString();
    await again.refreshSources();
    await again.download(again.sources.single, again.updateFor('vag')!);
    expect(again.installed['vag']!.meta.version, '2026.12.01');
    expect(again.updateFor('vag'), isNull);

    // Not-a-pack file is refused.
    await expectLater(again.installBytes(utf8.encode('hello')), throwsA(isA<PackFormatException>()));

    await again.remove('vag');
    expect(again.installed, isEmpty);
    expect(Directory('${tmp.path}/packs').listSync().whereType<File>().where((f) => f.path.endsWith('.pack')), isEmpty);
  });

  test('install from a direct link; share links become direct downloads; web pages are refused', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = PackRepository(await SharedPreferences.getInstance());
    await repo.init();

    expect(PackRepository.looksLikePackLink('http://nas.local/packs/revline-vag.pack'), isTrue);
    expect(PackRepository.looksLikePackLink('192.168.1.20:8765'), isFalse);
    expect(PackRepository.directPackUrl('https://drive.google.com/file/d/AbC123/view?usp=sharing').toString(),
        'https://drive.google.com/uc?export=download&id=AbC123');
    expect(PackRepository.directPackUrl('https://www.dropbox.com/s/xyz/revline-vag.pack?dl=0').queryParameters['dl'], '1');
    expect(PackRepository.directPackUrl('https://github.com/me/packs/blob/main/revline-vag.pack').toString(),
        'https://raw.githubusercontent.com/me/packs/main/revline-vag.pack');

    final m = await repo.installFromLink('http://127.0.0.1:${server.port}/files/revline-vag.pack');
    expect(m.id, 'vag');
    expect(repo.installed['vag'], isNotNull);
    expect(repo.linkBusy, isFalse);

    await expectLater(repo.installFromLink('http://127.0.0.1:${server.port}/share.html'), throwsA(isA<PackFormatException>()));
    expect(repo.lastError, contains('web page'));
  });
}
