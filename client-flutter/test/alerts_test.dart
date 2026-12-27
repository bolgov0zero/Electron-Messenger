import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late AccountSession s;
  final alerts = <(String, String, int?)>[];
  var beeps = 0;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('alerts');
    s = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));
    s.session = const Session(server: '127.0.0.1:1', token: 't', user: {'id': 5});
    alerts.clear();
    beeps = 0;
    s.onAlert = (title, body, chatId) => alerts.add((title, body, chatId));
    s.onBeep = () => beeps++;
    s.chats = [
      const Chat({'id': 1, 'type': 'group', 'name': 'Отдел'}),
      const Chat({'id': 2, 'type': 'group', 'name': 'Тихий', 'muted': 1}),
      const Chat({'id': 3, 'type': 'direct', 'is_secret': 1, 'members': [{'id': 9, 'display_name': 'Борис'}]}),
    ];
    s.viewing = false;
  });

  tearDown(() {
    s.dispose();
    dir.deleteSync(recursive: true);
  });

  Map<String, dynamic> message(int chat, {String text = '**Привет**', int sender = 9, Object? attachment}) => {
        'type': 'message',
        'message': {'id': 1, 'chat_id': chat, 'sender_id': sender, 'sender_name': 'Борис', 'text': text, 'attachment': attachment, 'sent_at': 1},
      };

  test('сообщение: заголовок чата, текст без разметки, звук', () {
    s.onServerEvent(message(1));
    expect(alerts, [('Отдел', 'Борис: Привет', 1)]);
    expect(beeps, 1);
  });

  test('вложение без текста называется по виду', () {
    s.onServerEvent(message(1, text: '', attachment: {'mime': 'image/png', 'name': 'a.png'}));
    expect(alerts.single.$2, 'Борис: 🖼 Изображение');
  });

  test('без звука и своё сообщение не уведомляют', () {
    s.onServerEvent(message(2));
    s.onServerEvent(message(1, sender: 5));
    expect(alerts, isEmpty);
    expect(beeps, 0);
  });

  test('секретный чат и выключенный показ текста — «Новое сообщение»', () {
    s.onServerEvent(message(3));
    s.pushPrefs = {'show_text': false};
    s.onServerEvent(message(1));
    expect(alerts.map((a) => a.$2), ['Новое сообщение', 'Новое сообщение']);
  });

  test('тихие часы: ни уведомления, ни звука, объявление уведомляет без звука', () {
    final minute = DateTime.now().hour * 60 + DateTime.now().minute;
    s.pushPrefs = {'show_text': true, 'quiet_from': (minute + 1439) % 1440, 'quiet_to': (minute + 60) % 1440};
    s.onServerEvent(message(1));
    expect(alerts, isEmpty);
    s.onServerEvent({'type': 'announcement', 'text': 'Перезагрузка\n в 18:00'});
    expect(alerts, [('Системное объявление', 'Перезагрузка в 18:00', null)]);
    expect(beeps, 0);
  });

  test('окно в фокусе: реакции и объявления молчат, сообщения других чатов — нет', () {
    s.viewing = true;
    s.onServerEvent({'type': 'reaction_notify', 'reactorName': 'Борис', 'reaction': '👍', 'chatId': 1});
    s.onServerEvent({'type': 'announcement', 'text': 'x'});
    expect(alerts, isEmpty);
    s.onServerEvent(message(1));
    expect(alerts.length, 1);
  });
}
