// Совместимость с нынешним клиентом: всё, что он зашифровал (test/vectors/secret.json), читается здесь.
import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/secret_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final v = jsonDecode(File('test/vectors/secret.json').readAsStringSync()) as Map<String, dynamic>;
  final chatId = v['chatId'] as int;

  test('алфавит и длина кода те же', () {
    expect(scAlphabet, v['codeAlphabet']);
    expect(scCodeLength, v['codeLength']);
    final code = newAccessCode();
    expect(code.length, scCodeLength);
    expect(code.split('').every(scAlphabet.contains), isTrue);
  });

  test('сообщения расшифровываются и разбираются', () async {
    final key = await importChatKey(v['chatKey'] as String);
    for (final m in (v['messages'] as List).cast<Map<String, dynamic>>()) {
      final plain = await decryptText(key, m['text'] as String, m['iv'] as String);
      expect(plain, m['plain'], reason: m['name'] as String);
      final parsed = parsePayload(plain!);
      expect(parsed.text, (m['parsed'] as Map)['t'], reason: m['name'] as String);
      expect(parsed.attachment, (m['parsed'] as Map)['a'], reason: m['name'] as String);
    }
  });

  test('зашифрованное здесь читается тем же ключом, чужим — нет', () async {
    final key = await importChatKey(v['chatKey'] as String);
    final sealed = await encryptText(key, 'Проверка обратно 🔥');
    expect(await decryptText(key, sealed.text, sealed.iv), 'Проверка обратно 🔥');
    final other = await importChatKey(base64.encode(List.filled(32, 7)));
    expect(await decryptText(other, sealed.text, sealed.iv), isNull);
  });

  test('вложение расшифровывается', () async {
    final key = await importChatKey(v['chatKey'] as String);
    final f = v['file'] as Map<String, dynamic>;
    final plain = await decryptFile(key, base64.decode(f['cipher'] as String), f['fiv'] as String);
    expect(base64.encode(plain), f['plain']);
  });

  test('отпечаток и секрет из кода совпадают (PBKDF2, 600 000)', () async {
    final watch = Stopwatch()..start();
    final keys = await codeKeys(chatId, v['code'] as String);
    printOnFailure('PBKDF2: ${watch.elapsedMilliseconds} мс');
    final want = v['codeKeys'] as Map<String, dynamic>;
    expect(keys.lookup, want['lookup']);
    expect(base64.encode(keys.secret), want['secret']);
  });

  test('ключ чата, выданный нынешним клиентом, получается здесь (ECDH P-256, HKDF)', () async {
    final ecdh = v['ecdh'] as Map<String, dynamic>;
    for (final g in (v['grants'] as List).cast<Map<String, dynamic>>()) {
      final secret = g['secret'] == null ? null : base64.decode(g['secret'] as String);
      final wrapKey = await deriveWrapKey(
        privatePkcs8: (ecdh['requester'] as Map)['pkcs8'] as String,
        peerSpki: (ecdh['approver'] as Map)['spki'] as String,
        secret: secret,
        chatId: chatId,
      );
      expect(await unwrapChatKey(wrapKey, g['wrapped'] as String), v['chatKey'], reason: g['name'] as String);
      // И обратное направление: выдаём доступ отсюда, новое устройство открывает своим ключом
      final mine = await deriveWrapKey(
        privatePkcs8: (ecdh['approver'] as Map)['pkcs8'] as String,
        peerSpki: (ecdh['requester'] as Map)['spki'] as String,
        secret: secret,
        chatId: chatId,
      );
      expect(await unwrapChatKey(wrapKey, await wrapChatKey(mine, v['chatKey'] as String)), v['chatKey']);
    }
  });
}
