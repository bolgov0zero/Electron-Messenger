// События сервера меняют не только открытую переписку: список чатов, сохранённые хвосты, своё имя.
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

const system = SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0');

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('events'));
  tearDown(() => dir.deleteSync(recursive: true));

  AccountSession signedIn([String server = '127.0.0.1:1']) => AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: system)
    ..session = Session(server: server, token: 't', user: const {'id': 1, 'username': 'anna', 'display_name': 'Анна'});

  Map<String, dynamic> last(int total) => {'id': 5, 'sender_id': 1, 'sent_at': 1, 'status': {'total': total, 'delivered': 0, 'read': 0}};

  test('галочка в списке чатов и тем следует за «доставлено» и «прочитано»', () {
    final a = signedIn()
      ..chats = [Chat({'id': 7, 'type': 'group', 'members': const [], 'last_message': last(2)}), Chat({'id': 8, 'type': 'direct', 'members': const [], 'last_message': last(1)})];
    a.topics[9] = [Chat({'id': 10, 'type': 'room', 'parent_id': 9, 'members': const [], 'last_message': last(1)})];
    Object? status(Chat chat) => chat.lastMessage!['status'];
    final read = {'type': 'status_range', 'chat_id': 7, 'kind': 'read', 'min_id': 1, 'max_id': 5, 'reader_id': 2};
    a.onServerEvent(read);
    a.onServerEvent(read);
    expect(status(a.chats.first), {'total': 2, 'delivered': 1, 'read': 1}, reason: 'то же событие дважды не считается');
    expect(status(a.chats.last), {'total': 1, 'delivered': 0, 'read': 0}, reason: 'чужой чат не трогается');
    a.onServerEvent({'type': 'status_update', 'message': {'id': 5, 'chat_id': 8, 'status': {'total': 1, 'delivered': 1, 'read': 1}}});
    expect(status(a.chats.last), {'total': 1, 'delivered': 1, 'read': 1});
    a.onServerEvent({'type': 'status_range', 'chat_id': 10, 'kind': 'delivered', 'min_id': 5, 'max_id': 5, 'reader_id': 3});
    expect(status(a.topics[9]!.single), {'total': 1, 'delivered': 1, 'read': 0});
    a.dispose();
  });

  test('хвост закрытого чата получает новое, правки и удаления', () {
    final a = signedIn()..chats = [Chat({'id': 7, 'type': 'direct', 'members': const []})];
    Map<String, dynamic> message(int id, String text) => {'id': id, 'chat_id': 7, 'sender_id': 2, 'sent_at': id, 'text': text};
    a.cache.saveTail(7, [message(1, 'раз'), message(2, 'два')], server: '127.0.0.1:1', userId: 1);
    a.onServerEvent({'type': 'message', 'message': message(3, 'три')});
    a.onServerEvent({'type': 'message_edited', 'message': {...message(1, 'исправлено')}});
    a.onServerEvent({'type': 'message_deleted', 'chat_id': 7, 'message_id': 2});
    final tail = a.cache.tail(7, server: '127.0.0.1:1', userId: 1)!;
    expect([for (final m in tail) m['text']], ['исправлено', '', 'три']);
    a.dispose();
  });

  test('своё имя, изменённое в другом месте, появляется без перезахода', () {
    final a = signedIn();
    a.onServerEvent({'type': 'user_updated', 'user_id': 1, 'display_name': 'Анна Петрова', 'tag': 'склад'});
    expect((a.session!.displayName, a.session!.user['tag']), ('Анна Петрова', 'склад'));
    a.dispose();
  });

  test('изменение, пришедшее пока грузилась страница, не теряется', () async {
    var read = false;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      // Первая страница собрана до того, как собеседник прочитал, и идёт долго
      final snapshot = read;
      if (!snapshot) await Future<void>.delayed(const Duration(milliseconds: 150));
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'messages': [{'id': 5, 'chat_id': 7, 'sender_id': 1, 'sent_at': 1, 'text': 'привет', 'status': {'total': 1, 'delivered': snapshot ? 1 : 0, 'read': snapshot ? 1 : 0}}]}));
      await request.response.close();
    });
    final a = signedIn('127.0.0.1:${server.port}')..chats = [Chat({'id': 7, 'type': 'direct', 'members': const []})];
    final c = Conversation(a, 7);
    final loading = c.load();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    read = true;
    c.apply({'type': 'status_update', 'message': {'id': 5, 'chat_id': 7, 'status': {'total': 1, 'delivered': 1, 'read': 1}}});
    await loading;
    expect(c.messages.single.status, {'total': 1, 'delivered': 1, 'read': 1});
    c.dispose();
    a.dispose();
    await server.close(force: true);
  });

  test('имя автора и цитаты в открытой переписке следуют за переименованием, правкой и удалением', () {
    final a = signedIn()..chats = [Chat({'id': 7, 'type': 'group', 'members': const []})];
    final c = Conversation(a, 7);
    c.apply({'type': 'message', 'message': {'id': 1, 'chat_id': 7, 'sender_id': 2, 'sender_name': 'Пётр', 'sent_at': 1, 'text': 'раз'}});
    c.apply({'type': 'message', 'message': {'id': 2, 'chat_id': 7, 'sender_id': 3, 'sender_name': 'Ольга', 'sent_at': 2, 'text': 'ответ', 'reply_to_id': 1, 'reply_sender_id': 2, 'reply_sender_name': 'Пётр', 'reply_text': 'раз'}});
    c.apply({'type': 'user_updated', 'user_id': 2, 'display_name': 'Пётр Ильин', 'tag': 'склад'});
    expect((c.messages.first.senderName, c.messages.first.senderTag, c.messages.last.json['reply_sender_name']), ('Пётр Ильин', 'склад', 'Пётр Ильин'));
    c.apply({'type': 'message_edited', 'message': {...c.messages.first.json, 'text': 'два'}});
    expect(c.messages.last.json['reply_text'], 'два');
    c.apply({'type': 'message_deleted', 'chat_id': 7, 'message_id': 1});
    expect(c.messages.last.json['reply_deleted'], 1);
    c.dispose();
    a.dispose();
  });

  test('сообщение, пришедшее пока шёл список чатов, не пропадает, а фото групп перечитываются', () async {
    final asked = <String>[];
    var lists = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path.replaceFirst('/api', '');
      asked.add(path);
      Object body = <String, dynamic>{};
      if (path == '/chats') {
        // Первый ответ собран до нового сообщения и идёт долго
        final fresh = lists++ > 0;
        if (!fresh) await Future<void>.delayed(const Duration(milliseconds: 150));
        body = [{'id': 7, 'type': 'direct', 'members': <Object>[], 'unread': fresh ? 1 : 0, 'last_message': fresh ? {'id': 9, 'sender_id': 2, 'sent_at': 9, 'text': 'новое'} : null}];
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
      await request.response.close();
    });
    final a = signedIn('127.0.0.1:${server.port}')..chats = [Chat({'id': 7, 'type': 'direct', 'members': const []})];
    final loading = a.loadChats();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    a.onServerEvent({'type': 'message', 'message': {'id': 9, 'chat_id': 7, 'sender_id': 2, 'sent_at': 9, 'text': 'новое'}});
    await loading;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect((a.chats.single.unread, a.chats.single.lastMessage?['text']), (1, 'новое'));
    expect(asked, contains('/users/avatars/index'));
    a.dispose();
    await server.close(force: true);
  });
}
