import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/appearance.dart';
import 'package:electron_messenger/core/electron_import.dart';
import 'package:electron_messenger/core/format.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webcrypto/webcrypto.dart';

Future<Uint8List> cbc(String text, String password, int iterations, {String tag = 'v10'}) async {
  final secret = await Pbkdf2SecretKey.importRawKey(utf8.encode(password));
  final key = await AesCbcSecretKey.importRawKey(await secret.deriveBits(128, Hash.sha1, utf8.encode('saltysalt'), iterations));
  return Uint8List.fromList([...ascii.encode(tag), ...await key.encryptBytes(utf8.encode(text), List.filled(16, 0x20))]);
}

void main() {
  test('адрес сервера из имени установщика', () {
    expect(presetServerAddress('192.168.1.2-3000\r\n'), '192.168.1.2:3000');
    expect(presetServerAddress('chat.example.ru'), 'chat.example.ru');
    expect(presetServerAddress('  '), isNull);
  });

  test('файлы Chromium открываются своим паролем и не открываются чужим', () async {
    final data = await cbc('привет', 'secret', 1003);
    expect(await decryptChromiumCbc(data, 'secret', 1003), 'привет');
    expect(await decryptChromiumCbc(data, 'other', 1003), isNot('привет'));
    final raw = Uint8List.fromList(List.generate(32, (i) => i));
    final iv = Uint8List(12);
    final sealed = await (await AesGcmSecretKey.importRawKey(raw)).encryptBytes(utf8.encode('ключ'), iv);
    expect(await decryptChromiumGcm(Uint8List.fromList([...ascii.encode('v10'), ...iv, ...sealed]), raw), 'ключ');
    expect(await decryptChromiumGcm(Uint8List.fromList(utf8.encode('v10 мусор')), raw), isNull);
  });

  group('перенос', () {
    late Directory root, from, to;
    final stores = <String, MemorySecretStore>{};
    SecretStore store(Directory folder) => stores.putIfAbsent(folder.path, MemorySecretStore.new);
    Future<bool> run() => importElectron(from: from, to: to, decrypt: (d) => decryptChromiumCbc(d, 'pw', 1), store: store);
    File old(String name) => File('${from.path}/$name');

    setUp(() async {
      stores.clear();
      root = await Directory.systemTemp.createTemp('import');
      from = await Directory('${root.path}/Electron').create();
      to = Directory('${root.path}/new');
      old('accounts.json').writeAsStringSync(jsonEncode({
        'accounts': [
          {'id': 'main', 'meta': {'server': 'a:1', 'userId': 3, 'name': 'Анна'}},
          {'id': 'x1', 'partition': 'persist:x1', 'meta': {'server': 'b:2', 'userId': 7}},
          {'id': '../evil'},
        ],
        'active': 'x1',
      }));
      old('session.bin').writeAsBytesSync(await cbc(jsonEncode({'server': 'a:1', 'token': 't1', 'user': {'id': 3, 'username': 'anna'}}), 'pw', 1));
      old('session.x1.bin').writeAsBytesSync(await cbc(jsonEncode({'server': 'b:2', 'token': 't2', 'user': {'id': 7, 'username': 'b'}}), 'pw', 1));
      old('device_key.bin').writeAsBytesSync(await cbc(jsonEncode({'server': 'a:1', 'key': 'k1'}), 'pw', 1));
      old('secret_device.bin').writeAsBytesSync(await cbc('dev-1', 'pw', 1));
      old('secret_keys.bin').writeAsBytesSync(await cbc(jsonEncode({'keys': {'5': 'AAAA'}, 'hidden': [], 'pending': {}}), 'pw', 1));
      old('secret_keys.x1.bin').writeAsStringSync(jsonEncode({'9': 'BBBB'}));
      old('app-settings.json').writeAsStringSync(jsonEncode({'theme': 'navy', 'accent': 'blue', 'fontSize': 'large', 'uiScale': 75}));
    });

    tearDown(() => root.delete(recursive: true));

    test('переносит обе записи, ключи и оформление, чужие пути пропускает', () async {
      expect(await run(), isTrue);
      final main = stores[to.path]!.values, second = stores['${to.path}${Platform.pathSeparator}acc-x1']!.values;
      expect(stores.length, 2);
      expect((jsonDecode(main['session']!) as Map)['token'], 't1');
      expect((jsonDecode(main['device_key']!) as Map)['key'], 'k1');
      expect((main['device_id'], second['device_id']), ('dev-1', 'dev-1'));
      expect((jsonDecode(main['last']!) as Map)['username'], 'anna');
      expect((jsonDecode(main['secret_keys_3']!) as Map)['keys'], {'5': 'AAAA'});
      expect((jsonDecode(second['secret_keys_7']!) as Map)['keys'], {'9': 'BBBB'});
      final list = jsonDecode(File('${to.path}/accounts.json').readAsStringSync()) as Map;
      expect(((list['accounts'] as List).length, list['active']), (2, 'x1'));
      expect(jsonDecode(File('${to.path}/appearance.json').readAsStringSync()), {'theme': 'navy', 'accent': 'blue', 'textSize': 'large', 'scale': 80});
      expect((old('device_key.bin').existsSync(), old('device_key.bin.moved').existsSync()), (false, true));
      // Повторный запуск ничего не трогает
      expect(await run(), isFalse);
    });

    test('выбранное в прежнем клиенте переезжает: модули, акцент, узор, панель, папка, звук', () async {
      // Образец базы Chromium — у главной записи и у второй (в её разделе профиля)
      for (final place in ['', '/Partitions/acc-x1']) {
        final dir = await Directory('${from.path}$place/Local Storage/leveldb').create(recursive: true);
        for (final file in Directory('test/fixtures/localstorage').listSync().whereType<File>()) {
          file.copySync('${dir.path}/${file.uri.pathSegments.last}');
        }
      }
      old('accounts.json').writeAsStringSync(jsonEncode({
        'accounts': [
          {'id': 'main'},
          {'id': 'x1', 'partition': 'persist:acc-x1'},
        ],
        'active': 'x1',
      }));
      old('session.x1.bin').writeAsBytesSync(await cbc(
          jsonEncode({'server': 'server', 'token': 't2', 'user': {'id': 7, 'username': 'b'}, 'settings': {'soundEnabled': false, 'spacesRail': true}}), 'pw', 1));
      expect(await run(), isTrue);

      Map<String, dynamic> read(String path) => jsonDecode(File('${to.path}/$path').readAsStringSync()) as Map<String, dynamic>;
      expect(read('ui.json'), {'module-gif': true, 'chatFilter': 'unread'});
      expect(read('acc-x1/ui.json'), {'module-gif': true, 'chatFilter': 'unread', 'folder': 12, 'sound': false, 'spacesRail': true});
      expect(read('acc-x1/emoji-7.json')['tone'], 2);
      final look = Appearance(File('${to.path}/appearance.json'));
      expect((look.theme, look.accent, look.pattern, look.patternLevel, look.hideSidebar), (ThemeChoice.navy, 'amber', 'pets', 3, true));
      expect(read('voice.json'), {'speed': 1.5});
      expect(read('calls.json'), {'udp': true});
    });

    test('без пароля системы ничего не создаётся и перенос повторится', () async {
      expect(await importElectron(from: from, to: to, decrypt: (_) async => null, store: store), isFalse);
      expect(File('${to.path}/accounts.json').existsSync(), isFalse);
      expect(old('device_key.bin').existsSync(), isTrue);
    });
  });
}
