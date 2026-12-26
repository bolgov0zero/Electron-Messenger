// Действия мышью и клавиатурой в окне чата: меню по правому клику, ответ двойным кликом, реакции,
// правка и ответ в поле ввода. Без сервера: история берётся из подставной сессии.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/chat_view.dart';
import 'package:electron_messenger/ui/message_menu.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const me = 1;

/// Сессия без сети: записывает, что ушло бы на сервер, и отдаёт заготовленную историю.
class Fake extends AccountSession {
  Fake(Directory dir, this.history, {this.firstUnread})
      : super(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));

  final List<Map<String, dynamic>> history;
  final int? firstUnread;
  final sent = <Map<String, dynamic>>[];

  @override
  Session? get session => Session.fromJson({
        'token': 't',
        'server': '127.0.0.1:1',
        'user': {'id': me, 'username': 'anna', 'display_name': 'Анна'}
      });

  @override
  int get userId => me;

  @override
  bool send(Map<String, dynamic> message) {
    sent.add(message);
    return true;
  }

  @override
  Future<ApiResult> request(String method, String path, [Object? body]) async => path.startsWith('/messages/chat/')
      ? ApiResult(200, {'messages': history, 'hasMore': false, 'hasMoreAfter': false, 'pins': const [], 'first_unread_id': firstUnread})
      : ApiResult(200, const {'statuses': [], 'chat_type': 'direct'});

  List<Map<String, dynamic>> of(String type) => [for (final m in sent) if (m['type'] == type) m];
}

Map<String, dynamic> message(int id, int sender, String text, {int? at, List<Map<String, dynamic>>? reactions}) => {
      'id': id,
      'chat_id': 7,
      'sender_id': sender,
      'sender_name': sender == me ? 'Анна' : 'Борис',
      'text': text,
      'sent_at': at ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'status': {'delivered': 1, 'read': 0, 'total': 1},
      'reactions': ?reactions,
    };

