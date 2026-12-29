// Меню сообщения: список прочитавших не должен открываться, пока меню ещё выезжает из-под курсора.
import 'dart:io';
import 'dart:ui';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/design/icons.dart';
import 'package:electron_messenger/ui/message_menu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('подменю «Прочитано» не мелькает, пока меню выезжает', (tester) async {
    final dir = Directory.systemTemp.createTempSync('menu');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 't', os: 'linux', osUser: 't', osRelease: '1.0'));
    Widget menu(Key key) => MaterialApp(
          home: MessageMenu(
            key: key,
            onClosed: () {},
            data: MessageMenuData(
              panel: const Rect.fromLTWH(0, 0, 800, 600),
              row: const Rect.fromLTWH(0, 100, 800, 40),
              bubble: const Rect.fromLTWH(500, 100, 250, 40),
              mine: true,
              clone: const SizedBox(width: 800, height: 40),
              actions: [MenuAction('Ответить', AppIcon.reply, () {})],
              pinActions: const [],
              dangerActions: const [],
              caption: 'Сегодня',
              reacted: const {},
              account: account,
              onReact: (_) {},
              read: ReadState(direct: true, read: 1, delivered: 1, total: 1, info: Future.value(<String, dynamic>{'statuses': [<String, dynamic>{'read': 1, 'user_id': 2, 'display_name': 'Пётр', 'read_at': 1}]})),
            ),
          ),
        );
    // Сначала узнаём, где пункт окажется
    await tester.pumpWidget(menu(const ValueKey(1)));
    await tester.pumpAndSettle();
    final place = tester.getCenter(find.textContaining('Прочитано', findRichText: true));
    await tester.pumpWidget(const SizedBox());

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: place);
    addTearDown(mouse.removePointer);
    await tester.pumpWidget(menu(const ValueKey(2)));
    var shownEarly = false;
    for (var i = 0; i < 19; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      shownEarly |= find.text('Прочитал(а)').evaluate().isNotEmpty;
    }
    expect(shownEarly, isFalse, reason: 'пока меню выезжает, списка нет');
    await tester.pumpAndSettle();
    expect(find.text('Прочитал(а)'), findsOneWidget, reason: 'курсор остался на пункте — список открылся');
    await mouse.moveTo(const Offset(5, 5));
    await tester.pump();
    expect(find.text('Прочитал(а)'), findsNothing);
  });
}
