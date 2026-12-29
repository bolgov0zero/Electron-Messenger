// «Печатает» и «в сети» обновляют только свои места: весь экран от них не перерисовывается.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/chat_row.dart';
import 'package:electron_messenger/ui/design/controls.dart';
import 'package:electron_messenger/ui/design/tokens.dart';
import 'package:electron_messenger/ui/rich_input.dart';
import 'package:electron_messenger/ui/typing.dart';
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

  testWidgets('«печатает» в поле ввода: в пустом — строкой, при наборе — значком, где негде — в шапке', (tester) async {
    final dir = Directory.systemTemp.createTempSync('typing');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 't', os: 'linux', osUser: 't', osRelease: '1.0'))
      ..session = Session(server: '127.0.0.1:1', token: 't', user: const {'id': 1, 'username': 'anna', 'display_name': 'Анна'});
    final document = RichDocument(onKey: (_) => KeyEventResult.ignored);
    final header = ValueNotifier(false);
    addTearDown(document.dispose);
    addTearDown(header.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 420,
            height: 48,
            child: TypingField(
              account: account,
              chatId: 7,
              group: true,
              members: const [],
              document: document,
              style: uiText(15, 400, const Color(0xff000000), line: 20),
              padding: const EdgeInsets.fromLTRB(20, 14, 4, 14),
              hint: 'Сообщение…',
              elsewhere: header,
              field: (hint) => Text(hint),
            ),
          ),
        ),
      ),
    ));
    // Точки прыгают бесконечно, поэтому не pumpAndSettle
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    account.onServerEvent({'type': 'typing', 'chat_id': 7, 'sender_name': 'Пётр', 'user_id': 2});
    await settle();
    expect(find.text('Пётр печатает'), findsOneWidget);
    expect(find.byKey(const ValueKey('typing-chip')), findsNothing);
    expect(header.value, isFalse);

    document.load('Привет');
    await settle();
    expect(find.text('Пётр печатает'), findsNothing);
    expect(find.byKey(const ValueKey('typing-chip')), findsOneWidget);
    expect(header.value, isFalse);

    document.load('Очень длинный набранный текст, который доходит до самого значка справа');
    await settle();
    expect(find.byKey(const ValueKey('typing-chip')), findsNothing);
    expect(header.value, isTrue);

    await tester.pump(const Duration(seconds: 6));
    await settle();
    expect(header.value, isFalse);
    account.dispose();
  });
}
