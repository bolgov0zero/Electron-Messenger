// Где система хранит ключ к файлам клиента: Windows — DPAPI, macOS — связка ключей, Linux — Secret Service.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../core/secret_store.dart';

Uint8List _newKey() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
}

KeyVault platformKeyVault(Directory dir, {void Function(String)? log}) {
  if (Platform.isWindows) return DpapiVault(File('${dir.path}\\vault.key'));
  // На iOS тот же канал связки ключей отвечает из ios/Runner/Shell.swift
  if (Platform.isMacOS || Platform.isIOS) return KeychainVault();
  return SecretServiceVault(fallback: File('${dir.path}/vault.key'), log: log);
}

/// Ключ в обычном файле — только для проверочных запусков (lib/smoke.dart): у каждой пересборки под macOS другая
/// подпись, и связка ключей каждый раз спрашивала бы разрешение.
class PlainFileVault implements KeyVault {
  PlainFileVault(this.file);

  final File file;

  @override
  Future<Uint8List> key() async {
    if (file.existsSync()) return file.readAsBytes();
    final key = _newKey();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(key, flush: true);
    return key;
  }
}

// ── Windows ──

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _ProtectNative = Int32 Function(
    Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _Protect = int Function(Pointer<_Blob>, Pointer<Utf16>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

/// CryptProtectData/CryptUnprotectData: расшифровать может только тот же пользователь Windows на той же машине.
Uint8List dpapi(Uint8List input, {required bool protect}) {
  final call = DynamicLibrary.open('crypt32.dll')
      .lookupFunction<_ProtectNative, _Protect>(protect ? 'CryptProtectData' : 'CryptUnprotectData');
  final localFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  return using((arena) {
    final source = arena<_Blob>(), result = arena<_Blob>();
    final bytes = arena<Uint8>(input.length)..asTypedList(input.length).setAll(0, input);
    source.ref
      ..length = input.length
      ..data = bytes;
    const uiForbidden = 1;
    if (call(source, nullptr, nullptr, nullptr, nullptr, uiForbidden, result) == 0) {
      throw StateError('DPAPI: ${protect ? 'не зашифровал' : 'не расшифровал'}');
    }
    final out = Uint8List.fromList(result.ref.data.asTypedList(result.ref.length));
    localFree(result.ref.data.cast());
    return out;
  });
}

class DpapiVault implements KeyVault {
  DpapiVault(this.file);

  final File file;

  @override
  Future<Uint8List> key() async {
    if (file.existsSync()) return dpapi(await file.readAsBytes(), protect: false);
    final key = _newKey();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(dpapi(key, protect: true), flush: true);
    return key;
  }
}

// ── macOS ──

/// Связка ключей через macos/Runner/MainFlutterWindow.swift.
class KeychainVault implements KeyVault {
  static const _channel = MethodChannel('app/keychain');

  @override
  Future<Uint8List> key() async {
    final found = await _channel.invokeMethod<Uint8List>('read');
    if (found != null) return found;
    final key = _newKey();
    await _channel.invokeMethod<void>('write', key);
    return key;
  }
}

// ── Linux ──

/// Пароль, которым другое приложение шифрует свои файлы (для переноса из клиента на Electron). null — записи нет.
Future<String?> secretServicePassword(Map<String, String> attributes) async {
  final bus = DBusClient.session();
  try {
    final service = DBusRemoteObject(bus, name: _secrets, path: DBusObjectPath('/org/freedesktop/secrets'));
    final query = DBusDict(DBusSignature('s'), DBusSignature('s'), {for (final e in attributes.entries) DBusString(e.key): DBusString(e.value)});
    final found = await service.callMethod('org.freedesktop.Secret.Service', 'SearchItems', [query], replySignature: DBusSignature('aoao'));
    final unlocked = found.returnValues[0].asObjectPathArray().toList();
    if (unlocked.isEmpty) return null;
    final session = (await service.callMethod('org.freedesktop.Secret.Service', 'OpenSession',
            [const DBusString('plain'), const DBusVariant(DBusString(''))], replySignature: DBusSignature('vo')))
        .returnValues[1];
    final item = DBusRemoteObject(bus, name: _secrets, path: unlocked.first);
    final secret = await item.callMethod('org.freedesktop.Secret.Item', 'GetSecret', [session], replySignature: DBusSignature('(oayays)'));
    return utf8.decode(secret.returnValues[0].asStruct()[2].asByteArray().toList());
  } on DBusServiceUnknownException {
    return null;
  } finally {
    await bus.close();
  }
}

const _secrets = 'org.freedesktop.secrets';
const _attributes = {'xdg:schema': 'com.corpchat.messenger.key', 'application': 'electron-messenger'};

/// Secret Service (GNOME Keyring, KWallet). Если службы в системе нет вовсе — ключ в файле только для владельца:
/// так же нынешний клиент без связки ключей сохраняет вход почти без защиты.
class SecretServiceVault implements KeyVault {
  SecretServiceVault({required this.fallback, this.log});

  final File fallback;
  final void Function(String)? log;

  DBusDict _dictionary() => DBusDict(
      DBusSignature('s'), DBusSignature('s'), {for (final e in _attributes.entries) DBusString(e.key): DBusString(e.value)});

  @override
  Future<Uint8List> key() async {
    final bus = DBusClient.session();
    try {
      final service = DBusRemoteObject(bus, name: _secrets, path: DBusObjectPath('/org/freedesktop/secrets'));
      final found = await service.callMethod('org.freedesktop.Secret.Service', 'SearchItems', [_dictionary()],
          replySignature: DBusSignature('aoao'));
      final unlocked = found.returnValues[0].asObjectPathArray().toList();
      if (unlocked.isEmpty && found.returnValues[1].asObjectPathArray().isNotEmpty) throw StateError('связка ключей заперта');
      final session = (await service.callMethod('org.freedesktop.Secret.Service', 'OpenSession',
              [const DBusString('plain'), const DBusVariant(DBusString(''))], replySignature: DBusSignature('vo')))
          .returnValues[1];
      if (unlocked.isNotEmpty) {
        final item = DBusRemoteObject(bus, name: _secrets, path: unlocked.first);
        final secret = await item
            .callMethod('org.freedesktop.Secret.Item', 'GetSecret', [session], replySignature: DBusSignature('(oayays)'));
        return Uint8List.fromList(secret.returnValues[0].asStruct()[2].asByteArray().toList());
      }
      final key = _newKey();
      final collection = DBusRemoteObject(bus, name: _secrets, path: DBusObjectPath('/org/freedesktop/secrets/aliases/default'));
      final created = await collection.callMethod(
          'org.freedesktop.Secret.Collection',
          'CreateItem',
          [
            DBusDict.stringVariant({
              'org.freedesktop.Secret.Item.Label': const DBusString('Electron Messenger'),
              'org.freedesktop.Secret.Item.Attributes': _dictionary(),
            }),
            DBusStruct([session, DBusArray.byte(const []), DBusArray.byte(key), const DBusString('application/octet-stream')]),
            const DBusBoolean(true),
          ],
          replySignature: DBusSignature('oo'));
      if (created.returnValues[0].asObjectPath().value == '/') throw StateError('связка ключей не приняла ключ без запроса');
      return key;
    } on DBusServiceUnknownException {
      return _fromFile();
    } finally {
      await bus.close();
    }
  }

  Future<Uint8List> _fromFile() async {
    log?.call('Данные: Связки ключей нет, ключ хранится в файле без защиты системы');
    if (fallback.existsSync()) return fallback.readAsBytes();
    final key = _newKey();
    await fallback.parent.create(recursive: true);
    await fallback.writeAsBytes(const [], flush: true);
    await Process.run('chmod', ['600', fallback.path]);
    await fallback.writeAsBytes(key, flush: true);
    return key;
  }
}
