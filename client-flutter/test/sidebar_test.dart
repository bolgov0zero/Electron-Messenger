// Список чатов: комнаты с темами, меню чата, «без звука», фильтр и поиск по сообщениям. Без сервера.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/sidebar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const me = 1;

Map<String, dynamic> last(String text, {int sender = 2, int at = 1700000000}) =>
    {'id': at, 'chat_id': 0, 'sender_id': sender, 'sender_name': sender == me ? 'Анна' : 'Борис Петров', 'text': text, 'sent_at': at};

class Fake extends AccountSession {
  Fake(Directory dir)
      : super(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0')) {
    chats = [
      for (final c in [
        {'id': 10, 'type': 'room', 'name': 'Проект', 'has_topics': true, 'unread': 9, 'last_message': last('в теме', at: 1700000300)},
        {'id': 11, 'type': 'room', 'name': 'Бухгалтерия'},
        {'id': 2, 'type': 'direct', 'members': [{'id': me}, {'id': 2, 'display_name': 'Борис'}], 'last_message': last('привет', at: 1700000200)},
        {'id': 3, 'type': 'group', 'name': 'Отдел', 'created_by': 2, 'unread': 2, 'last_message': last('сводка', at: 1700000100)},
        {'id': 4, 'type': 'group', 'name': 'Моя группа', 'created_by': me, 'pinned': 1, 'muted': true},
      ])
        Chat(c),
    ];
  }

  final requests = <String>[];

  @override
  Session? get session => Session.fromJson({
        'token': 't',
        'server': '127.0.0.1:1',
        'user': {'id': me, 'username': 'anna', 'display_name': 'Анна'}
      });

  @override
  int get userId => me;

  @override
  bool send(Map<String, dynamic> message) => true;

  @override
  Future<ApiResult> request(String method, String path, [Object? body]) async {
    requests.add('$method $path${body == null ? '' : ' $body'}');
    if (path == '/chats/10/topics') {
      return ApiResult(200, [
        {'id': 21, 'name': 'Дизайн', 'type': 'room', 'parent_id': 10, 'unread': 1, 'unread_mentions': 1, 'last_message': last('макеты готовы', at: 1700000300)},
        {'id': 22, 'name': 'Общее', 'type': 'room', 'parent_id': 10, 'unread': 2, 'last_message': last('спасибо', sender: me, at: 1700000000)},
      ]);
    }
    if (path.startsWith('/messages/search')) {
      return const ApiResult(200, {
        'results': [
          {'id': 5, 'chat_id': 3, 'sender_id': 2, 'sender_name': 'Борис', 'sent_at': 1700000000, 'snippet': 'годовой \u0001отчёт\u0002 готов'}
        ]
      });
    }
    if (path.startsWith('/messages/chat/')) return const ApiResult(200, {'messages': [], 'hasMore': false, 'hasMoreAfter': false, 'pins': []});
    return const ApiResult(200, {'ok': true});
  }
}