void main() {
  late Directory dir;
  late Fake account;
  late Conversation conversation;
  final chat = Chat({'id': 7, 'type': 'direct', 'name': null, 'members': [{'id': me, 'display_name': 'Анна'}, {'id': 2, 'display_name': 'Борис'}]});

  Future<void> show(WidgetTester tester, {List<Map<String, dynamic>>? history, int? firstUnread}) async {
    tester.view.physicalSize = const Size(700, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dir = Directory.systemTemp.createTempSync('actions');
    addTearDown(() => dir.deleteSync(recursive: true));
    account = Fake(
        dir,
        history ??
            [
              message(1, 2, 'первое от Бориса', reactions: [
                {'reaction': '👍', 'count': 1, 'user_ids': '2'}
              ]),
              message(2, me, 'моё свежее'),
            ],
        firstUnread: firstUnread);
    conversation = Conversation(account, 7);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox.expand(child: ChatView(account: account, chat: chat, conversation: conversation)))));
    await conversation.load();
    await tester.pumpAndSettle(const Duration(seconds: 2));
  }

  tearDown(() {
    conversation.dispose();
    account.dispose();
  });

  Future<void> click(WidgetTester tester, Finder target, {int buttons = kPrimaryButton}) async {
    final gesture = await tester.startGesture(tester.getCenter(target), kind: PointerDeviceKind.mouse, buttons: buttons);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
  }

  String field(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!.text;
  Finder bubble(String text) => find.textContaining(text, findRichText: true).first;

  testWidgets('правый клик: у чужого — без «Изменить» и «Удалить», у своего свежего — есть', (tester) async {
    await show(tester);
    await click(tester, bubble('первое от'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byType(MessageMenu), findsOneWidget);
    for (final label in ['Ответить', 'Переслать', 'Скопировать', 'Закрепить']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Изменить'), findsNothing);
    expect(find.text('Удалить'), findsNothing);

    // Escape закрывает только меню
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(MessageMenu), findsNothing);

    await click(tester, bubble('моё свежее'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Изменить'), findsOneWidget);
    expect(find.text('Удалить'), findsOneWidget);
    await tester.tap(find.text('Закрепить'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(account.of('pin_message'), [
      {'type': 'pin_message', 'message_id': 2}
    ]);
    expect(find.byType(MessageMenu), findsNothing);
  });

  testWidgets('двойной клик отвечает; отправка уходит с reply_to_id', (tester) async {
    await show(tester);
    await click(tester, bubble('первое от'));
    await click(tester, bubble('первое от'));
    await tester.pumpAndSettle();
    expect(conversation.replyTo?.id, 1);

    await tester.enterText(find.byType(TextField), 'ответ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final sent = account.of('message').single;
    expect((sent['text'], sent['reply_to_id']), ('ответ', 1));
    expect(conversation.replyTo, isNull);
    account.outbox.clear();
  });

  testWidgets('реакция: клик по ней переключает и не считается двойным кликом по сообщению', (tester) async {
    await show(tester);
    await click(tester, find.text('1'));
    await click(tester, find.text('1'));
    await tester.pumpAndSettle();
    expect(account.of('react'), hasLength(2));
    expect(account.of('react').first, {'type': 'react', 'message_id': 1, 'reaction': '👍'});
    expect(conversation.replyTo, isNull);
  });

  testWidgets('реакция из капсулы меню', (tester) async {
    await show(tester);
    await click(tester, bubble('моё свежее'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(MessageMenu), matching: find.textContaining('🔥', findRichText: true)));
    await tester.pumpAndSettle();
    expect(account.of('react'), [
      {'type': 'react', 'message_id': 2, 'reaction': '🔥'}
    ]);
  });

  testWidgets('правка: текст в поле, Enter отправляет; Escape отменяет, черновик возвращается', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'черновик');
    conversation.setEditing(conversation.messages.last);
    await tester.pumpAndSettle();
    expect(field(tester), 'моё свежее');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(conversation.editing, isNull);
    expect(field(tester), 'черновик');

    conversation.setEditing(conversation.messages.last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'исправленное');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(account.of('edit_message'), [
      {'type': 'edit_message', 'message_id': 2, 'text': 'исправленное'}
    ]);
    expect(account.of('message'), isEmpty);
    expect(account.drafts[7], 'черновик');
  });

  List<Map<String, dynamic>> many(int n) => [for (var i = 1; i <= n; i++) message(i, 2, 'строка номер $i.')];
  double topOf(WidgetTester tester, String text) => tester.getRect(find.textContaining(text, findRichText: true).first).top;

  testWidgets('непрочитанного мало: лента внизу, пустоты под последним сообщением нет', (tester) async {
    await show(tester, history: many(40), firstUnread: 39);
    final last = tester.getRect(find.textContaining('строка номер 40.', findRichText: true).first);
    // Окно 700, поле ввода 72: последнее сообщение прямо над ним
    expect(last.bottom, inInclusiveRange(560, 628));
    expect(find.text('Непрочитанные сообщения'), findsOneWidget);
  });

  testWidgets('непрочитанного много: плашка под шапкой', (tester) async {
    await show(tester, history: many(40), firstUnread: 6);
    expect(tester.getRect(find.text('Непрочитанные сообщения')).center.dy, inInclusiveRange(76, 100));
    expect(topOf(tester, 'строка номер 6.'), greaterThan(90));
  });

  testWidgets('выделенный фрагмент можно процитировать', (tester) async {
    await show(tester);
    final box = tester.getRect(bubble('первое от'));
    final drag = await tester.startGesture(box.centerLeft + const Offset(1, 0), kind: PointerDeviceKind.mouse);
    await drag.moveTo(box.center);
    await drag.up();
    await tester.pump(const Duration(seconds: 1));
    await click(tester, bubble('первое от'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Цитировать'), findsOneWidget);
    await tester.tap(find.text('Цитировать'));
    await tester.pumpAndSettle();
    final quote = conversation.replyQuote;
    expect(quote, isNotNull);
    expect('первое от Бориса', contains(quote!));
    expect(quote.length, lessThan('первое от Бориса'.length));
  });

  testWidgets('переход к сообщению подсвечивает его на две секунды', (tester) async {
    await show(tester);
    final view = find.byType(ChatView);
    expect(view, isNot(paints..drrect()));
    await conversation.jumpToMessage(1);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(view, paints..drrect());
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(view, isNot(paints..drrect()));
  });

  testWidgets('удаление спрашивает подтверждение', (tester) async {
    await show(tester);
    Future<void> openDelete() async {
      await click(tester, bubble('моё свежее'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      expect(find.text('Подтверждение'), findsOneWidget);
    }

    await openDelete();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(account.of('delete_message'), isEmpty);

    await openDelete();
    await tester.tap(find.text('Удалить').last);
    await tester.pumpAndSettle();
    expect(account.of('delete_message'), [
      {'type': 'delete_message', 'message_id': 2}
    ]);
  });
}
