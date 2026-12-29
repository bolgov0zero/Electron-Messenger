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
import 'package:electron_messenger/ui/search_bar.dart';
import 'package:electron_messenger/ui/design/motion.dart';
import 'package:electron_messenger/ui/chat_view.dart';
import 'package:electron_messenger/ui/emoji_picker.dart';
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
  Future<ApiResult> request(String method, String path, [Object? body]) async {
    requests.add(path);
    if (path.startsWith('/messages/chat/')) {
      return ApiResult(200, {'messages': history, 'hasMore': false, 'hasMoreAfter': false, 'pins': const [], 'first_unread_id': firstUnread});
    }
    if (path.startsWith('/messages/search')) {
      return ApiResult(200, {
        'results': [
          for (final m in history)
            if ('${m['text']}'.contains(Uri.parse(path).queryParameters['q']!)) {'id': m['id']}
        ]
      });
    }
    if (path.startsWith('/preview')) {
      return const ApiResult(200, {
        'preview': {'url': 'https://example.com/a', 'title': 'Заголовок страницы', 'site': 'example.com'}
      });
    }
    if (path.endsWith('/info') && readAt != null) {
      return ApiResult(200, {
        'statuses': [
          {'user_id': 2, 'read': 1, 'read_at': readAt, 'display_name': 'Борис'}
        ],
        'chat_type': 'direct'
      });
    }
    return const ApiResult(200, {'statuses': [], 'chat_type': 'direct'});
  }

  final requests = <String>[];

  /// Когда собеседник прочитал: для строки «Прочитано …» в меню.
  int? readAt;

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
  final chat = Chat({'id': 7, 'type': 'direct', 'name': null, 'members': [{'id': me, 'display_name': 'Анна', 'username': 'anna'}, {'id': 2, 'display_name': 'Борис', 'username': 'boris'}]});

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

  // Поле сообщения среди прочих полей (у панели смайлов и поиска свои)
  final composer = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Сообщение…');
  String field(WidgetTester tester) => tester.widget<TextField>(composer).controller!.text;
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
      {'type': 'edit_message', 'message_id': 2, 'text': 'исправленное', 'link_preview': null}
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

  testWidgets('упоминания: подсказка по «@», стрелки и Enter, Escape закрывает только её', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'привет @');
    await tester.pumpAndSettle();
    expect(find.text('@boris'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('@boris'), findsNothing);
    expect(find.byType(ChatView), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'привет @Бо');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(field(tester), 'привет @Борис ');
    expect(account.of('message'), isEmpty, reason: 'Enter выбрал человека, а не отправил');
  });

  testWidgets('набранная ссылка: карточка появляется, уходит с сообщением, крестик убирает', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'смотри https://example.com/a ');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Заголовок страницы'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect((account.of('message').single['link_preview'] as Map)['title'], 'Заголовок страницы');
    account.outbox.clear();
  });

  testWidgets('ссылка в сообщении спрашивает, открывать ли', (tester) async {
    await show(tester, history: [message(1, 2, 'https://example.com/page')]);
    await tester.tapOnText(find.textRange.ofSubstring('https://example.com/page'));
    await tester.pumpAndSettle();
    expect(find.text('Внешняя ссылка'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('Внешняя ссылка'), findsNothing);
  });

  testWidgets('поиск по чату: счётчик, переход к старому и к новому, Escape закрывает', (tester) async {
    await show(tester, history: [message(1, 2, 'отчёт первый'), message(2, 2, 'другое'), message(3, 2, 'отчёт второй')]);
    await tester.tap(find.byKey(const ValueKey('search-button')));
    await tester.pumpAndSettle();
    final searchField = tester.widget<TextField>(find.descendant(of: find.byType(ChatSearchBar), matching: find.byType(TextField)));
    expect(searchField.focusNode!.hasFocus, isTrue); // печатать можно сразу
    await tester.enterText(find.byType(TextField).first, 'отчёт');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(find.text('2 из 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle(const Duration(seconds: 3));
    expect(find.text('1 из 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('1 из 2'), findsNothing);
    expect(find.byType(ChatView), findsOneWidget);
  });

  testWidgets('панель смайлов у кнопки: только по щелчку, выбор вставляет в поле и запоминается', (tester) async {
    // Список смайлов читается из ресурсов по-настоящему — заранее, вне подставного времени теста
    await tester.runAsync(EmojiData.load);
    await show(tester);
    await tester.enterText(find.byType(TextField), 'ура ');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('smile-button'))));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsNothing); // наведение ничего не открывает
    await tester.tap(find.byKey(const ValueKey('smile-button')));
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsOneWidget);
    // Увели указатель — панель остаётся
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(EmojiPicker), findsOneWidget);
    // Повторный щелчок по значку закрывает, щелчок мимо — тоже
    await tester.tap(find.byKey(const ValueKey('smile-button')));
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsNothing);
    await tester.tap(find.byKey(const ValueKey('smile-button')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsNothing);
    await tester.tap(find.byKey(const ValueKey('smile-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(EmojiPicker), matching: find.textContaining('🔥', findRichText: true)).first);
    await tester.pumpAndSettle();
    expect(field(tester), 'ура 🔥');
    expect(account.frequentEmojis(1), ['🔥']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsNothing);
    expect(find.byType(ChatView), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('плавно появляется только новое: не история, а пришедшее сообщение и реакция', (tester) async {
    await show(tester);
    expect(find.byType(Arrive), findsNothing);
    conversation.apply({'type': 'message', 'message': message(3, 2, 'только что пришло')});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(Arrive), findsOneWidget);
    final row = find.byType(Arrive);
    final growing = tester.getSize(row).height;
    await tester.pumpAndSettle();
    expect(growing, inExclusiveRange(0, tester.getSize(row).height));
    conversation.apply({'type': 'reaction_update', 'message_id': 3, 'chat_id': 7, 'counts': [{'reaction': '🔥', 'count': 1, 'user_ids': '2'}]});
    await tester.pump();
    final badge = tester.widget<PopBadge>(find.byWidgetPredicate((w) => w is PopBadge && w.key == const ValueKey('🔥')));
    expect(badge.appear, isTrue);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 3));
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

  testWidgets('место в чате запоминается, если ушли с историей выше, и забывается внизу', (tester) async {
    final history = [for (var i = 1; i <= 60; i++) message(i, i.isEven ? me : 2, 'сообщение номер $i', at: 1700000000 + i * 120)];
    await show(tester, history: history);

    Future<void> open() async {
      account.openChat(7);
      conversation = account.conversation!;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: SizedBox.expand(child: ChatView(key: UniqueKey(), account: account, chat: chat, conversation: conversation)))));
      await tester.pumpAndSettle(const Duration(seconds: 2));
    }

    Future<void> leave() async {
      await tester.pumpWidget(const SizedBox());
      account.closeChat();
    }

    Future<void> scroll(double by) async {
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(
          tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels + by);
      await tester.pumpAndSettle(const Duration(seconds: 2));
    }

    final first = conversation;
    await tester.pumpWidget(const SizedBox());
    first.dispose();

    await open();
    await scroll(-900);
    final place = account.places[7]!;
    final y = tester.getTopLeft(bubble('сообщение номер ${place.id}')).dy;
    await leave();

    await open();
    expect(account.requests.last, contains('around=${place.id}'));
    expect(tester.getTopLeft(bubble('сообщение номер ${place.id}')).dy, moreOrLessEquals(y, epsilon: 1));

    // Прокрутили вниз — место забыто, чат открывается как обычно
    await scroll(5000);
    expect(account.places, isEmpty);
    await leave();
    await open();
    expect(account.requests.where((r) => r.contains('around=')).length, 1);
    expect(find.textContaining('сообщение номер 60', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    // Разговор закроет сама сессия
    account.closeChat();
    conversation = Conversation(account, 7);
  });

  testWidgets('меню расширяется под длинную строку и не вылезает из окна', (tester) async {
    await show(tester, history: [
      message(1, me, 'прочитано давно', at: 1700000000)..['status'] = {'delivered': 1, 'read': 1, 'total': 1},
    ]);
    account.readAt = 1700000100;
    await click(tester, bubble('прочитано давно'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    final row = find.textContaining('Прочитано', findRichText: true);
    final menu = find.ancestor(of: row, matching: find.byType(IntrinsicWidth));
    // Дата и время после подписи не переносятся на вторую строку
    expect(tester.getSize(row).height, lessThan(20));
    expect(tester.getSize(menu).width, greaterThan(192));
    expect(tester.getTopRight(menu).dx, lessThanOrEqualTo(694));
  });

  Map<String, dynamic> call(int id, int sender, String result, {int duration = 0, bool video = true, required int at}) =>
      message(id, sender, 'текст записи $id', at: at)..['call'] = {'video': video, 'group': false, 'result': result, 'duration': duration};

  testWidgets('звонки подряд сворачиваются в один блок и раскрываются; записи не пузыри', (tester) async {
    final t = DateTime(2026, 12, 29, 17, 30).millisecondsSinceEpoch ~/ 1000;
    await show(tester, history: [
      message(1, 2, 'созвонимся?', at: t),
      call(2, me, 'ok', duration: 65, at: t + 120),
      call(3, me, 'cancelled', at: t + 130),
      call(4, me, 'ok', duration: 60, at: t + 240),
      message(5, 2, 'слышно', at: t + 300),
      call(6, 2, 'missed', video: false, at: t + 360),
    ]);
    expect(find.textContaining('текст записи', findRichText: true), findsNothing);
    expect(find.text('Звонки: 3'), findsOneWidget);
    expect(find.text('17:32–17:34 · разговор 2 мин 5 с'), findsOneWidget);
    expect(find.text('Пропущенный аудиозвонок'), findsOneWidget);
    expect(find.text('17:36 · перезвонить'), findsOneWidget);
    expect(find.text('Отменённый видеозвонок'), findsNothing);

    await click(tester, find.text('Звонки: 3'));
    await tester.pumpAndSettle();
    expect(find.text('Исходящий видеозвонок · 1:05'), findsOneWidget);
    expect(find.text('Отменённый видеозвонок'), findsOneWidget);

    await click(tester, find.text('Отменённый видеозвонок'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final menu = find.byType(MessageMenu);
    expect(find.descendant(of: menu, matching: find.text('Удалить')), findsOneWidget);
    expect(find.descendant(of: menu, matching: find.text('Изменить')), findsNothing);
    expect(find.descendant(of: menu, matching: find.text('Переслать')), findsNothing);
  });
}
