// Прокрутка ленты от последнего сообщения вверх: колесом и трекпадом. Без сервера.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/chat_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class Fake extends AccountSession {
  Fake(Directory dir)
      : super(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0')) {
    chats = [
      Chat({'id': 2, 'type': 'direct', 'members': [{'id': 1}, {'id': 2, 'display_name': 'Борис'}]}),
    ];
  }

  @override
  Session? get session => Session.fromJson({
        'token': 't',
        'server': '127.0.0.1:1',
        'user': {'id': 1, 'username': 'anna', 'display_name': 'Анна'}
      });

  @override
  int get userId => 1;

  final sent = <Map<String, dynamic>>[];

  @override
  bool send(Map<String, dynamic> message) {
    sent.add(message);
    return true;
  }

  @override
  Future<ApiResult> request(String method, String path, [Object? body]) async {
    if (path.startsWith('/messages/chat/')) {
      return ApiResult(200, {
        'messages': [
          for (var i = 1; i <= 60; i++)
            {'id': i, 'chat_id': 2, 'sender_id': 2, 'sender_name': 'Борис', 'text': 'сообщение номер $i', 'sent_at': 1700000000 + i * 600, 'deleted': 0},
        ],
        'hasMore': false,
        'hasMoreAfter': false,
        'pins': [],
      });
    }
    return const ApiResult(200, {'ok': true});
  }
}

void main() {
  Future<ScrollPosition> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(700, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('feed_scroll');
    addTearDown(() => dir.deleteSync(recursive: true));
    final account = Fake(dir);
    addTearDown(account.dispose);
    account.openChat(2);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox.expand(
                child: ListenableBuilder(
                    listenable: account,
                    builder: (_, _) => ChatView(account: account, chat: account.findChat(2)!, conversation: account.conversation!))))));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first).position;
    expect(position.viewportDimension, greaterThan(400));
    expect(position.pixels, position.maxScrollExtent, reason: 'переписка открывается на последнем сообщении');
    return position;
  }

  testWidgets('пришедшее при окне в фоне помечается прочитанным, когда в окно вернулись', (tester) async {
    await open(tester);
    final account = tester.widget<ChatView>(find.byType(ChatView)).account as Fake;
    List<Object?> read() => [for (final m in account.sent) if (m['type'] == 'read') m['up_to']];
    expect(read().last, 60);
    account.viewing = false;
    account.onServerEvent({
      'type': 'message',
      'message': {'id': 61, 'chat_id': 2, 'sender_id': 2, 'sender_name': 'Борис', 'text': 'пока вас не было', 'sent_at': 1700040000, 'deleted': 0},
    });
    await tester.pumpAndSettle();
    expect(read().last, 60, reason: 'в фоне не читаем');
    expect(account.unreadTotal, 1);
    account.viewing = true;
    await tester.pumpAndSettle();
    expect(read().last, 61);
    expect(account.unreadTotal, 0);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('колесо мыши уводит вверх от последнего сообщения и малыми шагами', (tester) async {
    final position = await open(tester);
    final start = position.pixels;
    final at = tester.getCenter(find.byType(CustomScrollView));
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    for (var i = 0; i < 8; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pumpAndSettle();
    expect(start - position.pixels, greaterThanOrEqualTo(150));
  });

  testWidgets('жест трекпада не обрывается у нижнего края', (tester) async {
    final position = await open(tester);
    final start = position.pixels;
    final at = tester.getCenter(find.byType(CustomScrollView));
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(at);
    for (var i = 1; i <= 20; i++) {
      await pad.panZoomUpdate(at, pan: Offset(0, i * 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(start - position.pixels, greaterThanOrEqualTo(150));
  });
}
