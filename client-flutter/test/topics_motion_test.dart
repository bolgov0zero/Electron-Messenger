// Переход к темам комнаты: каждый из четырёх видов открывает темы и возвращает список. Без сервера.
import 'dart:io';

import 'package:electron_messenger/core/appearance.dart';
import 'package:electron_messenger/ui/design/tokens.dart';
import 'package:electron_messenger/ui/settings/panes.dart';
import 'package:electron_messenger/ui/nav.dart';
import 'package:electron_messenger/ui/sidebar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'sidebar_test.dart' as sidebar;

void main() {
  late Directory dir;
  late sidebar.Fake account;

  Future<void> show(WidgetTester tester, TopicsMotion motion) async {
    appearance = Appearance()..topicsMotion = motion;
    addTearDown(() => appearance = Appearance());
    tester.view.physicalSize = const Size(376, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dir = Directory.systemTemp.createTempSync('motion');
    addTearDown(() => dir.deleteSync(recursive: true));
    account = sidebar.Fake(dir);
    addTearDown(account.dispose);
    await account.loadTopics(10);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => AppearanceScope(child: child!),
        home: Scaffold(body: ListenableBuilder(listenable: account, builder: (_, _) => Sidebar(account: account)))));
    await tester.pump();
  }

  Finder words(String text) => find.textContaining(text, findRichText: true);

  for (final motion in TopicsMotion.values) {
    testWidgets('${motion.label}: комната открывает темы, тема — переписку, повтор и «назад» закрывают', (tester) async {
      await show(tester, motion);
      await tester.tap(find.text('Проект'));
      // Середина перехода: без ошибок разметки
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(account.activeRoom, 10);
      expect(find.text('Дизайн'), findsOneWidget);
      expect(words('Общее'), findsOneWidget);

      await tester.tap(find.text('Дизайн'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(account.conversation?.chatId, 21);
      await tester.pumpAndSettle();

      switch (motion) {
        case TopicsMotion.slide || TopicsMotion.cascade:
          expect(find.text('Поиск чатов...'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('room-back')));
        case TopicsMotion.unfold:
          await tester.tap(find.text('Проект'));
        case TopicsMotion.column:
          // Колонка: подписи разделов не видны, назад можно и кнопкой поиска
          expect(find.byKey(const ValueKey('search-collapsed')), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('search-collapsed')));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(account.activeRoom, isNull);
      expect(find.text('Дизайн'), findsNothing);
      expect(find.text('Поиск чатов...'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('«Внешний вид»: в широком окне образец справа, переход выбирается и показывается, сброс возвращает «Сдвиг»', (tester) async {
    appearance = Appearance();
    addTearDown(() => appearance = Appearance());
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dir = Directory.systemTemp.createTempSync('pane');
    addTearDown(() => dir.deleteSync(recursive: true));
    account = sidebar.Fake(dir);
    addTearDown(account.dispose);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => AppearanceScope(child: child!),
        home: Scaffold(body: SettingsPane(account: account, section: SettingsSection.appearance))));
    await tester.pump();
    expect(tester.getTopLeft(find.text('Переписка')).dx, greaterThan(500));

    for (final motion in TopicsMotion.values.reversed) {
      final card = find.byKey(ValueKey('topics-${motion.name}'));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pump();
      expect(appearance.topicsMotion, motion);
      await tester.tap(find.byKey(const ValueKey('preview-toggle')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    }

    appearance.change(topicsMotion: TopicsMotion.column, accent: 'plum');
    await tester.tap(find.byKey(const ValueKey('appearance-reset')));
    await tester.pump();
    expect((appearance.topicsMotion, appearance.accent), (TopicsMotion.slide, 'teal'));
  });

  test('выбранный переход сохраняется', () {
    final dir = Directory.systemTemp.createTempSync('look');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/appearance.json');
    Appearance(file).change(topicsMotion: TopicsMotion.cascade);
    expect(Appearance(file).topicsMotion, TopicsMotion.cascade);
    file.writeAsStringSync('{"topicsMotion":"неизвестный"}');
    expect(Appearance(file).topicsMotion, TopicsMotion.slide);
  });
}
