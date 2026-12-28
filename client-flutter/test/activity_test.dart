// «Печатает» и «в сети» обновляют только свои места: весь экран от них не перерисовывается.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/chat_row.dart';
import 'package:electron_messenger/ui/design/controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('строка чата сама показывает «печатает» и точку «в сети»', (tester) async {
    final dir = Directory.systemTemp.createTempSync('activity');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 't', os: 'linux', osUser: 't', osRelease: '1.0'))
      ..session = Session(server: '127.0.0.1:1', token: 't', user: const {'id': 1, 'username': 'anna', 'display_name': 'Анна'});
    final chat = Chat({'id': 7, 'type': 'direct', 'members': [{'id': 1, 'display_name': 'Анна'}, {'id': 2, 'display_name': 'Пётр'}]});
    var redraws = 0;
    account.addListener(() => redraws++);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ChatRow(account: account, chat: chat, myId: 1))));
    expect(find.byType(PresenceMark), findsNothing);

    account.onServerEvent({'type': 'presence', 'user_id': 2, 'status': 'online'});
    account.onServerEvent({'type': 'typing', 'chat_id': 7, 'sender_name': 'Пётр'});
    await tester.pump();
    expect(find.byType(PresenceMark), findsOneWidget);
    expect(find.textContaining('печата'), findsOneWidget);
    expect(redraws, 0);

    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('печата'), findsNothing);
    account.dispose();
  });
}
