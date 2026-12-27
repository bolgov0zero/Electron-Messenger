// Криптография секретных чатов — байт в байт как в client/src/app.js (раздел «СЕКРЕТНЫЕ ЧАТЫ»): собеседник может
// сидеть в нынешнем клиенте. Ключ чата — AES-256-GCM. Новое устройство подключается так: подтверждающий придумывает
// код и диктует его, новое устройство присылает эфемерный ключ ECDH P-256, и ключ чата шифруется для него; вторая
// половина медленного отпечатка кода участвует в ключе обёртки, поэтому сервер подменить ключи не может.
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

const secretCodeLength = 10;
/// Без похожих знаков: код диктуют голосом.
const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

Uint8List _random(int length) {
  final bytes = Uint8List(length);
  fillRandomBytes(bytes);
  return bytes;
}

String newSecretKey() => base64Encode(_random(32));

String newSecretCode() {
  final out = StringBuffer();
  while (out.length < secretCodeLength) {
    final b = _random(1).first;
    if (b < 248) out.write(_alphabet[b % 31]); // 248 = 31 × 8: без перекоса
  }
  return '$out';
}

/// «AB2CD 3EFGH»: так код удобнее читать вслух.
String formatSecretCode(String code) => code.length <= 4
    ? code
    : code.length == 10
        ? '${code.substring(0, 5)} ${code.substring(5)}'
        : '${code.substring(0, 4)} ${code.substring(4)}';

Future<Uint8List> _encrypt(String key, Uint8List data, Uint8List iv) async =>
    (await AesGcmSecretKey.importRawKey(base64Decode(key))).encryptBytes(data, iv);

Future<Uint8List> _decrypt(String key, Uint8List data, Uint8List iv) async =>
    (await AesGcmSecretKey.importRawKey(base64Decode(key))).decryptBytes(data, iv);

Future<({String text, String iv})> encryptSecretText(String key, String plain) async {
  final iv = _random(12);
  return (text: base64Encode(await _encrypt(key, utf8.encode(plain), iv)), iv: base64Encode(iv));
}

/// null — не этим ключом или повреждено.
Future<String?> decryptSecretText(String key, String cipher, String iv) async {
  try {
    return utf8.decode(await _decrypt(key, base64Decode(cipher), base64Decode(iv)));
  } catch (_) {
    return null;
  }
}

Future<({Uint8List data, String fiv})> encryptSecretFile(String key, Uint8List bytes) async {
  final iv = _random(12);
  return (data: await _encrypt(key, bytes, iv), fiv: base64Encode(iv));
}

Future<Uint8List?> decryptSecretFile(String key, Uint8List bytes, String fiv) async {
  try {
    return await _decrypt(key, bytes, base64Decode(fiv));
  } catch (_) {
    return null;
  }
}

/// Отпечаток кода для сервера (lookup) и скрытая половина для ключа обёртки (secret). Считается долго намеренно.
Future<({String lookup, Uint8List secret})> secretCodeKeys(int chatId, String code) => Isolate.run(() async {
      final base = await Pbkdf2SecretKey.importRawKey(utf8.encode(code));
      final bits = await base.deriveBits(512, Hash.sha256, utf8.encode('electron-secret-v2|$chatId'), 600000);
      return (lookup: bits.take(32).map((b) => b.toRadixString(16).padLeft(2, '0')).join(), secret: bits.sublist(32));
    });

/// Эфемерная пара нового устройства (или подтверждающего).
Future<({EcdhPrivateKey privateKey, String publicKey})> secretEphemeral() async {
  final pair = await EcdhPrivateKey.generateKey(EllipticCurve.p256);
  return (privateKey: pair.privateKey, publicKey: base64Encode(await pair.publicKey.exportSpkiKey()));
}

Future<String> exportSecretPrivate(EcdhPrivateKey key) async => base64Encode(await key.exportPkcs8Key());

Future<EcdhPrivateKey> importSecretPrivate(String pkcs8) => EcdhPrivateKey.importPkcs8Key(base64Decode(pkcs8), EllipticCurve.p256);

/// Ключ, которым обёрнут ключ чата. Без [secret] — прежняя схема (код из 8 знаков выдавал сервер).
Future<String> secretWrapKey(EcdhPrivateKey privateKey, String peerPublic, Uint8List? secret, int chatId) async {
  final peer = await EcdhPublicKey.importSpkiKey(base64Decode(peerPublic), EllipticCurve.p256);
  final shared = await privateKey.deriveBits(256, peer);
  if (secret == null) return base64Encode(shared);
  final base = await HkdfSecretKey.importRawKey(shared);
  return base64Encode(await base.deriveBits(256, Hash.sha256, secret, utf8.encode('electron-wrap-v2|$chatId')));
}

/// «вектор.шифротекст» — так ключ чата лежит на сервере, пока новое устройство его не заберёт.
Future<String> wrapSecretKey(String wrapKey, String chatKey) async {
  final iv = _random(12);
  return '${base64Encode(iv)}.${base64Encode(await _encrypt(wrapKey, base64Decode(chatKey), iv))}';
}

Future<String> unwrapSecretKey(String wrapKey, String packed) async {
  final parts = packed.split('.');
  return base64Encode(await _decrypt(wrapKey, base64Decode(parts[1]), base64Decode(parts[0])));
}
