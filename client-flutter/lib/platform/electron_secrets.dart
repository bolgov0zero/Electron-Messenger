// Где лежат данные клиента на Electron и чем открываются его файлы на этой системе (safeStorage).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/electron_import.dart';
import 'key_vault.dart';

// Имя прежнего клиента для системы — «electron» (name из client/package.json: productName там только у сборщика).
// От него зависят папка данных и запись в связке ключей; регистр важен на Linux и в связке ключей.
Directory electronDataDir() {
  final env = Platform.environment;
  if (Platform.isWindows) return Directory('${env['APPDATA']}\\Electron');
  if (Platform.isMacOS) return Directory('${env['HOME']}/Library/Application Support/electron');
  final config = env['XDG_CONFIG_HOME'];
  return Directory('${config == null || config.isEmpty ? '${env['HOME']}/.config' : config}/electron');
}

SafeDecrypt electronDecrypt(Directory from, {void Function(String)? log}) {
  if (Platform.isWindows) {
    Uint8List? key;
    return (data) async {
      try {
        // Без метки «v10» файл зашифрован DPAPI напрямую (старые сборки Chromium)
        if (data.length < 3 || data[0] != 0x76) return utf8.decode(dpapi(data, protect: false));
        if (key == null) {
          final state = jsonDecode(File('${from.path}\\Local State').readAsStringSync()) as Map<String, dynamic>;
          final sealed = base64Decode((state['os_crypt'] as Map)['encrypted_key'] as String);
          key = dpapi(sealed.sublist(5), protect: false);
        }
        return await decryptChromiumGcm(data, key!);
      } catch (e) {
        log?.call('ОШИБКА · Перенос: Секреты Electron не прочитаны: $e');
        return null;
      }
    };
  }
  // Пароль у системы спрашивается один раз: на macOS это окно связки ключей
  Future<String?>? password;
  Future<String?> ask() async {
    try {
      if (Platform.isMacOS) return await const MethodChannel('app/keychain').invokeMethod<String>('electron');
      return await secretServicePassword({'application': 'electron'});
    } catch (e) {
      log?.call('ОШИБКА · Перенос: Связка ключей недоступна: $e');
      return null;
    }
  }

  return (data) async {
    if (Platform.isLinux) {
      // «v10» — без связки ключей, пароль у всех один; «v11» — из связки
      if (data.length > 3 && data[2] == 0x30) return decryptChromiumCbc(data, 'peanuts', 1);
    }
    final secret = await (password ??= ask());
    return secret == null ? null : decryptChromiumCbc(data, secret, Platform.isMacOS ? 1003 : 1);
  };
}
