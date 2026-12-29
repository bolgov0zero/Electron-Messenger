// Переход с клиента на Electron: при первом запуске забираются вход каждой учётной записи, ключ устройства,
// ключи секретных чатов, номер устройства и оформление. То, что лежало только внутри страницы Electron
// (черновики, неотправленные сообщения), не переносится.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

import 'appearance.dart';
import 'local_storage.dart';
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
  final storages = <String, Map<String, String>>{};
  for (final account in accounts) {
    final id = account['id'] as String, suffix = id == 'main' ? '' : '.$id';
    final session = _json(await secret('session$suffix.bin'));
    final key = _json(await secret('device_key$suffix.bin'));
    final signed = session?['server'] is String && session?['token'] is String && session?['user'] is Map;
    final keyed = key?['server'] is String && key?['key'] is String;
    if (!signed && !keyed) {
      if (source('session$suffix.bin').existsSync()) log?.call('ОШИБКА · Перенос: Запись $id не прочитана');
      continue;
    }
    final folder = id == 'main' ? to : Directory('${to.path}${sep}acc-$id');
    await folder.create(recursive: true);
    final target = store(folder);
    if (device != null && device.isNotEmpty) await target.write('device_id', device.trim());
    final meta = account['meta'] is Map<String, dynamic> ? account['meta'] as Map<String, dynamic> : null;
    final user = signed ? session!['user'] as Map : null;
    storages[id] = _storageOf(from, account, log);
    await _importChoices(folder, storages[id]!, userId: user?['id'] ?? meta?['userId'], settings: session?['settings']);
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
        log?.call('ОШИБКА · Перенос: Ключ устройства не отложен: ${e.message}');
      }
    }
  }
  if (moved.isEmpty) return false;
  final active = moved.any((a) => a['id'] == saved?['active']) ? saved!['active'] : moved.first['id'];
  await to.create(recursive: true);
  _importLook(storages[active] ?? const {}, to);
  await File('${to.path}${sep}accounts.json').writeAsString(jsonEncode({'accounts': moved, 'active': active}), flush: true);
  log?.call('Перенос: Данные клиента на Electron перенесены, учётных записей: ${moved.length}');
  return true;
}

void _importAppearance(File from, File to) {
  final old = _readJson(from);
  if (old == null || to.existsSync()) return;
  to.parent.createSync(recursive: true);
  to.writeAsStringSync(jsonEncode(appearanceFromElectron(old)));
}

// ── Настройки из localStorage прежнего клиента: после переноса его папку убирают, поэтому забрать их можно только сейчас ──

// У главной записи своё хранилище, у остальных — в своём разделе профиля (persist:acc-…)
Map<String, String> _storageOf(Directory from, Map<String, dynamic> account, void Function(String message)? log) {
  final sep = Platform.pathSeparator;
  final partition = '${account['partition'] ?? ''}'.replaceFirst('persist:', '');
  final root = RegExp(r'^acc-[\w-]{1,40}$').hasMatch(partition) ? '${from.path}${sep}Partitions$sep$partition' : from.path;
  return readLocalStorage(Directory('$root${sep}Local Storage${sep}leveldb'), log: log);
}

/// То, что человек выбрал у себя в учётной записи: включённые модули, фильтр и папка списка, звук, оттенок смайлов.
Future<void> _importChoices(Directory folder, Map<String, String> storage, {Object? userId, Object? settings}) async {
  final sep = Platform.pathSeparator;
  final user = userId is num ? userId.toInt() : null;
  int? filter(String name) {
    final key = storage.keys.where((k) => k.startsWith('${name}_${user}_')).firstOrNull;
    return user == null || key == null ? null : int.tryParse(storage[key]!);
  }

  final choices = <String, Object>{
    for (final entry in storage.entries)
      if (entry.value == '1' && RegExp(r'^mod_[\w-]+_on$').hasMatch(entry.key)) 'module-${entry.key.substring(4, entry.key.length - 3)}': true,
    if (const ['all', 'unread', 'direct', 'group'].contains(storage['chatFilter'])) 'chatFilter': storage['chatFilter']!,
    'folder': ?filter('chat_folder_filter'),
    'space': ?filter('chat_space_filter'),
    if (settings is Map && settings['soundEnabled'] == false) 'sound': false,
    if (settings is Map && settings['spacesRail'] == true) 'spacesRail': true,
  };
  if (choices.isNotEmpty) await File('${folder.path}${sep}ui.json').writeAsString(jsonEncode(choices));

  final tone = int.tryParse(storage['emoji_tone'] ?? '') ?? 0;
  Object? freq;
  try {
    freq = jsonDecode(storage['emoji_freq'] ?? '');
  } on FormatException {
    freq = null;
  }
  if (user != null && (tone > 0 || freq is Map)) {
    await File('${folder.path}${sep}emoji-$user.json').writeAsString(jsonEncode({'tone': tone, 'freq': freq is Map ? freq : const <String, Object>{}}));
  }
}

/// Общее для компьютера: акцент и узор переписки, боковая панель, скорость голосовых, звонки только по UDP.
void _importLook(Map<String, String> storage, Directory to) {
  final sep = Platform.pathSeparator;
  void merge(String name, Map<String, Object> values) {
    if (values.isEmpty) return;
    final file = File('${to.path}$sep$name');
    file.writeAsStringSync(jsonEncode({...?_readJson(file), ...values}));
  }

  final level = int.tryParse(storage['chatPatternLevel'] ?? '');
  merge('appearance.json', {
    'accent': ?storage['accent'],
    'pattern': ?storage['chatPattern'],
    'patternLevel': ?level,
    if (storage['sidebarHidden'] == '1') 'hideSidebar': true,
  });
  final speed = double.tryParse(storage['voice_speed'] ?? '');
  merge('voice.json', {'speed': ?speed});
  merge('calls.json', {if (storage['cl_udp'] == '1') 'udp': true});
}
