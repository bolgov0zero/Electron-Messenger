import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/accounts.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  final stores = <String, MemorySecretStore>{};

  Accounts make() => Accounts(
        dir: dir,
        create: (folder) => AccountSession(
          store: stores.putIfAbsent(folder.path, MemorySecretStore.new),
          cache: ChatCache(folder),
          system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'),
        ),
      );

  setUp(() => dir = Directory.systemTemp.createTempSync('accounts'));
  tearDown(() {
    stores.clear();
    dir.deleteSync(recursive: true);
  });

  test('первая запись лежит в самой папке данных; добавление можно отменить', () async {
    final accounts = make();
    await accounts.load();
    expect(accounts.entries.single.id, 'main');
    expect(stores.keys, [dir.path], reason: 'вход, сделанный до нескольких записей, не теряется');

    accounts.add();
    final added = accounts.current;
    expect(added.pending, isTrue);
    expect(accounts.listed.map((e) => e.id), ['main'], reason: 'невошедшей записи на полосе нет');
    accounts.add();
    expect(accounts.entries.length, 2, reason: 'вторая незаполненная запись не заводится');

    accounts.cancelAdd();
    expect(accounts.current.id, 'main');
    expect(accounts.entries.length, 1);
  });

  test('«смотрит» только открытая запись и только пока окно в фокусе', () async {
    final accounts = make();
    await accounts.load();
    final first = accounts.current.session;
    accounts.add();
    final second = accounts.current.session;
    expect((first.viewing, second.viewing), (false, true));
    accounts.focused = false;
    expect((first.viewing, second.viewing), (false, false));
    accounts.focused = true;
    accounts.select('main');
    expect((first.viewing, second.viewing), (true, false));
  });

  test('сохранённые записи и открытая из них восстанавливаются', () async {
    File('${dir.path}/accounts.json').writeAsStringSync('{"accounts":[{"id":"main","meta":{"name":"Анна"}},{"id":"a1","meta":{"name":"Борис"}}],"active":"a1"}');
    final accounts = make();
    await accounts.load();
    expect(accounts.listed.map((e) => e.meta!['name']), ['Анна', 'Борис']);
    expect(accounts.current.id, 'a1');
    accounts.select('main');
    expect(File('${dir.path}/accounts.json').readAsStringSync(), contains('"active":"main"'));
  });

  test('выход из одной из двух записей убирает её и открывает оставшуюся; из единственной — окно входа', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{}');
      await request.response.close();
    });
    final address = '127.0.0.1:${server.port}';
    Directory folder(String id) => id == 'main' ? dir : Directory('${dir.path}${Platform.pathSeparator}acc-$id');
    for (final (id, name) in [('main', 'Анна'), ('a1', 'Борис')]) {
      final user = {'id': name.length, 'username': name, 'display_name': name};
      await stores.putIfAbsent(folder(id).path, MemorySecretStore.new).write('session', jsonEncode({'server': address, 'token': 't', 'user': user}));
    }
    File('${dir.path}/accounts.json').writeAsStringSync('{"accounts":[{"id":"main"},{"id":"a1"}],"active":"a1"}');
    final accounts = make();
    await accounts.load();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final gone = accounts.current.session;
    await gone.logout(intentional: true);
    expect(accounts.entries.map((e) => e.id), ['main']);
    expect(accounts.current.id, 'main');
    expect(File('${dir.path}/accounts.json').readAsStringSync(), isNot(contains('a1')));

    await accounts.current.session.logout(intentional: true);
    expect(accounts.entries.map((e) => e.id), ['main'], reason: 'единственная запись остаётся с окном входа');
    expect(accounts.current.session.phase, Phase.signedOut);

    // Убранная запись освобождается чуть позже
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    accounts.current.session.dispose();
    await server.close(force: true);
  });
}
