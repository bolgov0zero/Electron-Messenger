// Обновления с сервера: верим только подписанному описанию релиза
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:electron_messenger/core/update.dart';
import 'package:electron_messenger/core/update_manifest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webcrypto/webcrypto.dart';

void main() {
  test('в приложение, сервер и службу вшит один открытый ключ', () {
    String body(String pem) => pem.split('\n').where((l) => l.isNotEmpty && !l.startsWith('-----')).join();
    for (final path in ['../scripts/update-key.pub', '../server/src/update-key.pub', 'updater/src/update-key.pub']) {
      expect(body(File(path).readAsStringSync()), updatePublicKey, reason: path);
    }
  });

  group('сервер', () {
    late HttpServer http;
    late Directory dir;
    late KeyPair<EcdsaPrivateKey, EcdsaPublicKey> ours, foreign;
    late String publicKey;
    final body = List<int>.generate(100000, (i) => i % 251);
    var state = <String, Object?>{};
    var github = 0, listed = 0;
    var broken = false;
    final tokens = <String?>[];

    Future<Map<String, Object?>> release(String version, {String channel = 'stable', KeyPair<EcdsaPrivateKey, EcdsaPublicKey>? by, String? sha}) async {
      final file = {'name': 'a', 'size': body.length, 'sha256': sha ?? '${sha256.convert(body)}'};
      final manifest = jsonEncode({'product': 'electron-desktop', 'version': version, 'channel': channel, 'files': {'win32': file, 'darwin': file, 'linux': file}});
      final signature = await (by ?? ours).privateKey.signBytes(utf8.encode(manifest), Hash.sha256);
      return {'managed': true, 'version': version, 'manifest': manifest, 'signature': base64.encode(signature), 'notes': 'новое'};
    }

    setUp(() async {
      ours = await EcdsaPrivateKey.generateKey(EllipticCurve.p256);
      foreign = await EcdsaPrivateKey.generateKey(EllipticCurve.p256);
      publicKey = base64.encode(await ours.publicKey.exportSpkiKey());
      dir = await Directory.systemTemp.createTemp('update');
      github = 0;
      listed = 0;
      broken = false;
      tokens.clear();
      http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      http.listen((request) async {
        final path = request.uri.path, base = 'http://127.0.0.1:${http.port}';
        final latest = {
          'tag_name': 'c4.1.0',
          'assets': [for (final s in ['exe', 'dmg', 'deb']) {'name': 'a.$s', 'browser_download_url': '$base/file', 'digest': 'sha256:${sha256.convert(body)}'}],
        };
        if (path == '/latest') {
          github++;
          request.response.write(jsonEncode(latest));
        } else if (path == '/') {
          listed++;
          request.response.write(jsonEncode([latest]));
        } else if (path == '/file') {
          request.response.add(body);
        } else {
          tokens.add(request.headers.value(HttpHeaders.authorizationHeader));
          if (path.contains('/file/')) {
            if (broken) {
              request.response.statusCode = 502;
            } else {
              request.response.add(body);
            }
          } else if (state['status'] case final int status) {
            request.response.statusCode = status;
          } else {
            request.response.write(jsonEncode(state));
          }
        }
        await request.response.close();
      });
    });
    tearDown(() async {
      await http.close(force: true);
      await dir.delete(recursive: true);
    });

    Updater make({bool withServer = true}) {
      final updater = Updater(dir: dir, version: '4.0.0', log: (_) {}, quit: () async {}, releasesUrl: 'http://127.0.0.1:${http.port}/latest', dryRun: true, publicKey: publicKey, temp: dir);
      if (withServer) updater.servers = () => [UpdateServer('127.0.0.1:${http.port}', 'token-1')];
      return updater;
    }

    test('раздаваемая версия берётся с сервера, с токеном', () async {
      state = await release('4.3.0');
      final updater = make();
      await updater.check();
      expect(updater.available?.version, '4.3.0');
      expect(updater.available?.url, 'http://127.0.0.1:${http.port}/api/client-update/v/4.3.0/file/$updateSystem');
      expect(github, 0);
      await updater.install();
      expect(updater.error, isNull);
      expect(tokens, ['Bearer token-1', 'Bearer token-1']);
    });

    test('чужая подпись и подменённое описание не принимаются', () async {
      state = await release('4.3.0', by: foreign);
      final updater = make();
      await updater.check();
      expect((updater.available, updater.status), (null, 'Ошибка проверки'));
      state = await release('4.3.0');
      state['manifest'] = (state['manifest'] as String).replaceAll('4.3.0', '9.9.9');
      await updater.check();
      expect(updater.available, isNull);
      expect(github, 0);
    });

    test('файл не тот, что подписан, не ставится', () async {
      state = await release('4.3.0', sha: '0' * 64);
      final updater = make();
      await updater.check();
      await updater.install();
      expect(updater.error, 'Контрольная сумма файла не совпала, установка остановлена');
    });

    test('бету стабильному каналу сервер не подсунет', () async {
      state = await release('4.4.0', channel: 'beta');
      final updater = make();
      await updater.check();
      expect(updater.available, isNull);
    });

    test('старый сервер и сервер без версий: как раньше, с GitHub', () async {
      for (final answer in <Map<String, Object?>>[{'status': 404}, {'managed': false, 'version': null}]) {
        state = answer;
        final updater = make();
        await updater.check();
        expect(updater.available?.version, '4.1.0');
      }
      expect(github, 2);
    });

    test('сервер недоступен или отвечает ошибкой — берём с GitHub', () async {
      state = {'status': 500};
      var updater = make();
      await updater.check();
      expect((updater.available?.version, github), ('4.1.0', 1));
      // не отвечает вовсе
      updater = make(withServer: false)..servers = () => [const UpdateServer('127.0.0.1:1', 't')];
      await updater.check();
      expect((updater.available?.version, github), ('4.1.0', 2));
    });

    test('источник «GitHub»: сервер не спрашиваем, выбор запоминается', () async {
      state = await release('4.3.0');
      var told = 0;
      final updater = make()..onPreferences = () => told++;
      await updater.check();
      expect(updater.available?.version, '4.3.0');
      await updater.setSource(UpdateSource.github);
      expect((updater.available?.version, told), ('4.1.0', 1));
      tokens.clear();
      final again = make();
      expect(again.source, UpdateSource.github);
      await again.check();
      expect(again.available?.version, '4.1.0');
      expect(tokens, isEmpty);
    });

    test('сервер назвал версию, но файл не отдал — та же версия с GitHub', () async {
      state = await release('4.1.0');
      final updater = make();
      await updater.check();
      expect(updater.available?.url, contains('/api/client-update/'));
      broken = true;
      await updater.install();
      expect(updater.error, isNull);
      expect(listed, 1);
    });

    test('команда админа идёт с сервера при любом источнике, а без него — та же версия с GitHub', () async {
      final reports = <String>[];
      final updater = make();
      await updater.setSource(UpdateSource.github);
      final server = UpdateServer('127.0.0.1:${http.port}', 'token-1');
      Future<void> force(String version, UpdateServer from) =>
          updater.force(null, version: version, server: from, report: (_, status, error) => reports.add(error ?? status), notice: (_) {});
      tokens.clear();
      state = await release('4.5.0');
      await force('4.5.0', server);
      expect(reports.last, 'restarting');
      expect(tokens, ['Bearer token-1', 'Bearer token-1']);
      const gone = UpdateServer('127.0.0.1:1', 't');
      await force('4.1.0', gone);
      expect(reports.last, 'restarting');
      await force('4.9.0', gone);
      expect(reports.last, 'не удалось получить версию 4.9.0');
    });

    test('раздавать нечего — обновления нет, и на GitHub не идём', () async {
      state = {'managed': true, 'version': null};
      final updater = make();
      await updater.check();
      expect((updater.available, updater.status, github), (null, 'Версия актуальна', 0));
    });

    test('команда поставить определённую версию: подпись и «не ниже установленной»', () async {
      final server = UpdateServer('127.0.0.1:${http.port}', 'token-1');
      final reports = <String>[];
      Future<void> force(String version) => make().force(null, version: version, server: server, report: (_, status, error) => reports.add(error ?? status), notice: (_) {});
      state = await release('4.5.0');
      await force('4.5.0');
      expect(reports.last, 'restarting');
      state = await release('3.9.0');
      await force('3.9.0');
      expect(reports.last, 'Установлена более новая версия');
      state = await release('4.5.0', by: foreign);
      await force('4.5.0');
      expect(reports.last, 'не удалось получить версию 4.5.0');
      // сервер прислал не ту версию, что назвал
      state = await release('4.6.0');
      await force('4.5.0');
      expect(reports.last, 'не удалось получить версию 4.5.0');
    });
  });
}
