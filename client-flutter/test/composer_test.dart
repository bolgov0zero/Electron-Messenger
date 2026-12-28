// Поле ввода: Enter отправляет, Shift+Enter переносит строку, пустое не уходит. Без сервера и без связи.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/composer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Enter отправляет, Shift+Enter переносит строку, черновик остаётся за чатом', (tester) async {
    final dir = Directory.systemTemp.createTempSync('composer');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(
      store: MemorySecretStore(),
      cache: ChatCache(dir),
      system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'),
    );
    Widget app(Key key) => MaterialApp(home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: Composer(key: key, account: account, chatId: 7))));
    await tester.pumpWidget(app(const ValueKey(1)));
    final field = find.byType(TextField);
    String text() => tester.widget<TextField>(field).controller!.text;

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(account.outbox.forChat(7), isEmpty);

    // Курсор стоит после буквы, а не на ней: сдвига влево, который Material даёт на macOS, нет
    expect(tester.state<EditableTextState>(find.byType(EditableText)).renderEditable.cursorOffset, Offset.zero);

    await tester.enterText(field, 'первая');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(account.outbox.forChat(7), isEmpty, reason: 'с Shift не отправляется');

    // Переключились в другой чат и вернулись: набранное на месте
    await tester.enterText(field, 'первая\nвторая  ');
    await tester.pumpWidget(app(const ValueKey(2)));
    await tester.pump();
    // Черновик хранится разметкой: пробелы в конце, как и в нынешнем клиенте, в неё не входят
    expect(text(), 'первая\nвторая');
    // Фокус вернулся без щелчка мышью (после вставки смайла, начала правки): набранное не выделяется,
    // иначе следующая буква стёрла бы его
    TextSelection selection() => tester.widget<TextField>(field).controller!.selection;
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    tester.state<ComposerState>(find.byType(Composer)).insert('!');
    await tester.pumpAndSettle();
    expect(text(), endsWith('!'));
    expect(selection().isCollapsed, isTrue, reason: 'выделено: ${selection()}');
    await tester.enterText(field, 'первая\nвторая  ');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect([for (final p in account.outbox.forChat(7)) p.text], ['первая\nвторая']);
    expect(text(), isEmpty);
    expect(account.drafts, isEmpty);
    account.dispose();
  }, variant: TargetPlatformVariant.desktop());
}
