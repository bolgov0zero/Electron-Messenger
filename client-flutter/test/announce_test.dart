// Окно объявлений: комната с темами в получателях такая же квадратная, как в списке чатов.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/announce.dart';
import 'package:electron_messenger/ui/design/avatar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Session extends AccountSession {
  _Session(Directory dir)
      : super(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));

  @override
  Future<ApiResult> request(String method, String path, [Object? body]) async => const ApiResult(200, {
        'chats': [
          {'id': 1, 'type': 'room', 'name': 'С темами', 'has_topics': true},
          {'id': 2, 'type': 'room', 'name': 'Без тем', 'has_topics': false},
          // чужая комната: среди своих чатов её нет, признак только от сервера
          {'id': 3, 'type': 'room', 'name': 'Чужая с темами', 'has_topics': true},
          // сервер постарше признака не присылает: выручают свои чаты
          {'id': 4, 'type': 'room', 'name': 'Старый сервер'},
        ],
      });
}

void main() {
  testWidgets('комната с темами квадратная, без тем — круглая', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Шрифт тестов шире настоящего: переполнения строк здесь ни о чём не говорят
    final report = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) report?.call(d);
    };
    final dir = Directory.systemTemp.createTempSync('announce');
    final account = _Session(dir)
      ..chats = [
        const Chat({'id': 1, 'type': 'room', 'name': 'С темами', 'has_topics': true}),
        const Chat({'id': 2, 'type': 'room', 'name': 'Без тем'}),
        const Chat({'id': 4, 'type': 'room', 'name': 'Старый сервер', 'has_topics': true}),
      ];
    addTearDown(() {
      account.dispose();
      dir.deleteSync(recursive: true);
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) => TextButton(onPressed: () => announceDialog(context, account), child: const Text('открыть')))),
    ));
    await tester.tap(find.text('открыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбранные'));
    await tester.pumpAndSettle();

    double? radius(String name) => tester.widget<Avatar>(find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first, matching: find.byType(Avatar))).radius;
    expect(radius('С темами'), 12);
    expect(radius('Без тем'), isNull);
    expect(radius('Чужая с темами'), 12);
    expect(radius('Старый сервер'), 12);
    FlutterError.onError = report;
  });
}
