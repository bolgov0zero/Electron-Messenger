// Проверка на машине, где работал нынешний клиент с тестовой учётной записью: читается ли то, что он сохранил.
//   PROBE_ELECTRON_DATA=<папка профиля клиента> [PROBE_SERVER=http://127.0.0.1:3900] flutter test tool/electron_session_test.dart
// Пароли, ключи и токены не печатаются.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:electron_messenger/core/electron_safe_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('сохранённое клиентом на Electron читается', () async {
    final dir = Platform.environment['PROBE_ELECTRON_DATA']!;
    late final Future<String> Function(Uint8List) decrypt;
    if (Platform.isWindows) {
      final key = windowsStorageKey(dir);
      print('PROBE_SESSION ключ из Local State расшифрован DPAPI, ${key.length * 8} бит');
      decrypt = (data) => decryptWindowsStorage(data, key);
    } else {
      Uint8List? password;
      for (final name in ['Electron', 'electron']) {
        password = await keyringPassword(name);
        if (password != null) {
          print('PROBE_SESSION запись в связке ключей: application=$name');
          break;
        }
      }
      expect(password, isNotNull, reason: 'нет записи в связке ключей');
      decrypt = (data) => decryptSafeStorage(data, password!);
    }

    final plain = <String, String>{};
    for (final file in ['session.bin', 'device_key.bin', 'secret_device.bin', 'secret_keys.bin']) {
      final f = File('$dir/$file');
      if (!f.existsSync()) {
        print('PROBE_SESSION $file: файла нет');
        continue;
      }
      plain[file] = await decrypt(f.readAsBytesSync());
      print('PROBE_SESSION $file: расшифрован, ${plain[file]!.length} знаков');
    }

    final session = jsonDecode(plain['session.bin']!) as Map<String, dynamic>;
    final user = session['user'] as Map<String, dynamic>;
    print('PROBE_SESSION поля: ${session.keys.join(', ')}; сервер ${session['server']}, пользователь ${user['username']}');
    expect(plain['secret_device.bin'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    // Если в файл ключей секретных чатов записана пробная метка, она должна читаться
    final marker = Platform.environment['PROBE_SECRET_MARKER'];
    if (marker != null) {
      expect(plain['secret_keys.bin'], contains(marker));
      print('PROBE_SESSION secret_keys.bin: пробная метка прочитана');
    }

    final server = Platform.environment['PROBE_SERVER'];
    if (server == null) return;
    // Главное: токеном из файла можно работать с сервером без повторного входа
    final client = HttpClient();
    Future<int> get(String token) async {
      final request = await client.getUrl(Uri.parse('$server/api/chats'));
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    final ok = await get(session['token'] as String), bad = await get('not-a-token');
    print('PROBE_SESSION запрос чатов с токеном из файла: $ok, с выдуманным: $bad');
    client.close();
    expect(ok, 200);
    expect(bad, isNot(200));
  });
}
