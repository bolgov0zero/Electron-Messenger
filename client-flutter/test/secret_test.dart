import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/api.dart';
import 'package:electron_messenger/core/secret_chats.dart';
import 'package:electron_messenger/core/secret_crypto.dart';
import 'package:electron_messenger/core/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Сервер в памяти: только маршруты секретных чатов, по правилам server/src/routes/secret.js.
class _Server {
  final keys = <int, Map<String, dynamic>>{};
  String? lookup;
  Map<String, dynamic>? redeemed, approved;
  var created = true;
  final calls = <String>[];

  Future<ApiResult> handle(String method, String path, [Object? body]) async {
    final b = (body as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    calls.add('$method ${path.split('?').first}');
    if (path == '/chats/secret') return ApiResult(200, {'id': 5, 'created': created});
    if (path.startsWith('/chats/5')) return const ApiResult(200, {'ok': true});
    if (path == '/secret/5/grants') {
      expect(b['platform'], 'electron');
      lookup = b['code_lookup'] as String;
      return const ApiResult(200, {'v': 2, 'grant_id': 1});
    }
    if (path == '/secret/5/grants/redeem') {
      if (b['code_lookup'] != lookup) return const ApiResult(404, {'error': 'Код не найден или истёк'});
      redeemed = b;
      return const ApiResult(200, {'request_id': 7});
    }
    if (path == '/secret/5/requests/7/approve') {
      expect(b['code_lookup'], lookup);
      approved = b;
      return const ApiResult(200, {'ok': true});
    }
    if (path == '/secret/5/requests/7') {
      return ApiResult(200, approved == null
          ? {'status': 'pending'}
          : {'status': 'approved', 'wrapped_secret': approved!['wrapped_secret'], 'approver_ephemeral_pubkey': approved!['approver_ephemeral_pubkey']});
    }
    if (path == '/secret/5/requests/7/complete') return const ApiResult(200, {'ok': true});
    throw StateError('неизвестный запрос $path');
  }
}

SecretChats _chats(_Server server, SecretStore store, List<String> notices) => SecretChats(
      store: store,
      request: server.handle,
      deviceId: () async => 'device-${identityHashCode(store)}',
      deviceLabel: 'Mac',
      notice: notices.add,
      pollEvery: const Duration(hours: 1),
    );

Future<SecretPayload> _read(SecretChats chats, String cipher, String iv) async {
  for (var i = 0; i < 100; i++) {
    final p = chats.peek(5, cipher: cipher, iv: iv, id: 1);
    if (p != null) return p;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('не расшифровалось');
}

void main() {
  final v = jsonDecode(File('test/fixtures/secret_vectors.json').readAsStringSync()) as Map<String, dynamic>;

  test('понимает то, что зашифровал нынешний клиент', () async {
    final chatId = v['chatId'] as int;
    final keys = await secretCodeKeys(chatId, v['code'] as String);
    expect(keys.lookup, v['lookup']);
    expect(base64Encode(keys.secret), v['secret']);

    final sealed = v['text'] as Map<String, dynamic>;
    final plain = await decryptSecretText(v['chatKey'] as String, sealed['text'] as String, sealed['iv'] as String);
    final payload = SecretPayload.parse(plain!);
    expect(payload.text, 'Привет 👋 **из Electron**');
    expect(payload.file, {'n': 'отчёт.pdf', 'm': 'application/pdf', 's': 1234});

    for (final (name, secret) in [('v2', keys.secret), ('legacy', null)]) {
      final x = v[name] as Map<String, dynamic>;
      final wrap = await secretWrapKey(await importSecretPrivate(x['pkcs8'] as String), x['approverPub'] as String, secret, chatId);
      expect(await unwrapSecretKey(wrap, x['wrapped'] as String), v['chatKey'], reason: name);
    }
  });

  test('код из безопасного алфавита', () {
    final code = newSecretCode();
    expect(code, matches(RegExp(r'^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{10}$')));
    expect(formatSecretCode('ABCDE23456'), 'ABCDE 23456');
    expect(formatSecretCode('ABCD2345'), 'ABCD 2345');
  });

  test('второе устройство получает ключ по коду и читает переписку; после удаления ключ стёрт', () async {
    final server = _Server(), notices = <String>[];
    final storeA = MemorySecretStore(), storeB = MemorySecretStore();
    final a = _chats(server, storeA, notices), b = _chats(server, storeB, notices);
    await a.open(1);
    await b.open(2);

    expect((await a.create(2)).chatId, 5);
    expect(a.unlocked(5), isTrue);
    final sealed = (await a.seal(5, const SecretPayload('тайна')))!;
    expect(b.peek(5, cipher: sealed.text, iv: sealed.iv), isNull);
    expect(await b.redeem(5, 'ABCDE 22222'), 'Код не найден или истёк');

    expect(await a.grant(5), isNull);
    expect(await b.redeem(5, formatSecretCode(a.grants[5]!.code).toLowerCase()), isNull);
    expect(b.waiting(5), isTrue);
    final redeemed = a.onEvent({'type': 'secret_grant_redeemed', 'chat_id': 5, 'request_id': 7, 'ephemeral_pubkey': server.redeemed!['ephemeral_pubkey'], 'platform': 'electron'})!;
    await b.poll(5);
    expect(b.waiting(5), isTrue);

    // Ожидание переживает перезапуск
    b.close();
    await b.open(2);
    expect(b.waiting(5), isTrue);

    expect(await a.approve(redeemed), isNull);
    await b.poll(5);
    expect(b.unlocked(5), isTrue);
    expect(b.waiting(5), isFalse);
    expect(server.calls.last, 'POST /secret/5/requests/7/complete');
    expect(notices.last, 'Секретный чат расшифрован на этом устройстве');
    expect((await _read(b, sealed.text, sealed.iv)).text, 'тайна');
    expect(b.byId(1)!.text, 'тайна');

    await b.forget(5);
    expect(b.unlocked(5), isFalse);
    expect(b.hidden(5), isTrue);
    expect(b.byId(1), isNull);
    final saved = jsonDecode((await storeB.read('secret_keys_2'))!) as Map<String, dynamic>;
    expect(saved['keys'], isEmpty);
    expect(saved['hidden'], [5]);
    b.reveal(5);
    expect(b.hidden(5), isFalse);
    a.dispose();
    b.dispose();
  });

  test('недоступное при запуске хранилище не затирает сохранённые ключи', () async {
    final server = _Server(), store = _Flaky();
    await store.inner.write('secret_keys_1', '{"keys":{"9":"${newSecretKey()}"},"hidden":[3]}');
    final chats = _chats(server, store, []);
    await chats.open(1);
    expect(chats.unlocked(9), isFalse);
    expect((await chats.create(2)).chatId, 5);
    final saved = jsonDecode((await store.inner.read('secret_keys_1'))!) as Map<String, dynamic>;
    expect((saved['keys'] as Map).keys, containsAll(['9', '5']));
    expect(saved['hidden'], [3]);
    chats.dispose();
  });
}

class _Flaky implements SecretStore {
  final inner = MemorySecretStore();
  var reads = 0;

  @override
  Future<String?> read(String name) async => reads++ == 0 ? null : inner.read(name);
  @override
  Future<void> write(String name, String value) => inner.write(name, value);
  @override
  Future<void> delete(String name) => inner.delete(name);
}
