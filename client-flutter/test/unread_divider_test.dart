// Плашка «Непрочитанные сообщения» уходит после ответа и после ухода из окна, когда прочитано.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ответ и уход из окна убирают плашку непрочитанных', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('unread');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 't', os: 'linux', osUser: 't', osRelease: '1.0'))
      ..session = Session(server: '127.0.0.1:1', token: 't', user: const {'id': 1, 'username': 'anna', 'display_name': 'Анна'});
    final chat = Conversation(account, 7);
    Map<String, dynamic> message(int id, int sender) =>
        {'type': 'message', 'message': {'id': id, 'chat_id': 7, 'sender_id': sender, 'sender_name': 'x', 'text': 't', 'sent_at': 1000 + id}};

    chat.firstUnreadId = 10;
    chat.apply(message(11, 2));
    expect(chat.firstUnreadId, 10, reason: 'чужое сообщение плашку не трогает');
    chat.left();
    expect(chat.firstUnreadId, 10, reason: 'ещё не прочитано');
    chat.apply(message(12, 1));
    expect(chat.firstUnreadId, isNull, reason: 'ответил — прочитал');
    chat.dispose();
    account.dispose();
  });
}
