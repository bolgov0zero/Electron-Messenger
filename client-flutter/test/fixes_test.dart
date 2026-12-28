// Исправления по разбору клиента: длинные сообщения, стёртая история, скачивание тёзок, неотправленное.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/downloads.dart';
import 'package:electron_messenger/core/recording.dart';
import 'package:electron_messenger/core/secret_chats.dart';
import 'package:electron_messenger/core/secret_crypto.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

const user = {'id': 1, 'username': 'anna', 'display_name': 'Анна'};

void main() {
  late Directory dir;
  late HttpServer server;
  final asked = <String>[];
  // Ответы подставного сервера по пути; задержка — чтобы ответ пришёл позже события
  final answers = <String, Object>{};
  var delay = Duration.zero;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('fixes');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    asked.clear();
    answers.clear();
    delay = Duration.zero;
    server.listen((request) async {
      final path = request.uri.path.replaceFirst('/api', '');
      final body = await request.fold(<int>[], (all, part) => all..addAll(part));
      asked.add('${request.method} $path ${request.method == 'DELETE' ? utf8.decode(body) : ''}'.trim());
      await Future<void>.delayed(delay);
      final answer = answers[path];
      request.response.statusCode = answer is int ? answer : 200;
      if (answer is List<int>) {
        request.response.add(answer);
      } else {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(answer is Map ? answer : <String, dynamic>{}));
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Future<AccountSession> signedIn() async {
    final store = MemorySecretStore();
    await store.write('session', jsonEncode({'server': '127.0.0.1:${server.port}', 'token': 't', 'user': user}));
    final s = AccountSession(store: store, cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));
    await s.start();
    return s;
  }

  test('предел секретного сообщения совпадает с тем, что режет сервер', () async {
    final key = newSecretKey();
    Future<int> sent(String text) async => (await encryptSecretText(key, SecretPayload(text).encode())).text.length;
    var length = 3000;
    while (SecretPayload('я' * (length + 1)).fits) {
      length++;
    }
    expect(length, greaterThan(3000));
    expect(await sent('я' * length), lessThanOrEqualTo(8192));
    expect(await sent('я' * (length + 2)), greaterThan(8192));
  });

  test('стёртая история пропадает с экрана, а запоздавшая страница её не возвращает', () async {
    const message = {'id': 5, 'chat_id': 7, 'sender_id': 2, 'sent_at': 1000, 'text': 'старое'};
    answers['/messages/chat/7'] = {'messages': [message], 'hasMore': true};
    final s = await signedIn();
    final c = Conversation(s, 7);
    await c.load();
    expect(c.messages.single.text, 'старое');
    delay = const Duration(milliseconds: 150);
    final older = c.loadOlder();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    c.apply({'type': 'chat_cleared', 'chat_id': 7});
    await older;
    expect(c.messages, isEmpty);
    expect((c.hasMore, c.loading), (false, false));
    c.dispose();
    s.dispose();
  });

  test('два скачивания с одним именем не пишут в один файл', () async {
    answers['/a'] = List.filled(4000, 1);
    answers['/b'] = List.filled(5000, 2);
    final downloads = Downloads(null, Directory('${dir.path}/files'));
    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}/api$path');
    final got = await Future.wait([downloads.fetch(url('/a'), 'f.bin'), downloads.fetch(url('/b'), 'f.bin')]);
    expect(got.toSet(), hasLength(2));
    expect([for (final path in got) File(path!).lengthSync()], [4000, 5000]);
  });

  test('удаление неотправленного стирает загруженные файлы, кроме GIF', () async {
    final s = await signedIn();
    s.sendText(7, '', extra: {
      'attachment': {'url': '/files/a.jpg', 'thumb': '/files/t.jpg', 'more': [{'url': '/files/b.pdf'}, {'url': '/x.mp4', 'gif': {}}]},
    });
    s.dropPending(s.outbox.forChat(7).single.clientId);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(s.outbox.forChat(7), isEmpty);
    expect([for (final line in asked.where((a) => a.startsWith('DELETE /upload '))) jsonDecode(line.substring('DELETE /upload '.length))['url']]..sort(),
        ['/files/a.jpg', '/files/b.pdf']);
    s.dispose();
  });

  test('неотправленное голосовое остаётся, пока не повторят или не удалят', () async {
    answers['/upload'] = 500;
    final s = await signedIn();
    final file = File('${dir.path}/voice.m4a')..writeAsBytesSync(Uint8List(100));
    final UnsentVoice voice = (chatId: 7, record: VoiceRecord(file.path, 2, const [1, 2]), extra: {}, view: {});
    expect(await s.sendVoice(voice), isNotNull);
    expect((s.failedVoices.length, file.existsSync()), (1, true));
    s.dropVoice(s.failedVoices.single);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((s.failedVoices.length, file.existsSync()), (0, false));
    s.dispose();
  });
}
