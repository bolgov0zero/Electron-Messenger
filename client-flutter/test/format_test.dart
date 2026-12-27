// Форматирование: разметка туда и обратно, оформление в поле, клавиши, панель, блок кода и превью.
import 'dart:io';

import 'package:electron_messenger/core/flag.dart';
import 'package:electron_messenger/core/format.dart';
import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/markup.dart';
import 'package:electron_messenger/core/rich_text.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/composer.dart';
import 'package:electron_messenger/ui/format_bar.dart';
import 'package:electron_messenger/ui/message_view.dart';
import 'package:electron_messenger/ui/rich_input.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String again(String markup) => toMarkup(fromMarkup(markup));

void main() {
  group('разметка', () {
    test('из разметки в поле и обратно ничего не меняется', () {
      for (final text in [
        'просто текст',
        '**жирный** и __курсив__, `код` и ||секрет||',
        '**__жирный курсив__**',
        'до\n```\nconst a = `b`;\n\nreturn a;\n```\nпосле',
        '```\nодин\n```\n```\nдва\n```',
        '````\nкод с ``` внутри\n````',
        'ссылка https://example.com/a__b__c и **https://example.org/x**',
        'snake__case__name и 2**10',
      ]) {
        expect(again(text), text);
      }
    });

    test('знаков разметки в поле нет, у букв — признаки', () {
      final piece = fromMarkup('a **b** `c`').single;
      expect(piece.text, 'a b c');
      expect(piece.marks, [0, 0, Mark.bold, 0, Mark.code]);
    });

    test('маркеры ставятся на каждую строку, пробелы секрета — снаружи', () {
      expect(toMarkup([const Piece('аб\nвг', [1, 1, 1, 1, 1])]), '**аб**\n**вг**');
      expect(toMarkup([const Piece('а тайна б', [0, 8, 8, 8, 8, 8, 8, 8, 0])]), 'а ||тайна|| б');
    });

    test('пустые строки сжимаются, края обрезаются, в коде остаются', () {
      expect(again('\n\nа\n\n\n\nб  \n'), 'а\n\nб');
      expect(again('```\nа\n\n\n\nб\n```'), '```\nа\n\n\n\nб\n```');
    });

    test('в пузыре жирный охватывает код', () {
      final runs = parseMessage('**см. `main` тут**').single.runs;
      expect([for (final r in runs) (r.text, r.bold, r.code)], [('см. ', true, false), ('main', true, true), (' тут', true, false)]);
    });
  });

  group('признаки едут вместе с текстом', () {
    FormatController field(String markup) {
      final piece = fromMarkup(markup).single;
      return FormatController()..load(piece.text, piece.marks);
    }

    void type(FormatController c, String text) {
      final s = c.selection;
      c.value = TextEditingValue(text: c.text.replaceRange(s.start, s.end, text), selection: TextSelection.collapsed(offset: s.start + text.length));
    }

    String markup(FormatController c) => toMarkup([Piece(c.text, c.marks)]);

    test('набранное после жирного — жирное, перед обычным — обычное', () {
      final c = field('**ab** cd');
      c.selection = const TextSelection.collapsed(offset: 2);
      type(c, 'x');
      expect(markup(c), '**abx** cd');
      c.selection = TextSelection.collapsed(offset: c.text.length);
      type(c, 'y');
      expect(markup(c), '**abx** cdy');
    });

    test('кнопка без выделения действует на то, что наберут дальше', () {
      final c = field('ab');
      c.toggle(Mark.bold);
      expect(c.has(Mark.bold), isTrue);
      type(c, 'в');
      type(c, 'г');
      expect(markup(c), 'ab**вг**');
    });

    test('выделенное: жирный включается и выключается, код снимается целиком', () {
      final c = field('abcd');
      c.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
      c.toggle(Mark.bold);
      expect(markup(c), 'a**bc**d');
      c.toggle(Mark.bold);
      expect(markup(c), 'abcd');
      c.toggle(Mark.code);
      c.selection = const TextSelection.collapsed(offset: 2);
      c.toggle(Mark.code);
      expect(markup(c), 'abcd');
    });

    test('из секрета можно выйти, не снимая его', () {
      final c = field('||ab||');
      c.toggle(Mark.secret);
      type(c, ' и всё');
      expect(markup(c), '||ab|| и всё');
    });

    test('удаление и вставка среди одинаковых букв не сдвигают оформление', () {
      final c = field('aa**aa**');
      c.value = const TextEditingValue(text: 'aaa', selection: TextSelection.collapsed(offset: 1));
      expect(markup(c), 'a**aa**');
    });
  });

  group('поле ввода', () {
    late Directory dir;
    late AccountSession account;

    Future<void> show(WidgetTester tester) async {
      tester.view.physicalSize = const Size(700, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      dir = Directory.systemTemp.createTempSync('format');
      addTearDown(() => dir.deleteSync(recursive: true));
      account = AccountSession(
          store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));
      addTearDown(account.dispose);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: Composer(account: account, chatId: 7)))));
      await tester.pump();
    }

    final fields = find.byType(TextField);
    String text(WidgetTester tester, [int i = 0]) => tester.widget<TextField>(fields.at(i)).controller!.text;
    List<String> sent() => [for (final p in account.outbox.forChat(7)) p.text];

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool control = false, bool shift = false}) async {
      if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    Future<void> openBar(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('plus-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Форматирование'));
      await tester.pumpAndSettle();
    }

    void select(WidgetTester tester, int from, int to, [int i = 0]) =>
        tester.widget<TextField>(fields.at(i)).controller!.selection = TextSelection(baseOffset: from, extentOffset: to);

    testWidgets('Ctrl+B, Ctrl+I, Ctrl+E и Ctrl+Shift+S оформляют выделенное, уходит разметкой', (tester) async {
      await show(tester);
      await tester.enterText(fields, 'один два три пять');
      select(tester, 0, 4);
      await press(tester, LogicalKeyboardKey.keyB, control: true);
      select(tester, 5, 8);
      await press(tester, LogicalKeyboardKey.keyI, control: true);
      select(tester, 9, 12);
      await press(tester, LogicalKeyboardKey.keyE, control: true);
      select(tester, 13, 17);
      await press(tester, LogicalKeyboardKey.keyS, control: true, shift: true);
      expect(text(tester), 'один два три пять', reason: 'знаков разметки в поле нет');
      expect(account.drafts[7], '**один** __два__ `три` ||пять||');
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent(), ['**один** __два__ `три` ||пять||']);
      expect(text(tester), isEmpty);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('меню «+» открывает панель, Escape и крестик закрывают, отправка тоже', (tester) async {
      await show(tester);
      expect(find.byType(FormatBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('plus-button')));
      await tester.pumpAndSettle();
      expect(find.byType(UpMenu), findsOneWidget);
      tester.state<ComposerState>(find.byType(Composer)).escape();
      await tester.pumpAndSettle();
      expect(find.byType(UpMenu), findsNothing);

      await openBar(tester);
      expect(find.byType(UpMenu), findsNothing);
      await tester.tap(find.byKey(const ValueKey('fmt-close')));
      await tester.pumpAndSettle();
      expect(find.byType(FormatBar), findsNothing);

      await openBar(tester);
      await tester.tap(find.byKey(const ValueKey('fmt-b')));
      await tester.pump();
      await tester.enterText(fields, 'жирно');
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent(), ['**жирно**']);
      expect(find.byType(FormatBar), findsNothing);
    });

    testWidgets('блок кода: кнопка, перенос Enter, выход по пустой строке, отправка из строки ниже', (tester) async {
      await show(tester);
      await openBar(tester);
      await tester.enterText(fields, 'смотри');
      await tester.tap(find.byKey(const ValueKey('fmt-blk')));
      await tester.pumpAndSettle();
      // Строка с текстом, под ней пустой блок и строка после него
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.at(1), 'a = 1\n');
      await press(tester, LogicalKeyboardKey.enter);
      expect(text(tester, 1), 'a = 1', reason: 'пустая строка ушла вместе с выходом из блока');
      expect(sent(), isEmpty);
      await tester.enterText(fields.at(2), 'всё');
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent(), ['смотри\n```\na = 1\n```\nвсё']);
      expect(fields, findsOneWidget);
    });

    testWidgets('в блоке Enter не отправляет, Ctrl+Enter — отправляет; выделенное становится блоком', (tester) async {
      await show(tester);
      await openBar(tester);
      await tester.enterText(fields, 'а б в');
      select(tester, 2, 3);
      await tester.tap(find.byKey(const ValueKey('fmt-blk')));
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 3; i++) text(tester, i)], ['а', 'б', 'в']);
      await press(tester, LogicalKeyboardKey.enter);
      expect(sent(), isEmpty);
      await press(tester, LogicalKeyboardKey.enter, control: true);
      expect(sent(), ['а\n```\nб\n```\nв']);
    });

    testWidgets('та же кнопка возвращает блок строками; Backspace убирает пустой блок', (tester) async {
      await show(tester);
      await openBar(tester);
      await tester.enterText(fields, 'а б в');
      select(tester, 2, 3);
      await tester.tap(find.byKey(const ValueKey('fmt-blk')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fmt-blk')));
      await tester.pumpAndSettle();
      expect(fields, findsOneWidget);
      expect(text(tester), 'а\nб\nв');

      await tester.enterText(fields, '');
      await tester.tap(find.byKey(const ValueKey('fmt-blk')));
      await tester.pumpAndSettle();
      expect(fields, findsNWidgets(2));
      await press(tester, LogicalKeyboardKey.backspace);
      await tester.pumpAndSettle();
      expect(fields, findsOneWidget);
    });

    testWidgets('превью показывает набранное пузырём', (tester) async {
      await show(tester);
      await openBar(tester);
      await tester.tap(find.byKey(const ValueKey('fmt-prev')));
      await tester.pumpAndSettle();
      expect(find.text('Набранный текст появится здесь'), findsOneWidget);
      await tester.enterText(fields, 'привет');
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(PreviewBubble), matching: find.textContaining('привет', findRichText: true)), findsOneWidget);
    });

    testWidgets('черновик с блоком кода возвращается в поле частями', (tester) async {
      await show(tester);
      account.drafts[7] = '**тема**\n```\nx\n```';
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Composer(key: const ValueKey(2), account: account, chatId: 7))));
      await tester.pumpAndSettle();
      expect([for (var i = 0; i < 3; i++) text(tester, i)], ['тема', 'x', '']);
      expect(account.drafts[7], '**тема**\n```\nx\n```');
    });

    testWidgets('правка: оформление видно в поле, без изменений ничего не уходит', (tester) async {
      await show(tester);
      final conversation = Conversation(account, 7);
      addTearDown(conversation.dispose);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Composer(key: const ValueKey(3), account: account, chatId: 7, conversation: conversation))));
      conversation.setEditing(const Message({'id': 5, 'chat_id': 7, 'text': '**важно**  \n\n\n\nи `всё`', 'sent_at': 0}));
      await tester.pumpAndSettle();
      expect(text(tester), 'важно  \n\n\n\nи всё');
      await press(tester, LogicalKeyboardKey.enter);
      // Связи нет: правка с изменениями осталась бы в поле с уведомлением, без изменений — просто закрылась
      expect(conversation.editing, isNull);
      expect(text(tester), isEmpty);
    });

    testWidgets('длинный набор: поле не выше 120 точек, курсор остаётся виден', (tester) async {
      await show(tester);
      await tester.showKeyboard(fields);
      final lines = List.generate(12, (i) => 'строка $i').join('\n');
      tester.testTextInput.updateEditingValue(TextEditingValue(text: lines, selection: TextSelection.collapsed(offset: lines.length)));
      await tester.pumpAndSettle();
      final box = find.ancestor(of: fields, matching: find.byType(SingleChildScrollView)).first;
      expect(tester.getSize(box).height, 120);
      expect(tester.getBottomLeft(fields).dy, moreOrLessEquals(tester.getBottomLeft(box).dy, epsilon: 2), reason: 'прокручено к курсору');
    });
  });

  test('тегов ботов нет там, где разметка не рисуется', () {
    const html = '✅ <b>Проблема решена</b>\n<b>Событие:</b> <i>CPU &gt; 90%</i>';
    expect(bareText(html), '✅ Проблема решена\nСобытие: CPU > 90%');
    expect(previewText({'text': '<b>Хост:</b> <code>n1</code>'}), 'Хост: n1');
    expect(alertText({'text': '<a href="https://example.com">ссылка</a>'}), 'ссылка');
  });

  test('признак с сервера: 1 и true', () {
    expect([flag(1), flag(true), flag(0), flag(false), flag(null), flag('1')], [true, true, false, false, false, false]);
  });
}
