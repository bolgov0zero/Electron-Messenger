// Шифрование секретных чатов. Должно совпадать с client/src/app.js («СЕКРЕТНЫЕ ЧАТЫ») байт в байт:
// проверяется на примерах test/vectors/secret.json, сделанных функциями нынешнего клиента.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

const scCodeLength = 10;
const scAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // без похожих знаков: код диктуют голосом

class SealedText {
  const SealedText(this.text, this.iv);
  final String text, iv; // base64
}

class CodeKeys {
  const CodeKeys(this.lookup, this.secret);
  final String lookup; // отпечаток кода, который видит сервер
  final Uint8List secret; // участвует в ключе, которым закрыт ключ чата
}

class SecretPayload {
  const SecretPayload(this.text, this.attachment);
  final String text;
  final Map<String, dynamic>? attachment;
}

Uint8List _randomBytes(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

Future<AesGcmSecretKey> importChatKey(String keyBase64) => AesGcmSecretKey.importRawKey(base64.decode(keyBase64));

Future<SealedText> encryptText(AesGcmSecretKey key, String text) async {
  final iv = _randomBytes(12);
  final sealed = await key.encryptBytes(utf8.encode(text), iv);
  return SealedText(base64.encode(sealed), base64.encode(iv));
}

/// null — ключ не тот или данные испорчены.
Future<String?> decryptText(AesGcmSecretKey key, String textBase64, String ivBase64) async {
  try {
    return utf8.decode(await key.decryptBytes(base64.decode(textBase64), base64.decode(ivBase64)));
  } on OperationError {
    return null;
  }
}

/// Открытый текст — JSON {v:2, t, a}; старые сообщения без обёртки берутся как есть.
SecretPayload parsePayload(String plain) {
  try {
    final o = jsonDecode(plain);
    if (o is Map<String, dynamic> && o['v'] == 2) return SecretPayload(o['t'] as String? ?? '', o['a'] as Map<String, dynamic>?);
  } on FormatException {
    // не JSON — старое сообщение
  }
  return SecretPayload(plain, null);
}

Future<Uint8List> decryptFile(AesGcmSecretKey key, List<int> sealed, String ivBase64) => key.decryptBytes(sealed, base64.decode(ivBase64));

String newAccessCode() {
  final r = Random.secure();
  return List.generate(scCodeLength, (_) => scAlphabet[r.nextInt(scAlphabet.length)]).join();
}

Future<CodeKeys> codeKeys(int chatId, String code) async {
  final base = await Pbkdf2SecretKey.importRawKey(utf8.encode(code));
  final bits = await base.deriveBits(512, Hash.sha256, utf8.encode('electron-secret-v2|$chatId'), 600000);
  final lookup = bits.sublist(0, 32).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return CodeKeys(lookup, bits.sublist(32));
}

/// Ключ, которым закрывается ключ чата. [secret] == null — старая схема для кодов из 8 знаков.
Future<AesGcmSecretKey> deriveWrapKey({required String privatePkcs8, required String peerSpki, required Uint8List? secret, required int chatId}) async {
  final mine = await EcdhPrivateKey.importPkcs8Key(base64.decode(privatePkcs8), EllipticCurve.p256);
  final peer = await EcdhPublicKey.importSpkiKey(base64.decode(peerSpki), EllipticCurve.p256);
  var bits = await mine.deriveBits(256, peer);
  if (secret != null) {
    final base = await HkdfSecretKey.importRawKey(bits);
    bits = await base.deriveBits(256, Hash.sha256, secret, utf8.encode('electron-wrap-v2|$chatId'));
  }
  return AesGcmSecretKey.importRawKey(bits);
}

Future<String> wrapChatKey(AesGcmSecretKey wrapKey, String chatKeyBase64) async {
  final iv = _randomBytes(12);
  final sealed = await wrapKey.encryptBytes(base64.decode(chatKeyBase64), iv);
  return '${base64.encode(iv)}.${base64.encode(sealed)}';
}

Future<String> unwrapChatKey(AesGcmSecretKey wrapKey, String packed) async {
  final parts = packed.split('.');
  return base64.encode(await wrapKey.decryptBytes(base64.decode(parts[1]), base64.decode(parts[0])));
}
