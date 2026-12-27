// Вход и живые события против настоящего сервера. Только локальный тестовый (tool/test_server.mjs):
//   CHAT_TEST_SERVER=127.0.0.1:3900 flutter test test/server_test.dart
// Без переменной пропускается. Боевой сервер сюда подставлять нельзя: тест создаёт учётные записи и пишет сообщения.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/conversation.dart';
import 'package:electron_messenger/core/format.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/core/server_address.dart';
import 'package:electron_messenger/core/socket.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

/// Прокладка между клиентом и сервером: позволяет оборвать связь, не трогая сам сервер.
class Proxy {
  Proxy._(this._server, this.target);
  final ServerSocket _server;
  final int target;
  final _open = <Socket>[];
  var down = false;

  static Future<Proxy> start(int target) async {
    final proxy = Proxy._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), target);
    proxy._server.listen((client) async {
      if (proxy.down) return client.destroy();
      final upstream = await Socket.connect('127.0.0.1', target);
      proxy._open.addAll([client, upstream]);
      client.listen(upstream.add, onDone: upstream.destroy, onError: (_) => upstream.destroy());
      upstream.listen(client.add, onDone: client.destroy, onError: (_) => client.destroy());
      // Ошибки записи в уже закрытое соединение после обрыва ожидаемы
      unawaited(client.done.catchError((_) {}));
      unawaited(upstream.done.catchError((_) {}));
    });
    return proxy;
  }

  int get port => _server.port;
  void cut() {
    down = true;
    for (final s in _open) {
      s.destroy();
    }
    _open.clear();
  }

  Future<void> close() async {
    cut();
    await _server.close();
  }
}

Future<void> until(bool Function() done, String what) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: what);
}

