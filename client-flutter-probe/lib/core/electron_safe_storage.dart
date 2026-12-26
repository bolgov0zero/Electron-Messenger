// Чтение файлов, которые нынешний клиент зашифровал через safeStorage (session.bin, secret_keys.bin и другие).
// Linux со связкой ключей (префикс v11) и Windows (префикс v10). macOS шифрует иначе и здесь не сделана.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';
import 'package:webcrypto/webcrypto.dart';

const _schema = 'chrome_libsecret_os_crypt_password_v2';
const _secrets = 'org.freedesktop.secrets';

/// Пароль, которым Chromium шифрует данные приложения: запись в связке ключей с его именем.
/// Берётся только запись этого приложения — чужие не запрашиваются.
Future<Uint8List?> keyringPassword(String application) async {
  final bus = DBusClient.session();
  try {
    final service = DBusRemoteObject(bus, name: _secrets, path: DBusObjectPath('/org/freedesktop/secrets'));
    final found = await service.callMethod(
        'org.freedesktop.Secret.Service', 'SearchItems', [DBusDict(DBusSignature('s'), DBusSignature('s'), {const DBusString('xdg:schema'): const DBusString(_schema), const DBusString('application'): DBusString(application)})],
        replySignature: DBusSignature('aoao'));
    final unlocked = found.returnValues[0].asObjectPathArray().toList(); // запертую связку не отпираем
    if (unlocked.isEmpty) return null;
    // «plain» — значение идёт по местной шине без дополнительного шифрования; в клиенте это делала бы libsecret
    final session = await service.callMethod('org.freedesktop.Secret.Service', 'OpenSession', [const DBusString('plain'), const DBusVariant(DBusString(''))],
        replySignature: DBusSignature('vo'));
    final item = DBusRemoteObject(bus, name: _secrets, path: unlocked.first);
    final secret = await item.callMethod('org.freedesktop.Secret.Item', 'GetSecret', [session.returnValues[1]], replySignature: DBusSignature('(oayays)'));
    return Uint8List.fromList(secret.returnValues[0].asStruct()[2].asByteArray().toList());
  } finally {
    await bus.close();
  }
}

/// Формат v11: AES-128-CBC, ключ — PBKDF2-SHA1 от пароля из связки (соль «saltysalt», один проход), вектор из пробелов.
Future<String> decryptSafeStorage(Uint8List data, Uint8List password) async {
  if (data.length < 19 || ascii.decode(data.sublist(0, 3), allowInvalid: true) != 'v11') {
    throw const FormatException('не файл safeStorage со связкой ключей');
  }
  final bits = await (await Pbkdf2SecretKey.importRawKey(password)).deriveBits(128, Hash.sha1, utf8.encode('saltysalt'), 1);
  final key = await AesCbcSecretKey.importRawKey(bits);
  return utf8.decode(await key.decryptBytes(data.sublist(3), List.filled(16, 32)));
}

// ── Windows ──
// Ключ AES-256 лежит в файле «Local State» профиля, зашифрованный DPAPI: расшифровать его может только тот же
// пользователь Windows на той же машине. Файлы — v10, вектор (12 байт), шифротекст с меткой AES-GCM.

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _UnprotectNative = Int32 Function(
    Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _Unprotect = int Function(
    Pointer<_Blob>, Pointer<Pointer<Utf16>>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

Uint8List _dpapiUnprotect(Uint8List data) {
  final unprotect = DynamicLibrary.open('crypt32.dll').lookupFunction<_UnprotectNative, _Unprotect>('CryptUnprotectData');
  final localFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  return using((arena) {
    final input = arena<_Blob>(), output = arena<_Blob>();
    final bytes = arena<Uint8>(data.length)..asTypedList(data.length).setAll(0, data);
    input.ref
      ..length = data.length
      ..data = bytes;
    const uiForbidden = 1; // без окон с вопросами
    if (unprotect(input, nullptr, nullptr, nullptr, nullptr, uiForbidden, output) == 0) throw StateError('DPAPI не расшифровал ключ');
    final result = Uint8List.fromList(output.ref.data.asTypedList(output.ref.length));
    localFree(output.ref.data.cast());
    return result;
  });
}

/// Ключ, которым клиент шифрует свои файлы: из «Local State» его профиля [userData].
Uint8List windowsStorageKey(String userData) {
  final state = jsonDecode(File('$userData\\Local State').readAsStringSync()) as Map<String, dynamic>;
  final wrapped = base64.decode((state['os_crypt'] as Map)['encrypted_key'] as String);
  if (ascii.decode(wrapped.sublist(0, 5), allowInvalid: true) != 'DPAPI') throw const FormatException('незнакомый вид ключа');
  return _dpapiUnprotect(wrapped.sublist(5));
}

Future<String> decryptWindowsStorage(Uint8List data, Uint8List key) async {
  if (data.length < 31 || ascii.decode(data.sublist(0, 3), allowInvalid: true) != 'v10') {
    throw const FormatException('не файл safeStorage для Windows');
  }
  final aes = await AesGcmSecretKey.importRawKey(key);
  return utf8.decode(await aes.decryptBytes(data.sublist(15), data.sublist(3, 15)));
}
