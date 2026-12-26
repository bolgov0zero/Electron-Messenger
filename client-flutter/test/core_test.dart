import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/core/server_address.dart';
import 'package:flutter_test/flutter_test.dart';

class _Vault implements KeyVault {
  _Vault(this.byte);
  final int byte;
  @override
  Future<Uint8List> key() async => Uint8List(32)..fillRange(0, 32, byte);
}

Chat chat(int id, {String type = 'direct', int unread = 0, bool secret = false}) => Chat({
      'id': id,
      'type': type,
      'name': type == 'direct' ? null : 'Отдел',
      'is_secret': secret ? 1 : 0,
      'unread': unread,
      'members': [
        {'id': 1, 'display_name': 'Анна'},
        {'id': 2, 'display_name': 'Борис'},
      ],
    });

void main() {
  test('с портом — http и ws, без порта — https и wss', () {
    final local = ServerAddress.parse(' http://192.168.1.2:3000/ ');
    expect(local.value, '192.168.1.2:3000');
    expect(local.api('/chats').toString(), 'http://192.168.1.2:3000/api/chats');
    expect(local.socket('a b').toString(), 'ws://192.168.1.2:3000/ws?token=a+b');
    final domain = ServerAddress.parse('chat.example.com');
    expect(domain.api('/x').toString(), 'https://chat.example.com/api/x');
    expect(domain.socket('t').scheme, 'wss');
  });

  test('название и строка списка', () {
    expect(chat(1).title(1), 'Борис');
    expect(chat(1, type: 'group').title(1), 'Отдел');
    Chat withText(String text, {int sender = 2, String type = 'direct', bool secret = false}) =>
        chat(1, type: type, secret: secret).withLast({'text': text, 'sender_id': sender, 'sender_name': 'Борис'}, countUnread: false);
    expect(withText('привет').preview(1), 'привет');
    expect(withText('привет', sender: 1).preview(1), 'Вы: привет');
    expect(withText('привет', type: 'group').preview(1), 'Борис: привет');
    expect(withText('код ||тайна|| тут').preview(1), 'код ▒▒▒▒▒ тут');
    expect(withText('шифротекст', secret: true).preview(1), 'Секретное сообщение');
  });

  test('новое сообщение поднимает чат и считает непрочитанное, своё не считает', () {
    final list = [chat(1), chat(2), chat(3, unread: 4)];
    final next = applyMessage(list, {'chat_id': 3, 'sender_id': 2, 'text': 'а'}, 1)!;
    expect(next.map((c) => c.id), [3, 1, 2]);
    expect(next.first.unread, 5);
    expect(applyMessage(list, {'chat_id': 3, 'sender_id': 1}, 1)!.first.unread, 4);
    expect(applyMessage(list, {'chat_id': 30, 'parent_id': 2, 'sender_id': 2}, 1)!.first.id, 2);
    expect(applyMessage(list, {'chat_id': 9, 'sender_id': 2}, 1), isNull);
  });

  test('секретные чаты в кэш не попадают, чужой кэш не показывается', () async {
    final dir = await Directory.systemTemp.createTemp('cache');
    final cache = ChatCache(dir)..save([chat(1), chat(2, secret: true)], server: 'a:1', userId: 1);
    expect(cache.load(server: 'a:1', userId: 1).map((c) => c.id), [1]);
    expect(cache.load(server: 'a:1', userId: 2), isEmpty);
    expect(cache.load(server: 'b:1', userId: 1), isEmpty);
    await dir.delete(recursive: true);
  });

  test('хранилище: читается своим ключом, чужим и испорченное — нет, открытого текста в файле нет', () async {
    final dir = await Directory.systemTemp.createTemp('store');
    await FileSecretStore(dir, _Vault(1)).write('session', 'секретный токен');
    final file = File('${dir.path}/session.bin');
    expect(String.fromCharCodes(file.readAsBytesSync()), isNot(contains('токен')));
    expect(await FileSecretStore(dir, _Vault(1)).read('session'), 'секретный токен');
    expect(await FileSecretStore(dir, _Vault(2)).read('session'), isNull);
    file.writeAsBytesSync(file.readAsBytesSync()..last ^= 1);
    expect(await FileSecretStore(dir, _Vault(1)).read('session'), isNull);
    await dir.delete(recursive: true);
  });
}