void main() {
  final target = Platform.environment['CHAT_TEST_SERVER'];
  if (target == null) {
    test('против сервера', () {}, skip: 'задайте CHAT_TEST_SERVER');
    return;
  }
  if (!target.startsWith('127.0.0.1:')) throw StateError('тест пишет в сервер: разрешён только локальный');

  final accounts = jsonDecode(File('.testdata/accounts.json').readAsStringSync()) as Map<String, dynamic>;
  final users = accounts['users'] as Map<String, dynamic>;
  final address = ServerAddress.parse(target);
  final api = ApiClient();
  late Directory dir;
  late Proxy proxy;
  final store = MemorySecretStore();
  final opened = <AccountSession>[];

  AccountSession session([MemorySecretStore? other]) {
    final s = AccountSession(
      store: other ?? store,
      cache: ChatCache(dir),
      system: const SystemInfo(name: 'test-computer', os: 'linux', osUser: 'test', osRelease: '1.0'),
      retryStep: const Duration(milliseconds: 100),
    );
    opened.add(s);
    return s;
  }

  void stop(AccountSession s) {
    opened.remove(s);
    s.dispose();
  }

  Future<String> tokenOf(String user, String password) async {
    final r = await api.send(address, 'POST', '/auth/login', body: {'username': user, 'password': password});
    // Частые повторы сервер ограничивает: тогда перезапустите тестовый сервер
    expect(r.map['token'], isNotNull, reason: 'вход $user: ${r.status} ${r.data}');
    return r.map['token'] as String;
  }

  // Один вход на все соединения: частые входы сервер ограничивает
  String? borisToken;
  Future<WebSocket> boris() async {
    final ws = await WebSocket.connect(address.socket(borisToken ??= await tokenOf('boris', users['boris'] as String)).toString());
    ws.listen((_) {});
    return ws;
  }

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('session');
    proxy = await Proxy.start(int.parse(target.split(':').last));
    // Личный чат Анны с Борисом: на новой тестовой базе его ещё нет
    final anna = await tokenOf('anna', users['anna'] as String);
    final people = (await api.send(address, 'GET', '/users', token: anna)).data as List;
    final other = people.cast<Map<String, dynamic>>().firstWhere((u) => u['username'] == 'boris');
    final chat = await api.send(address, 'POST', '/chats/direct', token: anna, body: {'user_id': other['id']});
    expect(chat.ok, isTrue, reason: '${chat.data}');
  });
  // Упавшая проверка не должна оставлять связь оборванной для следующих
  setUp(() => proxy.down = false);
  tearDownAll(() async {
    for (final s in [...opened]) {
      stop(s);
    }
    await proxy.close();
    await dir.delete(recursive: true);
  });

  String via() => '127.0.0.1:${proxy.port}';

  test('неверный пароль — ошибка сервера, входа нет', () async {
    final s = session(MemorySecretStore());
    await s.start();
    expect(s.phase, Phase.signedOut);
    expect(await s.login(via(), 'anna', 'не тот пароль'), isNotNull);
    expect(s.phase, Phase.signedOut);
    expect(await s.login('127.0.0.1:1', 'anna', 'x'), 'Не удалось подключиться к серверу');
  });

  test('вход, ключ устройства, живое сообщение и счётчик', () async {
    final s = session();
    await s.start();
    expect(await s.login(via(), 'anna', users['anna'] as String), isNull);
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty, 'подключение и список чатов');
    expect(jsonDecode(store.values['device_key']!), containsPair('server', via()));

    final chat = s.chats.firstWhere((c) => c.title(s.userId) == 'Борис');
    final before = chat.unread;
    final got = s.events.firstWhere((e) => e['type'] == 'message');
    final ws = await boris();
    final text = 'проверка ${DateTime.now().microsecondsSinceEpoch}';
    ws.add(jsonEncode({'type': 'message', 'chat_id': chat.id, 'text': text, 'client_id': 'test${DateTime.now().microsecondsSinceEpoch}'}));
    final event = await got.timeout(const Duration(seconds: 10));
    expect((event['message'] as Map)['text'], text);
    expect(s.chats.first.id, chat.id);
    expect(previewText(s.chats.first.lastMessage), text);
    expect(s.chats.first.unread, before + 1);
    // Собеседник удалил своё сообщение: строка списка перестраивается
    ws.add(jsonEncode({'type': 'delete_message', 'message_id': (event['message'] as Map)['id']}));
    await until(() => previewText(s.chats.firstWhere((c) => c.id == chat.id).lastMessage) != text, 'удаление дошло до списка');
    await ws.close();
    stop(s);
  });

  test('переписка: история, отправка, «печатает», правка, удаление, прочтение, очередь без связи', () async {
    final s = session();
    await s.start();
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty, 'подключение и список чатов');
    s.viewing = true;
    final chat = s.chats.firstWhere((c) => c.title(s.userId) == 'Борис');
    final ws = await boris();
    void say(Map<String, dynamic> event) => ws.add(jsonEncode(event));

    s.openChat(chat.id);
    final conversation = s.conversation!;
    await until(() => !conversation.loading, 'история загружена');
    // Непрочитанного с прошлых запусков больше страницы — чат открывается в глубине, как у человека
    if (conversation.hasMoreAfter) await conversation.loadLatest();
    expect(conversation.error, isNull);

    String stamp() => '${DateTime.now().microsecondsSinceEpoch}';
    final mine = 'моё ${stamp()}';
    s.sendText(chat.id, mine);
    await until(() => conversation.messages.any((m) => m.text == mine) && s.outbox.forChat(chat.id).isEmpty, 'своё сообщение принято');
    expect(conversation.messages.last.status, isNotNull);

    say({'type': 'typing', 'chat_id': chat.id});
    await until(() => s.typing[chat.id]?.containsKey('Борис') ?? false, '«печатает»');

    final theirs = 'ответ ${stamp()}';
    say({'type': 'message', 'chat_id': chat.id, 'text': theirs, 'client_id': 'test${stamp()}'});
    await until(() => conversation.messages.any((m) => m.text == theirs), 'чужое сообщение в открытой переписке');
    expect(s.typing[chat.id], isNull, reason: 'прислал — значит, уже не печатает');
    final id = conversation.messages.last.id;

    say({'type': 'edit_message', 'message_id': id, 'text': '$theirs!'});
    await until(() => conversation.messages.any((m) => m.id == id && m.text == '$theirs!' && m.edited), 'правка');
    say({'type': 'delete_message', 'message_id': id});
    await until(() => conversation.messages.any((m) => m.id == id && m.deleted), 'удаление');

    conversation.markRead(id);
    await until(() => s.chats.firstWhere((c) => c.id == chat.id).unread == 0, 'непрочитанных нет');

    // Обрыв: сообщение ждёт в очереди и уходит само, когда связь вернулась, — без дубля
    proxy.cut();
    await until(() => s.link != LinkState.online, 'обрыв замечен');
    final later = 'без связи ${stamp()}';
    s.sendText(chat.id, later);
    expect(s.outbox.forChat(chat.id), hasLength(1));
    proxy.down = false;
    await until(() => s.outbox.forChat(chat.id).isEmpty && conversation.messages.any((m) => m.text == later), 'ушло после переподключения');
    expect(conversation.messages.where((m) => m.text == later), hasLength(1));

    // Заново открытый чат берёт то же самое из истории сервера
    s.closeChat();
    s.openChat(chat.id);
    await until(() => !s.conversation!.loading, 'история заново');
    if (s.conversation!.hasMoreAfter) await s.conversation!.loadLatest();
    expect(s.conversation!.messages.where((m) => m.text == later), hasLength(1));

    await ws.close();
    stop(s);
  });

  test('действия: ответ, реакция, правка, закрепление, пересылка, «кто прочитал», переход вглубь истории', () async {
    final s = session();
    await s.start();
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty, 'подключение и список чатов');
    final chat = s.chats.firstWhere((c) => c.title(s.userId) == 'Борис');
    s.openChat(chat.id);
    final c = s.conversation!;
    await until(() => !c.loading, 'история загружена');
    if (c.hasMoreAfter) await c.loadLatest();
    String stamp() => '${DateTime.now().microsecondsSinceEpoch}';
    Message byText(String text) => c.messages.firstWhere((m) => m.text == text);
    Future<void> sent(String text) => until(() => c.messages.any((m) => m.text == text), 'сообщение «$text» на сервере');

    final first = 'начало ${stamp()}';
    s.sendText(chat.id, first);
    await sent(first);
    final id = byText(first).id;

    final answer = 'ответ ${stamp()}';
    s.sendText(chat.id, answer, extra: {'reply_to_id': id});
    await sent(answer);
    expect(byText(answer).replyTo, id);
    expect(byText(answer).json['reply_text'], first);

    s.react(id, '👍');
    await until(() => byText(first).reactions.length == 1, 'реакция появилась');
    expect(byText(first).reactions.single.users, {s.userId});
    s.react(id, '👍');
    await until(() => byText(first).reactions.isEmpty, 'повторное нажатие снимает');

    s.pin(id);
    await until(() => c.pins.any((p) => p['message_id'] == id), 'закреплено');
    s.editMessage(id, '$first!');
    await until(() => c.messages.any((m) => m.id == id && m.edited), 'исправлено');
    await until(() => c.pins.firstWhere((p) => p['message_id'] == id)['text'] == '$first!', 'плашка закреплённого обновилась');
    s.unpin(id);
    await until(() => c.pins.every((p) => p['message_id'] != id), 'откреплено');

    final forwarded = 'пересылаю ${stamp()}';
    s.sendText(chat.id, forwarded, extra: {
      'forward_data': {'user_id': s.userId, 'name': 'Анна', 'text': first, 'src': id}
    });
    await sent(forwarded);
    expect(byText(forwarded).forward?['name'], 'Анна');

    final info = await s.readInfo(id);
    expect(info?['chat_type'], 'direct');
    final people = await s.loadUsers();
    expect(people.any((u) => u['username'] == 'boris'), isTrue);
    final boriss = people.firstWhere((u) => u['username'] == 'boris');
    expect(await s.directChat((boriss['id'] as num).toInt()), chat.id);

    // Больше страницы истории: четыре соединения, чтобы не упереться в ограничение частоты
    final sockets = [for (var i = 0; i < 4; i++) await boris()];
    final marker = stamp();
    for (var i = 0; i < 60; i++) {
      sockets[i % 4].add(jsonEncode({'type': 'message', 'chat_id': chat.id, 'text': 'объём $marker $i', 'client_id': 'bulk$marker$i'}));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await until(() => c.messages.where((m) => m.text.startsWith('объём $marker')).length == 60, 'все 60 пришли');
    s.closeChat();
    s.openChat(chat.id);
    final again = s.conversation!;
    await until(() => !again.loading, 'история заново');
    if (again.hasMoreAfter) await again.loadLatest();
    if (!again.messages.any((m) => m.id == id)) {
      await again.jumpToMessage(id);
      expect(again.hasMoreAfter, isTrue, reason: 'показано окно вокруг сообщения, не конец чата');
    } else {
      await again.jumpToMessage(id);
    }
    expect(again.jumpId, id);
    expect(again.messages.any((m) => m.id == id), isTrue);
    await again.loadLatest();
    expect(again.hasMoreAfter, isFalse);
    expect(again.messages.last.text, startsWith('объём $marker'));

    for (final ws in sockets) {
      await ws.close();
    }
    stop(s);
  });

  test('поиск, упоминания, «кто поставил», частые смайлы и карточка ссылки', () async {
    final s = session();
    await s.start();
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty, 'подключение и список чатов');
    final chat = s.chats.firstWhere((c) => c.title(s.userId) == 'Борис');
    s.openChat(chat.id);
    final c = s.conversation!;
    await until(() => !c.loading, 'история загружена');
    if (c.hasMoreAfter) await c.loadLatest();

    // Карточка ссылки уходит вместе с сообщением; правкой её можно убрать
    final word = 'иголка${DateTime.now().microsecondsSinceEpoch}';
    s.sendText(chat.id, '$word https://example.com/x', extra: {
      'link_preview': {'url': 'https://example.com/x', 'title': 'Страница', 'site': 'example.com'}
    });
    await until(() => c.messages.any((m) => m.text.startsWith(word)), 'сообщение на сервере');
    final mine = c.messages.firstWhere((m) => m.text.startsWith(word));
    expect(mine.linkPreview?['title'], 'Страница');
    // Ищем до правки: после неё сервер на SQLite теряет из поиска слова, бывшие в тексте и раньше
    expect(await s.searchChat(chat.id, word), [mine.id]);
    expect(await s.searchChat(chat.id, 'такогословатутнет'), isEmpty);
    s.editMessage(mine.id, '$word без карточки', linkPreview: null, setPreview: true);
    await until(() => c.messages.any((m) => m.id == mine.id && m.edited), 'исправлено');
    expect(c.messages.firstWhere((m) => m.id == mine.id).linkPreview, isNull);

    // Внутренний адрес сервер не открывает — карточки нет и наружу он не ходит
    expect(await s.linkPreview('http://127.0.0.1:1/'), isNull);

    final ws = await boris();
    ws.add(jsonEncode({'type': 'message', 'chat_id': chat.id, 'text': '@anna глянь $word', 'client_id': 'mention$word'}));
    await until(() => c.messages.any((m) => m.text == '@anna глянь $word'), 'упоминание пришло');
    s.viewing = false;
    expect(await s.nextMention(chat.id), isNotNull);

    s.react(mine.id, '👍');
    await until(() => c.messages.any((m) => m.id == mine.id && m.reactions.isNotEmpty), 'реакция');
    final who = await s.reactionUsers(mine.id);
    expect([for (final p in (who!['👍'] as List).cast<Map<String, dynamic>>()) p['user_id']], [s.userId]);

    final before = s.frequentEmojis(3);
    s.trackEmoji('🦊');
    for (var i = 0; i < 5; i++) {
      s.trackEmoji('🦊');
    }
    expect(s.frequentEmojis(1), ['🦊'], reason: 'было $before');
    // Другое устройство того же человека получает тот же список с сервера
    final other = session(MemorySecretStore());
    await other.start();
    await other.login(via(), 'anna', users['anna'] as String);
    await until(() => other.frequentEmojis(1).firstOrNull == '🦊', 'частые смайлы пришли с сервера');

    await ws.close();
    stop(other);
    stop(s);
  });

  test('повторный запуск — без пароля, по сохранённому входу', () async {
    final s = session();
    await s.start();
    expect(s.phase, Phase.signedIn);
    await until(() => s.link == LinkState.online, 'подключение');
    stop(s);
  });

  test('токен испорчен — вход по ключу устройства, ключ при этом меняется', () async {
    final saved = jsonDecode(store.values['session']!) as Map<String, dynamic>;
    store.values['session'] = jsonEncode({...saved, 'token': 'not-a-token'});
    final oldKey = store.values['device_key'];
    final s = session();
    await s.start();
    await until(() => s.link == LinkState.online, 'вход по ключу');
    expect(s.session!.token, isNot('not-a-token'));
    expect(store.values['device_key'], isNot(oldKey));
    stop(s);
  });

  test('без связи — список из кэша; связь вернулась — подключается сам', () async {
    proxy.down = true;
    proxy.cut();
    final s = session();
    await s.start();
    expect(s.phase, Phase.signedIn);
    expect(s.chats, isNotEmpty);
    expect(s.link, LinkState.offline);
    proxy.down = false;
    await until(() => s.link == LinkState.online, 'подключение после появления связи');
    proxy.cut();
    await until(() => s.link != LinkState.online, 'обрыв замечен');
    proxy.down = false;
    await until(() => s.link == LinkState.online, 'переподключение');
    expect(s.phase, Phase.signedIn);
    stop(s);
  });

  test('выход по своей воле отзывает ключ устройства на сервере', () async {
    final s = session();
    await s.start();
    await until(() => s.link == LinkState.online, 'подключение');
    final key = (jsonDecode(store.values['device_key']!) as Map)['key'] as String;
    final id = store.values['device_id']!;
    await s.logout(intentional: true);
    expect(s.phase, Phase.signedOut);
    expect(store.values.keys, isNot(contains('session')));
    expect(store.values.keys, isNot(contains('device_key')));
    final again = await api.send(address, 'POST', '/auth/device-login', body: {'key': key, 'device': {'id': id, 'name': 'test'}});
    expect(again.status, 401);
  });

  test('временный пароль: пока не сменён, дальше не пускают; после смены — связь и ключ', () async {
    final admin = await tokenOf('admin', accounts['admin'] as String);
    final name = 'temp${DateTime.now().millisecondsSinceEpoch}';
    final created = await api.send(address, 'POST', '/users', token: admin, body: {'username': name, 'password': 'Temp-12345678', 'display_name': 'Временный'});
    expect(created.ok, isTrue, reason: '${created.data}');
    // Требование сменить пароль сервер ставит только начальному администратору: для проверки — прямо в тестовой базе
    final marked = await Process.run('sqlite3', ['.testdata/chat.db', "UPDATE users SET must_change_password = 1 WHERE username = '$name'"]);
    expect(marked.exitCode, 0, reason: '${marked.stderr}');
    final own = MemorySecretStore();
    final s = session(own);
    await s.start();
    expect(await s.login(via(), name, 'Temp-12345678'), isNull);
    expect(s.phase, Phase.passwordChange);
    expect(s.link, LinkState.offline);
    expect(await s.changePassword('не тот', 'New-12345678'), isNotNull);
    expect(await s.changePassword('Temp-12345678', 'New-12345678'), isNull);
    expect(s.phase, Phase.signedIn);
    await until(() => s.link == LinkState.online && own.values.containsKey('device_key'), 'связь и ключ устройства');
    await api.send(address, 'DELETE', '/users/${s.userId}', token: admin);
    await until(() => s.phase == Phase.signedOut, 'удалённую учётную запись выбрасывает');
  });

  test('пустой личный чат удаляется, чат с черновиком остаётся и после перезапуска', () async {
    final keys = MemorySecretStore();
    var s = session(keys);
    await s.start();
    expect(await s.login(via(), 'anna', users['anna'] as String), isNull);
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty, 'подключение и список чатов');
    final boris = s.chats.firstWhere((c) => c.title(s.userId) == 'Борис').id;
    final taken = {for (final c in s.chats) if (c.type == 'direct') (c.peer(s.userId)?['id'] as num?)?.toInt()};
    final people = (await s.request('GET', '/users')).data as List;
    final other = people.cast<Map<String, dynamic>>().map((u) => (u['id'] as num).toInt()).firstWhere((id) => id != s.userId && !taken.contains(id));

    final empty = (await s.directChat(other))!;
    s.openChat(empty);
    expect(s.findChat(empty), isNotNull);
    s.openChat(boris);
    await until(() => s.findChat(empty) == null, 'пустой чат убран');

    final kept = (await s.directChat(other))!;
    s.openChat(kept);
    s.drafts[kept] = 'недописанное';
    s.saveDrafts();
    s.openChat(boris);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(s.findChat(kept), isNotNull);

    stop(s);
    s = session(keys);
    await s.start();
    await until(() => s.link == LinkState.online && s.findChat(kept) != null, 'вход по ключу');
    await s.loadChats();
    expect(s.drafts[kept], 'недописанное');
    expect(s.findChat(kept), isNotNull);

    // Черновик стёрли и перезапустили — чат убирается при запуске
    s.drafts.remove(kept);
    s.saveDrafts();
    stop(s);
    s = session(keys);
    await s.start();
    await until(() => s.link == LinkState.online && s.chats.isNotEmpty && s.findChat(kept) == null, 'уборка при запуске');
    await s.logout(intentional: true);
    stop(s);
  });
}
