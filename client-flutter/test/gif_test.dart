import 'dart:convert';

import 'package:electron_messenger/core/gif.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:electron_messenger/core/server_address.dart';

void main() {
  Map<String, dynamic> media(String name) => {'url': 'https://static.klipy.com/$name', 'width': 200, 'height': 100};
  final item = {
    'slug': 'kot',
    'title': 'Кот',
    'type': 'gif',
    'file': {
      'sm': {'webp': media('sm.webp')},
      'md': {'mp4': media('md.mp4'), 'webp': media('md.webp'), 'jpg': media('md.jpg')},
    },
  };

  test('в сообщение идут ссылки среднего размера, в сетку — малого', () {
    final gif = GifItem(item);
    expect(gif.preview!.url, endsWith('sm.webp'));
    expect(gif.attachment['gif'], {
      'provider': 'klipy',
      'slug': 'kot',
      'title': 'Кот',
      'w': 200,
      'h': 100,
      'mp4': 'https://static.klipy.com/md.mp4',
      'webp': 'https://static.klipy.com/md.webp',
      'jpg': 'https://static.klipy.com/md.jpg',
    });
  });

  test('запросы: обезличенный номер, кэш, реклама отброшена, ошибки словами', () async {
    final seen = <Uri>[];
    var status = 200;
    final service = GifService('k', 'chat.example:7', client: () => MockClient((request) async {
          seen.add(request.url);
          return http.Response.bytes(utf8.encode(jsonEncode({'data': {'data': [item, {'type': 'ad', 'file': {}}], 'has_next': true}})), status);
        }));
    expect(service.customerId, matches(r'^c[0-9a-f]+$'));
    expect(service.customerId, isNot(contains('example')));

    final first = await service.list('', 1);
    expect(first.items.length, 1);
    expect(first.hasNext, isTrue);
    await service.list('', 1);
    expect(seen.length, 1, reason: 'повтор берётся из кэша');
    expect(seen.single.path, endsWith('/k/gifs/trending'));

    await service.list('кот', 2);
    expect(seen.last.path, endsWith('/gifs/search'));
    expect(seen.last.queryParameters['q'], 'кот');
    expect(seen.last.queryParameters['page'], '2');

    status = 429;
    await expectLater(service.list('пёс', 1), throwsA(isA<GifError>().having((e) => e.message, 'message', 'Лимит запросов Klipy исчерпан')));
  });

  test('через сервер: поиск и картинки идут на сервер чата, ключ не уходит', () async {
    final seen = <http.Request>[];
    var status = 200;
    final route = GifRoute(ServerAddress.parse('chat.example'), 'jwt', 'pass');
    final service = GifService('secret-key', 'chat.example:7', route: route, client: () => MockClient((request) async {
          seen.add(request);
          return http.Response.bytes(utf8.encode(jsonEncode({'data': {'data': [item], 'has_next': false}})), status);
        }));
    await service.list('кот', 1);
    service.share('slug-1', 'кот');
    await pumpEventQueue();
    expect(seen.map((r) => r.url.path), ['/api/gif/klipy/gifs/search', '/api/gif/klipy/gifs/share/slug-1']);
    expect(seen.map((r) => r.headers['Authorization']), everyElement('Bearer jwt'));
    expect(seen.map((r) => '${r.url}'), everyElement(isNot(contains('secret-key'))));

    final media = service.source('https://static.klipy.com/a.webp')!;
    expect(media.path, '/api/gif/media');
    expect(media.queryParameters, {'t': 'pass', 'u': 'https://static.klipy.com/a.webp'});
    // Чужие адреса сервер не пересылает — они остаются как есть
    expect('${route.media(Uri.parse('https://klipy.com.example.org/a.webp'))}', 'https://klipy.com.example.org/a.webp');

    status = 502;
    await expectLater(service.list('пёс', 1), throwsA(isA<GifError>().having((e) => e.message, 'message', 'Сервер не смог связаться с Klipy')));
  });
}
