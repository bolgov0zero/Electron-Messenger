// Правый клик по сообщению открывает меню и не оставляет выделенным слово под указателем.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/message_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('правый клик не выделяет слово и не сбивает своё выделение меню', (tester) async {
    final dir = Directory.systemTemp.createTempSync('selection');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = AccountSession(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 't', os: 'linux', osUser: 't', osRelease: '1.0'));
    final asked = <String?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MessageRow(
          account: account,
          message: const Message({'id': 1, 'chat_id': 7, 'sender_id': 2, 'sender_name': 'Репин', 'sent_at': 1000, 'text': 'У меня печальная новость господа'}),
          mine: false,
          first: true,
          tail: true,
          group: true,
          mentions: const {},
          actions: MessageActions(
              menu: (_, selected) => asked.add(selected), reply: (_) {}, react: (_, _) {}, jump: (_) {}, link: (_) {}, mention: (_) {}, device: (_, _) {}, open: (_, _) {}),
        ),
      ),
    ));
    final text = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('печальная'));
    List<TextSelection> marked() => [for (final s in tester.renderObject<RenderParagraph>(text).selections) if (!s.isCollapsed) s];

    Future<void> rightClick() async {
      await tester.tapAt(tester.getTopLeft(text) + const Offset(30, 8), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
    }

    await rightClick();
    expect(marked(), isEmpty);
    await rightClick();
    expect([for (final s in asked) s ?? ''], ['', ''], reason: '«Цитировать» без своего выделения не предлагается');
    account.dispose();
  }, variant: TargetPlatformVariant.desktop());
}
