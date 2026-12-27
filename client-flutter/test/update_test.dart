import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:electron_messenger/core/update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('версии сравниваются по числам, хвост вроде -dev не мешает', () {
    expect(versionGreater('4.1.0', '4.0.0-dev'), isTrue);
    expect(versionGreater('3.43.0', '4.0.0-dev'), isFalse);
    expect(versionGreater('4.0.0', '4.0.0-dev'), isFalse);
    expect(versionGreater('4.0.10', '4.0.9'), isTrue);
  });

  test('из релиза берётся файл своей системы и сумма из digest', () {
    final data = {
      'tag_name': 'c4.1.0',
      'assets': [
        {'name': 'Electron.exe', 'browser_download_url': 'u-exe'},
        {'name': 'Electron.deb', 'browser_download_url': 'u-deb', 'digest': 'sha256:${'AB' * 32}'},
      ],
    };
    final release = parseRelease(data, '4.0.0', suffix: '.deb')!;
    expect((release.version, release.url, release.sha256), ('4.1.0', 'u-deb', 'ab' * 32));
    expect(parseRelease(data, '4.1.0', suffix: '.deb'), isNull);
    expect(parseRelease(data, '4.0.0', suffix: '.dmg'), isNull);
    expect(sha256Of('md5:123'), isNull);
  });

  test('канал беты: самый новый из стабильных и бет, черновики и чужие pre-release мимо', () {
    Map<String, dynamic> release(String tag, {bool prerelease = false, bool draft = false}) => {
          'tag_name': tag,
          'prerelease': prerelease,
          'draft': draft,
          'assets': [
            {'name': 'a.deb', 'browser_download_url': 'u-$tag'},
          ],
        };
    final list = [
      release('b3.99.1', prerelease: true),
      release('b5.0.0', prerelease: true, draft: true),
      release('nightly-9.0.0', prerelease: true),
      release('b3.99.2', prerelease: true),
      release('c3.43.0'),
    ];
    final newest = newestRelease(list, '3.99.0', suffix: '.deb')!;
    expect((newest.version, newest.beta), ('3.99.2', true));
    expect(newestRelease(list, '3.99.2', suffix: '.deb'), isNull);
    // Вышедший стабильный приходит и бете
    final stable = newestRelease([...list, release('c4.0.0')], '3.99.2', suffix: '.deb')!;
    expect((stable.version, stable.beta), ('4.0.0', false));
  });

  group('установка', () {
    late HttpServer server;
    late Directory dir;
    final body = List<int>.generate(100000, (i) => i % 251);
    var digest = 'sha256:${sha256.convert(body)}';

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('update');
      digest = 'sha256:${sha256.convert(body)}';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final base = 'http://127.0.0.1:${server.port}';
        String release(String tag, String file, {bool prerelease = false}) =>
            '{"tag_name":"$tag","prerelease":$prerelease,"assets":['
            '{"name":"a.exe","browser_download_url":"$base/$file","digest":"$digest"},'
            '{"name":"a.dmg","browser_download_url":"$base/$file","digest":"$digest"},'
            '{"name":"a.deb","browser_download_url":"$base/$file","digest":"$digest"}]}';
        if (request.uri.path == '/latest') {
          request.response.write(release('c4.1.0', 'file'));
        } else if (request.uri.path == '/') {
          request.response.write('[${release('b4.2.0', 'beta-file', prerelease: true)},${release('c4.1.0', 'file')}]');
        } else {
          request.response.contentLength = body.length;
          request.response.add(body);
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    Updater make() => Updater(dir: dir, version: '4.0.0', log: (_) {}, quit: () async {}, releasesUrl: 'http://127.0.0.1:${server.port}/latest', dryRun: true);

    test('проверка предлагает окно, пропущенную версию тихая проверка не напоминает', () async {
      final updater = make();
      final windows = <UpdateWindow>[];
      updater.windows.listen(windows.add);
      await updater.check();
      await Future<void>.delayed(Duration.zero);
      expect((updater.available?.version, updater.badge), ('4.1.0', true));
      expect(windows, [UpdateWindow.offer]);
      updater.skip();
      expect(updater.badge, isFalse);
      final next = make();
      await next.check(silent: true);
      expect((next.available, next.badge), (null, false));
      await next.check();
      expect(next.available?.version, '4.1.0');
    });

    test('бета-сборка видит бету, стабильный канал — нет; выбор запоминается', () async {
      Updater beta() => Updater(dir: dir, version: '4.0.0', log: (_) {}, quit: () async {}, releasesUrl: 'http://127.0.0.1:${server.port}/latest', dryRun: true, betaByDefault: true);
      final updater = beta();
      await updater.check();
      expect((updater.channel, updater.available?.version), (UpdateChannel.beta, '4.2.0'));
      await updater.install();
      expect((updater.progress, updater.error), (100, null));
      await updater.setChannel(UpdateChannel.stable);
      expect(updater.available?.version, '4.1.0');
      expect(beta().channel, UpdateChannel.stable);
      final plain = make();
      await plain.setChannel(UpdateChannel.beta);
      expect(plain.available?.version, '4.2.0');
    });

    test('команда из админки не откатывает на версию старее', () async {
      final updater = Updater(dir: dir, version: '4.5.0', log: (_) {}, quit: () async {}, releasesUrl: 'http://127.0.0.1:${server.port}/latest', dryRun: true);
      await updater.force('http://127.0.0.1:${server.port}/file', report: (_, _, _) {}, notice: (_) {});
      expect(updater.forcedText, 'Ошибка: Установлена более новая версия');
    });

    test('загрузка с совпавшей суммой доходит до установщика', () async {
      final updater = make();
      await updater.check();
      await updater.install();
      expect((updater.progress, updater.error), (100, null));
    });

    test('несовпавшая сумма останавливает установку', () async {
      digest = 'sha256:${'0' * 64}';
      final updater = make();
      await updater.check();
      await updater.install();
      expect(updater.error, 'Контрольная сумма файла не совпала, установка остановлена');
    });

    test('дистанционное обновление сообщает ход, чужой адрес отклоняет', () async {
      final updater = make();
      final reports = <String>[];
      await updater.force('https://example.com/evil.exe', report: (p, status, error) => reports.add(status), notice: (_) {});
      expect((reports.last, updater.forcedFailed, updater.forcedText), ('error', true, 'Ошибка: Недоверенный адрес обновления'));
      reports.clear();
      await updater.force('http://127.0.0.1:${server.port}/file', report: (p, status, error) => reports.add('$status $p'), notice: (_) {});
      expect((reports.first, reports.last, updater.forcedFailed), ('downloading 0', 'restarting 100', false));
    });
  });
}
