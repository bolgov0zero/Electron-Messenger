import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/format.dart';

/// Что клиент сообщает серверу о компьютере: при входе (ключ устройства) и в client_info.
/// Названия систем — как у Node (win32, darwin), их ждёт сервер.
class SystemInfo {
  const SystemInfo({required this.name, required this.os, required this.osUser, required this.osRelease});

  final String name;
  final String os;
  final String osUser;
  final String osRelease;

  /// Куда поставлено приложение на Windows («для всех» или в профиль) — для админки.
  String? get installScope {
    if (!Platform.isWindows) return null;
    final exe = Platform.resolvedExecutable.toLowerCase();
    final env = Platform.environment;
    final system = [env['ProgramFiles'] ?? r'C:\Program Files', env['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)'];
    return system.any((dir) => exe.startsWith(dir.toLowerCase())) ? 'system' : 'profile';
  }

  /// Адрес сервера, заданный именем установщика (server.cfg рядом с приложением, только Windows).
  String? get presetServer {
    if (!Platform.isWindows) return null;
    try {
      return presetServerAddress(File('${File(Platform.resolvedExecutable).parent.path}\\server.cfg').readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  /// Часовой пояс для тихих часов на сервере (IANA, «Europe/Samara»); не определился — пустая строка.
  String get timeZone {
    if (Platform.isIOS) return iosTimeZone;
    if (Platform.isWindows) return _windowsTimeZone();
    try {
      final path = Link('/etc/localtime').resolveSymbolicLinksSync();
      final i = path.indexOf('zoneinfo/');
      return i < 0 ? '' : path.substring(i + 9);
    } on FileSystemException {
      return '';
    }
  }

  /// На iOS файл пояса из песочницы не прочитать: его сообщает система при запуске.
  static var iosTimeZone = '';

  factory SystemInfo.current() => SystemInfo(
        // У приложения на iOS имя узла — «localhost»
        name: Platform.isIOS ? 'iPhone' : Platform.localHostname,
        os: Platform.isIOS ? 'ios' : Platform.isWindows ? 'win32' : Platform.isMacOS ? 'darwin' : 'linux',
        osUser: Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? '',
        osRelease: RegExp(r'\d+(\.\d+)+').firstMatch(Platform.operatingSystemVersion)?.group(0) ?? '',
      );
}

typedef _DefaultZoneC = Int32 Function(Pointer<Utf16> result, Int32 capacity, Pointer<Int32> status);
typedef _DefaultZone = int Function(Pointer<Utf16> result, int capacity, Pointer<Int32> status);

// Windows называет пояса по-своему; имя IANA даёт системная библиотека ICU (Windows 10 1903 и новее)
String _windowsTimeZone() {
  try {
    final zone = DynamicLibrary.open('icu.dll').lookupFunction<_DefaultZoneC, _DefaultZone>('ucal_getDefaultTimeZone');
    return using((arena) {
      final buffer = arena<Uint16>(128).cast<Utf16>();
      final status = arena<Int32>();
      final length = zone(buffer, 128, status);
      if (status.value > 0 || length <= 0 || length >= 128) return '';
      final name = buffer.toDartString(length: length);
      return name == 'Etc/Unknown' ? '' : name;
    });
  } on ArgumentError {
    return ''; // на этой Windows такой библиотеки нет
  }
}

/// Папка приложения на iOS. Переменные окружения (HOME в том числе) Dart там не отдаёт — путь сообщает система,
/// и задать его нужно до первого обращения к папкам.
var iosHome = '';

/// Папка кэша медиа. Отдельно от данных: на Windows она не должна уезжать с перемещаемым профилем домена,
/// а на macOS и Linux система вправе чистить её сама.
Directory appCacheDir() {
  final env = Platform.environment;
  final sep = Platform.pathSeparator;
  final override = env['CHAT_DATA_DIR'];
  if (override != null && override.isNotEmpty) return Directory('$override${sep}media');
  if (Platform.isIOS) return Directory('$iosHome/Library/Caches/media');
  if (Platform.isWindows) return Directory('${env['LOCALAPPDATA']}\\Electron Messenger\\media');
  if (Platform.isMacOS) return Directory('${env['HOME']}/Library/Caches/com.corpchat.electronMessenger/media');
  final cache = env['XDG_CACHE_HOME'];
  return Directory('${cache == null || cache.isEmpty ? '${env['HOME']}/.cache' : cache}/electron-messenger/media');
}

/// Папка данных клиента. Своя, отдельно от папки клиента на Electron: тот продолжает работать рядом.
Directory appDataDir() {
  final env = Platform.environment;
  final override = env['CHAT_DATA_DIR'];
  if (override != null && override.isNotEmpty) return Directory(override);
  // Песочница приложения: вне Documents, Library и tmp писать нельзя
  if (Platform.isIOS) return Directory('$iosHome/Library/Application Support/Electron Messenger');
  if (Platform.isWindows) return Directory('${env['APPDATA']}\\Electron Messenger');
  if (Platform.isMacOS) return Directory('${env['HOME']}/Library/Application Support/com.corpchat.electronMessenger');
  final config = env['XDG_CONFIG_HOME'];
  return Directory('${config == null || config.isEmpty ? '${env['HOME']}/.config' : config}/electron-messenger');
}
