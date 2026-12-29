import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

/// Где лежат токен и ключ устройства. Устроено как safeStorage у нынешнего клиента: данные в файлах,
/// а ключ к ним держит сама система (см. platform/key_vault.dart).
abstract class SecretStore {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

/// Ключ в 32 байта, хранимый системой. Создаётся при первом обращении.
abstract class KeyVault {
  Future<Uint8List> key();
}

class MemorySecretStore implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async => values[name] = value;
  @override
  Future<void> delete(String name) async => values.remove(name);
}

/// Файлы «<имя>.bin»: байт версии, вектор (12 байт), AES-256-GCM.
class FileSecretStore implements SecretStore {
  FileSecretStore(this.dir, this.vault, {this.log});

  final Directory dir;
  final KeyVault vault;
  final void Function(String message)? log;

  static const _version = 1;
  Future<AesGcmSecretKey>? _key;

  Future<AesGcmSecretKey> _aes() => _key ??= vault.key().then(AesGcmSecretKey.importRawKey);

  File _file(String name) => File('${dir.path}${Platform.pathSeparator}$name.bin');

  @override
  Future<String?> read(String name) async {
    final file = _file(name);
    if (!file.existsSync()) return null;
    try {
      final data = await file.readAsBytes();
      if (data.length < 29 || data[0] != _version) return null;
      final plain = await (await _aes()).decryptBytes(data.sublist(13), data.sublist(1, 13));
      return utf8.decode(plain);
    } catch (e) {
      // Ключ системы недоступен или файл не от этого компьютера: вход по паролю, а не падение
      _key = null;
      log?.call('ОШИБКА · Данные: Не удалось прочитать $name: $e');
      return null;
    }
  }

  @override
  Future<void> write(String name, String value) async {
    try {
      final random = Random.secure();
      final iv = Uint8List.fromList(List.generate(12, (_) => random.nextInt(256)));
      final sealed = await (await _aes()).encryptBytes(utf8.encode(value), iv);
      await dir.create(recursive: true);
      // Через временный файл: прерванная запись не оставит обрезанный ключ устройства
      final temp = File('${_file(name).path}.tmp');
      await temp.writeAsBytes([_version, ...iv, ...sealed], flush: true);
      await temp.rename(_file(name).path);
    } catch (e) {
      _key = null;
      log?.call('ОШИБКА · Данные: Не удалось сохранить $name: $e');
    }
  }

  @override
  Future<void> delete(String name) async {
    final file = _file(name);
    if (file.existsSync()) await file.delete();
  }
}
