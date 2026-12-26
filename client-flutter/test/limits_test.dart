// Ограничения, связь и служебные сообщения: только чтение, счётчик без ответа, кэш переписки, догон после обрыва,
// повтор загрузки, разметка ботов и кнопки об устройстве. Без сервера.
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/markup.dart';
import 'package:electron_messenger/core/models.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:electron_messenger/ui/chat_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const me = 1;

Map<String, dynamic> message(int id, String text, {int sender = 2, Map<String, dynamic> extra = const {}}) =>
    {'id': id, 'chat_id': 7, 'sender_id': sender, 'sender_name': 'Борис', 'text': text, 'sent_at': 1700000000 + id * 100, ...extra};

class Fake extends AccountSession {
  Fake(Directory dir)
      : super(store: MemorySecretStore(), cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));

  var history = <Map<String, dynamic>>[];
  var offline = false;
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
    requests.add('$method $path');
    if (offline) return const ApiResult(0);
    if (path.startsWith('/messages/chat/')) {
      final after = int.tryParse(Uri.parse(path).queryParameters['after'] ?? '');
      return ApiResult(200, {
        'messages': [for (final m in history) if (after == null || m['id'] as int > after) m],
        'hasMore': false,
        'hasMoreAfter': false,
        'pins': const [],
      });
    }
    return const ApiResult(200, {'ok': true});
  }
}

void main() {
  late Directory dir;
  late Fake account;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('limits');
    account = Fake(dir)..history = [message(1, 'привет'), message(2, 'второе')];
  });
  tearDown(() {
    account.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Conversation> show(WidgetTester tester, Map<String, dynamic> chat) async {
    tester.view.physicalSize = const Size(700, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = Chat({'id': 7, 'type': 'direct', 'members': [{'id': me}, {'id': 2, 'display_name': 'Борис'}], ...chat});
    account.chats = [c];
    final conversation = Conversation(account, 7);
    addTearDown(conversation.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox.expand(child: ChatView(account: account, chat: c, conversation: conversation)))));
    await conversation.load();
    await tester.pump(const Duration(seconds: 2));
    return conversation;
  }

  testWidgets('только чтение и исчерпанный лимит заменяют поле плашкой, начатый лимит — подсказка', (tester) async {
    await show(tester, {'read_only': 1});
    expect(find.text('Доступно только для чтения'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await show(tester, {'dm_limit': {'used': 3, 'max': 3}});
    expect(find.textContaining('Больше писать нельзя'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await show(tester, {'dm_limit': {'used': 1, 'max': 3}});
    expect(find.textContaining('Без ответа: 1 из 3'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('не загрузилось — «Повторить»; после удачной загрузки виден хвост и без связи', (tester) async {
    account.offline = true;
    final conversation = await show(tester, {});
    expect(find.text('Не удалось загрузить переписку'), findsOneWidget);
    account.offline = false;
    await tester.tap(find.text('Повторить'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('второе', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    account.offline = true;
    final again = Conversation(account, 7)..showTail();
    expect(again.messages.map((m) => m.text), ['привет', 'второе']);
    await again.load();
    expect(again.messages.length, 2, reason: 'без связи хвост остаётся');
    again.dispose();
    expect(conversation.error, isNull);
    account.cache.flush();
    expect(File('${dir.path}/tails.json').readAsStringSync(), contains('второе'));
  });

  test('после обрыва показанное приводится к серверу: правка, удаление, реакция, новое', () async {
    final conversation = Conversation(account, 7);
    await conversation.load();
    account.history = [
      message(1, 'привет исправленный', extra: {'edited_at': 1}),
      message(2, '', extra: {'deleted': 1}),
      message(3, 'новое'),
    ];
    await conversation.catchUp();
    expect(conversation.messages.map((m) => (m.id, m.text, m.deleted)), [(1, 'привет исправленный', false), (2, '', true), (3, 'новое', false)]);
    conversation.dispose();
  });

  test('разметка ботов: только разрешённые теги, ссылка только http', () {
    final blocks = parseBot('<b>Сборка</b> <script>x</script> &lt;ok&gt;<br><a href="https://example.com/x" onclick="y">отчёт</a> <a href="javascript:alert(1)">плохо</a><blockquote><i>цитата</i></blockquote>');
    expect(blocks.length, 2);
    expect(blocks.first.runs.map((r) => r.text).join(), 'Сборка x <ok>\nотчёт плохо');
    expect(blocks.first.runs.first.bold, isTrue);
    expect([for (final r in blocks.first.runs) if (r.link != null) r.link], ['https://example.com/x']);
    expect(blocks.last.quote, isTrue);
    expect(blocks.last.runs.single.italic, isTrue);
  });

  testWidgets('кнопки об устройстве в служебном сообщении', (tester) async {
    account.history = [
      message(1, 'Вход с нового устройства', extra: {
        'actions': [
          {'id': 'confirm_device', 'label': 'Это я', 'device': 5},
          {'id': 'block_device', 'label': 'Заблокировать', 'device': 5},
        ]
      }),
      message(2, 'Вход с другого', extra: {
        'actions': [
          {'id': 'confirm_device', 'label': 'Это я', 'device': 6, 'state': 'confirmed'},
        ]
      }),
    ];
    await show(tester, {});
    expect(find.text('Подтверждено'), findsOneWidget);
    await tester.tap(find.text('Заблокировать'));
    await tester.pumpAndSettle();
    expect(account.requests, contains('POST /users/me/devices/5/block'));
    await tester.pump(const Duration(seconds: 3));
  });
}
