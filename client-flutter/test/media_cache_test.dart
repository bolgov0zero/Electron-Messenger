// Кэш медиа на диске и посредник для видео.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:electron_messenger/core/media_cache.dart';
import 'package:electron_messenger/core/media_stream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late HttpServer server;
  final asked = <String>[];
  // Ролик отдаётся частями с паузой, как по медленной сети
  var pause = Duration.zero;
  final body = Uint8List.fromList(List.generate(3 * 1024 * 1024, (i) => (i * 31) % 251));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('media');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    asked.clear();
    pause = Duration.zero;
    server.listen((request) async {
      final range = request.headers.value('range');
      asked.add('${request.uri.path}${range == null ? '' : ' $range'}');
      final response = request.response;
      if (request.uri.path == '/missing') {
        response.statusCode = 404;
        return response.close();
      }
      final size = int.tryParse(request.uri.queryParameters['size'] ?? '');
      final data = size == null ? body : body.sublist(0, size);
      var start = 0, end = data.length - 1;
      if (range != null) {
        final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        start = int.parse(match.group(1)!);
        if (match.group(2)!.isNotEmpty) end = int.parse(match.group(2)!);
        response.statusCode = 206;
      }
      response.contentLength = end - start + 1;
      for (var at = start; at <= end; at += 256 * 1024) {
        response.add(data.sublist(at, min(at + 256 * 1024, end + 1)));
        await response.flush();
        if (pause > Duration.zero) await Future<void>.delayed(pause);
      }
      await response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');
  MediaCache open() => MediaCache(Directory('${dir.path}/media'));

  test('второй раз картинка берётся с диска, и после перезапуска тоже', () async {
    final cache = open();
    expect(await cache.bytes(url('/a.jpg?size=1000'), MediaKind.photo), hasLength(1000));
    expect(await cache.bytes(url('/a.jpg?size=1000'), MediaKind.photo), hasLength(1000));
    expect(asked, hasLength(1));
    cache.flush();
    // Недокачанное с прошлого запуска убирается
    File('${dir.path}/media/junk.part').writeAsBytesSync([1]);
    final again = open();
    expect(await again.bytes(url('/a.jpg?size=1000'), MediaKind.photo), hasLength(1000));
    expect(asked, hasLength(1));
    expect(File('${dir.path}/media/junk.part').existsSync(), isFalse);
    expect(again.stats(MediaKind.photo), (files: 1, small: 0, bytes: 1000));
    again.flush();
  });

  test('неудачная загрузка не запоминается', () async {
    final cache = open();
    await expectLater(cache.bytes(url('/missing'), MediaKind.photo), throwsA(isA<HttpException>()));
    expect(cache.total, 0);
  });

  test('при переполнении уходит давно не открывавшееся: сначала панель GIF, мелочь — последней', () async {
    final cache = open()..limit = 3000;
    Future<void> get(String name, MediaTier tier) async {
      await cache.bytes(url('/$name?size=1000'), MediaKind.photo, tier);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }

    await get('avatar', MediaTier.small);
    await get('old', MediaTier.normal);
    await get('panel', MediaTier.passing);
    await get('new', MediaTier.normal);
    expect(cache.cached(url('/panel?size=1000')), isNull);
    // «old» открыли снова — давним стал «new»
    expect(cache.cached(url('/old?size=1000')), isNotNull);
    await get('next', MediaTier.normal);
    expect([for (final name in ['avatar', 'old', 'new', 'next']) cache.cached(url('/$name?size=1000')) != null], [true, true, false, true]);
    cache.limit = 1000;
    expect(cache.cached(url('/avatar?size=1000')), isNotNull);
    expect(cache.total, 1000);
    cache.flush();
  });

  test('очистка по видам и при выходе с сервера', () async {
    final cache = open();
    await cache.bytes(url('/a?size=10'), MediaKind.photo);
    await cache.bytes(url('/b?size=20'), MediaKind.gif);
    cache.clear(MediaKind.photo);
    expect((cache.total, cache.stats(MediaKind.gif).files), (20, 1));
    cache.forgetServer(Uri.parse('http://other:1'));
    expect(cache.total, 20);
    cache.forgetServer(url('/'));
    expect(cache.total, 0);
    expect(Directory('${dir.path}/media').listSync().where((f) => !f.path.endsWith('index.json')), isEmpty);
    cache.flush();
  });

  // Дождаться, пока файл докачается: под нагрузкой это дольше обычного
  Future<void> cached(MediaCache cache, Uri address) async {
    for (var i = 0; i < 200 && cache.cached(address) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(cache.cached(address), isNotNull);
  }

  Future<Uint8List> read(String address, [String? range]) async {
    final client = HttpClient();
    final request = await client.getUrl(Uri.parse(address));
    if (range != null) request.headers.set('range', range);
    final response = await request.close();
    final data = await response.fold(BytesBuilder(), (b, part) => b..add(part));
    client.close();
    return data.takeBytes();
  }

  test('ролик качается один раз и отдаётся проигрывателю по ходу', () async {
    pause = const Duration(milliseconds: 20);
    final cache = open();
    final streams = MediaStreams(() => cache);
    final address = await streams.playable(url('/v.mp4'), MediaKind.video);
    expect(address, startsWith('http://127.0.0.1:'));
    final whole = read(address);
    final piece = read(address, 'bytes=100-199');
    expect(await whole, body);
    expect(await piece, body.sublist(100, 200));
    expect(asked, ['/v.mp4']);
    // Теперь он на диске: сервер не нужен
    final file = await streams.playable(url('/v.mp4'), MediaKind.video);
    expect(File(file).readAsBytesSync(), body);
    expect(cache.stats(MediaKind.video), (files: 1, small: 0, bytes: body.length));
    cache.flush();
  });

  test('перемотка далеко вперёд берёт кусок с сервера, не дожидаясь всего файла', () async {
    pause = const Duration(milliseconds: 60);
    final cache = open();
    final streams = MediaStreams(() => cache);
    final address = await streams.playable(url('/v.mp4'), MediaKind.video);
    final from = body.length - 1000;
    final watch = Stopwatch()..start();
    expect(await read(address, 'bytes=$from-'), body.sublist(from));
    expect(watch.elapsedMilliseconds, lessThan(600), reason: 'весь файл идёт около 700 мс');
    expect(asked, contains('/v.mp4 bytes=$from-${body.length - 1}'));
    // Проигрыватель ушёл, а файл всё равно докачивается
    await cached(cache, url('/v.mp4'));
    cache.flush();
  });

  test('очистили во время закачки — на диске не остаётся', () async {
    pause = const Duration(milliseconds: 30);
    final cache = open();
    final streams = MediaStreams(() => cache);
    final address = await streams.playable(url('/v.mp4'), MediaKind.video);
    final whole = read(address);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    cache.clear();
    expect(await whole, body);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect((cache.total, cache.cached(url('/v.mp4'))), (0, null));
    cache.flush();
  });

  test('файл убрали раньше, чем проигрыватель за ним пришёл, — отдаёт сервер, а не тишина', () async {
    final cache = open();
    final streams = MediaStreams(() => cache);
    final address = await streams.playable(url('/v.mp4'), MediaKind.video);
    await cached(cache, url('/v.mp4'));
    cache.clear();
    expect(await read(address), body);
    cache.flush();
  });
}
