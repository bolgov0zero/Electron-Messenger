// Выход из учётной записи во время продления токена: не должно ни падать, ни возвращать вход обратно.
// Сервер подставной и отвечает на продление с задержкой.
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/account_session.dart';
import 'package:electron_messenger/core/chat_cache.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:electron_messenger/platform/system_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final withKey in [true, false]) {
    test('выход посреди продления токена (${withKey ? 'по ключу устройства' : 'по действующему токену'})', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      const user = {'id': 1, 'username': 'anna', 'display_name': 'Анна'};
      server.listen((request) async {
        final path = request.uri.path;
        final slow = path.endsWith('/auth/device-login') || path.endsWith('/auth/refresh');
        if (slow) await Future<void>.delayed(const Duration(milliseconds: 150));
        request.response.statusCode = path.startsWith('/api/') ? 200 : 404;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(slow ? {'token': 'new', 'user': user, 'device_key': 'next'} : <String, dynamic>{}));
        await request.response.close();
      });
      final address = '127.0.0.1:${server.port}';
      final dir = Directory.systemTemp.createTempSync('session');
      final store = MemorySecretStore();
      await store.write('session', jsonEncode({'server': address, 'token': 'old', 'user': user}));
      if (withKey) await store.write('device_key', jsonEncode({'server': address, 'key': 'first'}));
      final s = AccountSession(store: store, cache: ChatCache(dir), system: const SystemInfo(name: 'test', os: 'linux', osUser: 'test', osRelease: '1.0'));
      await s.start();
      expect(s.phase, Phase.signedIn);

      final refresh = s.refreshToken();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await s.logout(intentional: true);
      expect(await refresh, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(s.phase, Phase.signedOut);
      expect(store.values.keys, isNot(contains('session')));
      expect(store.values.keys, isNot(contains('device_key')));

      s.dispose();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
  }
}
