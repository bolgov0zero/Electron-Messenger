// «Высокая доступность»: новый компьютер входит по ключу профиля с диска, явный выход профиль снимает.
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/accounts.dart';
import 'package:electron_messenger/core/appearance.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/ha.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

const system = SystemInfo(name: 'test', os: 'win32', osUser: 'test', osRelease: '10.0');

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('ha'));
  tearDown(() => dir.delete(recursive: true));

  HaDisk disk() => HaDisk(Directory('${dir.path}/disk'), seal: (p) async => ('test', base64Encode(utf8.encode(p))), open: (kind, d) async => kind == 'test' ? utf8.decode(base64Decode(d)) : null);

  test('профиль сохраняет ключ и не отдаёт зашифрованный чужим компьютером', () async {
    final ha = disk();
    expect(await ha.load(), isNull);
    await ha.save(server: 'a:1', username: 'anna', profileKey: 'p1');
    await ha.save(server: 'a:2', username: 'anna', profileKey: 'p2');
    final profile = await ha.load();
    expect((profile!.server, profile.username, profile.key), ('a:2', 'anna', 'p2'));
    final foreign = HaDisk(ha.dir, seal: ha.seal, open: (_, _) async => null);
    expect((await foreign.load())!.key, isNull);
  });

  test('ключ, привязанный к компьютеру, переписывается в переезжающий при первом чтении', () async {
    String? opened(String kind, String d) => kind == 'test' || kind == haRoaming ? utf8.decode(base64Decode(d)) : null;
    final local = disk();
    await local.save(server: 'a:1', username: 'anna', profileKey: 'p1');
    final domain = HaDisk(local.dir, seal: (p) async => (haRoaming, base64Encode(utf8.encode(p))), open: (k, d) async => opened(k, d));
    expect((await domain.load())!.key, 'p1');
    final file = File('${local.dir.path}${Platform.pathSeparator}profile.json');
    final saved = jsonDecode(file.readAsStringSync()) as Map;
    expect(((saved['key'] as Map)['enc'], saved['server'], saved['username']), (haRoaming, 'a:1', 'anna'));
    // Адрес сервера переехал внутри зашифрованного вместе с ключом
    expect((await domain.load())!.server, 'a:1');
    // Компьютер вне домена переписывать не должен
    expect((await HaDisk(local.dir, seal: local.seal, open: (k, d) async => opened(k, d)).load())!.key, 'p1');
    expect(((jsonDecode(file.readAsStringSync()) as Map)['key'] as Map)['enc'], haRoaming);
  });

  test('подменой файла на диске ключ не выманить и чужой не подсунуть', () async {
    final ha = disk();
    await ha.save(server: 'a:1', username: 'anna', profileKey: 'p1');
    final file = File('${ha.dir.path}${Platform.pathSeparator}profile.json');
    Map<String, dynamic> saved() => jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    // Открытое поле с адресом подменили: ключ всё равно уйдёт только на свой сервер
    file.writeAsStringSync(jsonEncode({...saved(), 'server': 'evil:1'}));
    expect((await ha.load())!.server, 'a:1');
    // Незашифрованный ключ и ключ без адреса не принимаются
    for (final kind in ['plain', 'test']) {
      final data = kind == 'plain' ? 'чужой' : base64Encode(utf8.encode('чужой'));
      file.writeAsStringSync(jsonEncode({...saved(), 'key': {'enc': kind, 'data': data}}));
      expect((await ha.load())!.key, isNull);
    }
  });

  test('тёзка из другого домена берёт свою папку', () async {
    expect(haFolderName('ivanov', 'CORP', holder: null, sid: 'S-1'), 'ivanov');
    expect(haFolderName('ivanov', 'CORP', holder: 'S-1', sid: 'S-1'), 'ivanov');
    expect(haFolderName('ivanov', 'BRANCH', holder: 'S-1', sid: 'S-2'), 'ivanov.BRANCH');
    expect(haFolderName('ivanov', 'HOME-PC', holder: 'S-1'), 'ivanov.HOME-PC');
    final ha = HaDisk(Directory('${dir.path}/owned'), seal: disk().seal, open: disk().open, owner: 'S-1');
    await ha.save(server: 'a:1', username: 'anna', profileKey: 'p1');
    expect(haOwnerFile(ha.dir).readAsStringSync(), 'S-1');
    // Выход стирает профиль, но папка остаётся занятой
    await ha.clear();
    expect(haOwnerFile(ha.dir).existsSync(), isTrue);
  });

  test('вход по ключу профиля и выход', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    const user = {'id': 1, 'username': 'anna', 'display_name': 'Анна'};
    final asked = <String, Map<String, dynamic>>{};
    server.listen((request) async {
      final path = request.uri.path.replaceFirst('/api', '');
      final body = await utf8.decoder.bind(request).join();
      if (body.isNotEmpty) asked[path] = jsonDecode(body) as Map<String, dynamic>;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(path == '/auth/device-register' ? {'token': 't', 'user': user, 'device_key': 'k'} : <String, dynamic>{}));
      await request.response.close();
    });
    final address = '127.0.0.1:${server.port}';
    final ha = disk();
    await ha.save(server: address, username: 'anna', profileKey: 'profile-key');
    final store = MemorySecretStore();
    final s = AccountSession(store: store, cache: ChatCache(dir), system: system)..ha = ha;
    await s.start();
    expect((s.phase, s.session?.token, s.lastUsername), (Phase.signedIn, 't', 'anna'));
    expect(asked['/auth/device-register']!['profile_key'], 'profile-key');
    expect((asked['/auth/device-register']!['device'] as Map)['ha'], true);
    expect((jsonDecode(store.values['device_key']!) as Map)['key'], 'k');

    await s.logout(intentional: true);
    expect(await ha.load(), isNull);
    s.dispose();
    await server.close(force: true);
  });

  test('в режиме одна учётная запись, остальные в списке сохраняются', () async {
    final file = File('${dir.path}/accounts.json')..writeAsStringSync(jsonEncode({'accounts': [{'id': 'main'}, {'id': 'x1'}], 'active': 'x1'}));
    final accounts = Accounts(dir: dir, single: true, create: (folder) => AccountSession(store: MemorySecretStore(), cache: ChatCache(folder), system: system));
    await accounts.load();
    accounts.add();
    expect(accounts.current.id, 'main');
    expect(accounts.entries.map((e) => e.id), ['main']);
    expect((jsonDecode(file.readAsStringSync()) as Map)['accounts'], hasLength(2));
  });

  test('оформление едет за человеком в формате прежнего клиента', () {
    final local = File('${dir.path}/appearance.json'), roaming = File('${dir.path}/disk/app-settings.json');
    Appearance(local, roaming).change(theme: ThemeChoice.navy, textSize: 'large', scale: 90);
    expect((jsonDecode(roaming.readAsStringSync()) as Map)['fontSize'], 'large');
    final other = Appearance(File('${dir.path}/other.json'), roaming);
    expect((other.theme, other.textSize, other.scale), (ThemeChoice.navy, 'large', 90));
  });
}
