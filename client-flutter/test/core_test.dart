import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/format.dart';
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
    // метка запуска одна на всё приложение: по ней сервер узнаёт переподключение
      expect(local.socket('a b').toString(), matches(r'^ws://192\.168\.1\.2:3000/ws\?token=a\+b&inst=[0-9a-z]{12}$'));
      expect(local.socket('x').queryParameters['inst'], ServerAddress.parse('chat.example.com').socket('t').queryParameters['inst']);
    final domain = ServerAddress.parse('chat.example.com');
    expect(domain.api('/x').toString(), 'https://chat.example.com/api/x');
    expect(domain.socket('t').scheme, 'wss');
    expect(local.socket().queryParameters.containsKey('token'), isFalse);
  });

  test('явный https не теряется, порт 443 — тоже https', () {
    final custom = ServerAddress.parse('https://chat.example.com:8443/');
    expect(custom.value, 'https://chat.example.com:8443');
    expect(custom.api('/x').toString(), 'https://chat.example.com:8443/api/x');
    expect(custom.socket().toString(), startsWith('wss://chat.example.com:8443/ws?inst='));
    expect(ServerAddress.parse(custom.value), custom);
    expect(ServerAddress.parse('chat.example.com:443').secure, isTrue);
    expect(ServerAddress.parse('HTTPS://chat.example.com').value, 'chat.example.com');
    expect(ServerAddress.parse('10.0.0.5:3000').secure, isFalse);
  });

  test('название чата', () {
    expect(chat(1).title(1), 'Борис');
    expect(chat(1, type: 'group').title(1), 'Отдел');
  });

  test('подпись списка — как в нынешнем клиенте', () {
    expect(previewText(null), 'Нет сообщений');
    expect(previewText({'text': '**жирный** и __курсив__, `код`'}), 'жирный и курсив, код');
    expect(previewText({'text': 'первая\nвторая'}), 'первая вторая');
    expect(previewText({'text': '', 'attachment': {'mime': 'image/png'}}), '🖼 Изображение');
    expect(previewText({'text': '', 'attachment': {'name': 'отчёт.pdf'}}), '📎 отчёт.pdf');
    expect(previewText({'text': '', 'forward_data': {'text': 'привет'}}), 'Переслано: привет');
    expect(previewText({'text': 'а' * 50}), '${'а' * 40}…');
    expect(previewText({'text': 'x', 'deleted': 1}), 'Сообщение удалено');
  });

  test('секрет маскируется теми же точками, что в fmt.js', () {
    // Значения получены из самой функции mask() в client/src/fmt.js
    expect(maskSecret('секретное'), '⠢⠐⠔⠠');
  });

  test('инициалы, цвет аватарки и время', () {
    expect(initials('Глеб Орлов'), 'ГО');
    expect(initials('Отдел разработки'), 'ОР');
    expect(initials('Вера Константинопольская-Смирнова'), 'ВК');
    expect(avatarColorName(4, null), 'blue');
    expect(avatarColorName(7, ''), 'orange');
    expect(avatarColorName(1, 'Бухгалтерия'), startsWith('tag-'));
    final now = DateTime(2026, 12, 26, 21, 40);
    int at(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    expect(listTime(at(DateTime(2026, 12, 26, 9, 5)), now: now), '09:05');
    expect(listTime(at(DateTime(2026, 12, 24, 9)), now: now), 'чт');
    expect(listTime(at(DateTime(2026, 11, 1, 9)), now: now), '01.11.26');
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
