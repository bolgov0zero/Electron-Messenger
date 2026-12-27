// Переход с клиента на Electron: при первом запуске забираются вход каждой учётной записи, ключ устройства,
// ключи секретных чатов, номер устройства и оформление. То, что лежало только внутри страницы Electron
// (черновики, неотправленные сообщения), не переносится.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

import 'secret_store.dart';

/// Расшифровка файла safeStorage: null — не открылся.
typedef SafeDecrypt = Future<String?> Function(Uint8List data);

bool _tagged(Uint8List data, String tag) => data.length > 3 && ascii.decode(data.sublist(0, 3), allowInvalid: true) == tag;

/// Chromium на macOS и Linux: «v10»/«v11», AES-128-CBC, ключ из пароля (PBKDF2-SHA1, соль saltysalt).
Future<String?> decryptChromiumCbc(Uint8List data, String password, int iterations) async {
  if (!_tagged(data, 'v10') && !_tagged(data, 'v11')) return null;
  try {
    final secret = await Pbkdf2SecretKey.importRawKey(utf8.encode(password));
    final bits = await secret.deriveBits(128, Hash.sha1, utf8.encode('saltysalt'), iterations);
    final key = await AesCbcSecretKey.importRawKey(bits);
    return utf8.decode(await key.decryptBytes(data.sublist(3), List.filled(16, 0x20)));
  } catch (_) {
    return null;
  }
}

/// Chromium на Windows: «v10», вектор 12 байт, AES-256-GCM ключом из «Local State».
Future<String?> decryptChromiumGcm(Uint8List data, Uint8List key) async {
  if (!_tagged(data, 'v10') || data.length < 31) return null;
  try {
    final aes = await AesGcmSecretKey.importRawKey(key);
    return utf8.decode(await aes.decryptBytes(data.sublist(15), data.sublist(3, 15)));
  } catch (_) {
    return null;
  }
}

Map<String, dynamic>? _json(String? text) {
  if (text == null) return null;
  try {
    final value = jsonDecode(text);
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}

Map<String, dynamic>? _readJson(File file) {
  try {
    return _json(file.readAsStringSync());
  } on FileSystemException {
    return null;
  }
}

/// Уже есть чем пользоваться — переносить нечего и нельзя: не затираем свой вход.
bool _used(Directory dir) =>
    File('${dir.path}${Platform.pathSeparator}accounts.json').existsSync() || File('${dir.path}${Platform.pathSeparator}session.bin').existsSync();

/// Перенести данные из папки Electron [from] в папку клиента [to]. true — хотя бы одна запись перенесена.
/// Если ничего не расшифровалось, свои файлы не создаются: при следующем запуске перенос повторится.
Future<bool> importElectron({
  required Directory from,
  required Directory to,
  required SafeDecrypt decrypt,
  required SecretStore Function(Directory folder) store,
  void Function(String message)? log,
}) async {
  final sep = Platform.pathSeparator;
  File source(String name) => File('${from.path}$sep$name');
  if (_used(to) || !from.existsSync()) return false;
  _importAppearance(source('app-settings.json'), File('${to.path}${sep}appearance.json'));

  final saved = _readJson(source('accounts.json'));
  var accounts = [
    for (final a in (saved?['accounts'] as List?) ?? const [])
      if (a is Map<String, dynamic> && a['id'] is String && RegExp(r'^[\w-]{1,40}$').hasMatch(a['id'] as String)) a
  ];
  if (accounts.isEmpty) accounts = [{'id': 'main'}];

  /// Файл safeStorage: зашифрованный или, без связки ключей на Linux, открытым текстом.
  Future<String?> secret(String name) async {
    final file = source(name);
    if (!file.existsSync()) return null;
    final data = await file.readAsBytes();
    if (_tagged(data, 'v10') || _tagged(data, 'v11') || (data.length > 4 && data[0] == 1 && data[1] == 0)) return decrypt(data);
    try {
      return utf8.decode(data);
    } on FormatException {
      return decrypt(data);
    }
  }

  final device = await secret('secret_device.bin');
  final moved = <Map<String, dynamic>>[];
  for (final account in accounts) {
    final id = account['id'] as String, suffix = id == 'main' ? '' : '.$id';
    final session = _json(await secret('session$suffix.bin'));
    final key = _json(await secret('device_key$suffix.bin'));
    final signed = session?['server'] is String && session?['token'] is String && session?['user'] is Map;
    final keyed = key?['server'] is String && key?['key'] is String;
    if (!signed && !keyed) {
      if (source('session$suffix.bin').existsSync()) log?.call('перенос из Electron: запись $id не прочитана');
      continue;
    }
    final folder = id == 'main' ? to : Directory('${to.path}${sep}acc-$id');
    await folder.create(recursive: true);
    final target = store(folder);
    if (device != null && device.isNotEmpty) await target.write('device_id', device.trim());
    final meta = account['meta'] is Map<String, dynamic> ? account['meta'] as Map<String, dynamic> : null;
    final user = signed ? session!['user'] as Map : null;
    await target.write('last', jsonEncode({'server': signed ? session!['server'] : key!['server'], 'username': user?['username'] ?? ''}));
    if (signed) await target.write('session', jsonEncode(session));
    if (keyed) await target.write('device_key', jsonEncode(key));
    final userId = user?['id'] ?? meta?['userId'];
    var chats = _json(await secret('secret_keys$suffix.bin'));
    if (chats != null && userId is num) {
      // Совсем старый файл — сами ключи без обёртки
      if (chats['keys'] == null) chats = {'keys': chats};
      await target.write('secret_keys_${userId.toInt()}', jsonEncode(chats));
    }
    moved.add({'id': id, 'meta': ?meta});
    // Ключ устройства одноразовый при обмене: два клиента с одним ключом сервер принял бы за кражу и отозвал устройство
    if (keyed) {
      try {
        await source('device_key$suffix.bin').rename('${from.path}${sep}device_key$suffix.bin.moved');
      } on FileSystemException catch (e) {
        log?.call('перенос из Electron: ключ устройства не отложен: ${e.message}');
      }
    }
  }
  if (moved.isEmpty) return false;
  final active = moved.any((a) => a['id'] == saved?['active']) ? saved!['active'] : moved.first['id'];
  await to.create(recursive: true);
  await File('${to.path}${sep}accounts.json').writeAsString(jsonEncode({'accounts': moved, 'active': active}), flush: true);
  log?.call('перенесены данные клиента на Electron, учётных записей: ${moved.length}');
  return true;
}

void _importAppearance(File from, File to) {
  final old = _readJson(from);
  if (old == null || to.existsSync()) return;
  final scale = old['uiScale'];
  final look = <String, Object>{
    if (const ['system', 'light', 'navy'].contains(old['theme'])) 'theme': old['theme'] as String,
    if (old['accent'] is String) 'accent': old['accent'] as String,
    if (old['fontSize'] is String) 'textSize': old['fontSize'] as String,
    // У прежнего клиента масштаб был от 50 до 200, здесь — 80, 90 или 100
    if (scale is num) 'scale': scale < 85 ? 80 : scale < 95 ? 90 : 100,
    if (old['chatPattern'] is String) 'pattern': old['chatPattern'] as String,
    if (old['chatPatternLevel'] is int) 'patternLevel': old['chatPatternLevel'] as int,
  };
  to.parent.createSync(recursive: true);
  to.writeAsStringSync(jsonEncode(look));
}