void main() {
  late Directory dir;
  late Fake account;

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dir = Directory.systemTemp.createTempSync('sidebar');
    addTearDown(() => dir.deleteSync(recursive: true));
    account = Fake(dir);
    addTearDown(account.dispose);
    await account.loadTopics(10);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ListenableBuilder(listenable: account, builder: (_, _) => Sidebar(account: account)))));
    await tester.pump();
  }

  Finder words(String text) => find.textContaining(text, findRichText: true);

  Future<void> rightClick(WidgetTester tester, String title) async {
    final gesture = await tester.startGesture(tester.getCenter(find.text(title)), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('порядок: комнаты по названию, закреплённые, остальные по свежести; у комнаты с темами счётчик по темам', (tester) async {
    await show(tester);
    double y(String title) => tester.getTopLeft(find.text(title)).dy;
    expect(y('Бухгалтерия'), lessThan(y('Проект')));
    expect(y('Проект'), lessThan(y('Моя группа')));
    expect(y('Моя группа'), lessThan(y('Борис')));
    expect(y('Борис'), lessThan(y('Отдел')));
    expect(account.unreadOf(account.chats.first).unread, 3);
    expect(find.text('9'), findsNothing);
  });

  testWidgets('короткий список прижат к верху', (tester) async {
    await show(tester);
    await tester.pumpAndSettle();
    final list = find.byType(SingleChildScrollView);
    expect(tester.getSize(list).height, greaterThan(500));
    expect(tester.getTopLeft(words('Бухгалтерия')).dy - tester.getTopLeft(list).dy, lessThan(80));
  });

  testWidgets('комната открывает темы, тема — переписку, «назад» возвращает список', (tester) async {
    await show(tester);
    await tester.tap(find.text('Проект'));
    await tester.pumpAndSettle();
    expect(account.activeRoom, 10);
    expect(account.conversation, isNull);
    expect(find.text('2 темы'), findsOneWidget);
    expect(words('Борис: макеты готовы'), findsOneWidget);
    expect(words('Вы: спасибо'), findsOneWidget);
    expect(find.text('Поиск чатов...'), findsNothing);

    await tester.tap(find.text('Дизайн'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(account.conversation?.chatId, 21);
    expect(account.findChat(21)?.title(me), 'Дизайн');

    await tester.tap(find.byKey(const ValueKey('room-back')));
    await tester.pumpAndSettle();
    expect(account.activeRoom, isNull);
    expect(account.conversation, isNull);
  });

  testWidgets('фильтр отбирает и запоминается', (tester) async {
    await show(tester);
    await tester.tap(find.text('Личные'));
    await tester.pumpAndSettle();
    expect(find.text('Борис'), findsOneWidget);
    expect(find.text('Отдел'), findsNothing);
    expect(account.listFilter, 'direct');
    await tester.tap(find.text('Новые'));
    await tester.pumpAndSettle();
    expect(find.text('Отдел'), findsOneWidget);
    expect(find.text('Проект'), findsOneWidget);
    expect(find.text('Борис'), findsNothing);
  });

  testWidgets('меню: набор пунктов по виду чата и правам', (tester) async {
    await show(tester);
    Future<void> close() async {
      await tester.tapAt(const Offset(390, 790));
      await tester.pumpAndSettle();
    }

    await rightClick(tester, 'Борис');
    for (final label in ['Закрепить', 'В папку', 'Уведомления', 'Заблокировать', 'Удалить чат']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await close();
    await rightClick(tester, 'Отдел');
    expect(find.text('Выйти из группы'), findsOneWidget);
    expect(find.text('Удалить чат'), findsNothing);
    await close();
    await rightClick(tester, 'Моя группа');
    expect(find.text('Открепить'), findsOneWidget);
    expect(find.text('Включить уведомления'), findsOneWidget);
    expect(find.text('Удалить чат'), findsOneWidget);
    await close();
    await rightClick(tester, 'Бухгалтерия');
    expect(find.text('Закрепить'), findsNothing);
    expect(find.text('Удалить чат'), findsNothing);
    expect(find.text('Уведомления'), findsOneWidget);
    await close();
  });

  testWidgets('«без звука» на срок и обратно', (tester) async {
    await show(tester);
    await rightClick(tester, 'Борис');
    await tester.tap(find.text('Уведомления'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('На 8 часов'));
    await tester.pumpAndSettle();
    expect(account.requests.last, 'POST /chats/2/mute {seconds: 28800}');
    expect(account.findChat(2)!.muted, isTrue);
    expect(account.findChat(2)!.mutedUntil, greaterThan(DateTime.now().millisecondsSinceEpoch ~/ 1000));
    await rightClick(tester, 'Борис');
    await tester.tap(find.text('Включить уведомления'));
    await tester.pumpAndSettle();
    expect(account.requests.last, 'DELETE /chats/2/mute');
    expect(account.findChat(2)!.muted, isFalse);
  });

  testWidgets('удаление спрашивает и убирает чат', (tester) async {
    await show(tester);
    await rightClick(tester, 'Борис');
    await tester.tap(find.text('Удалить чат'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Для вас он исчезнет'), findsOneWidget);
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(account.requests.last, 'DELETE /chats/2');
    expect(find.text('Борис'), findsNothing);
  });

  testWidgets('поиск: чаты по названию и сообщения с сервера; клик открывает чат', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'отчёт');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Нет чатов'), findsOneWidget);
    expect(find.text('СООБЩЕНИЯ'), findsOneWidget);
    expect(words('Борис: годовой отчёт готов'), findsOneWidget);
    await tester.tap(words('годовой отчёт'));
    await tester.pumpAndSettle();
    expect(account.conversation?.chatId, 3);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    account.closeChat();
    await tester.pumpAndSettle();
  });
}
