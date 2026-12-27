import 'dart:io';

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

  /// Часовой пояс для тихих часов на сервере (IANA); на Windows неизвестен — пустая строка.
  String get timeZone {
    if (Platform.isWindows) return '';
    try {
      final path = Link('/etc/localtime').resolveSymbolicLinksSync();
      final i = path.indexOf('zoneinfo/');
      return i < 0 ? '' : path.substring(i + 9);
    } on FileSystemException {
      return '';
    }
  }

  factory SystemInfo.current() => SystemInfo(
        name: Platform.localHostname,
        os: Platform.isWindows ? 'win32' : Platform.isMacOS ? 'darwin' : 'linux',
        osUser: Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? '',
        osRelease: RegExp(r'\d+(\.\d+)+').firstMatch(Platform.operatingSystemVersion)?.group(0) ?? '',
      );
}

/// Папка данных клиента. Своя, отдельно от папки клиента на Electron: тот продолжает работать рядом.
Directory appDataDir() {
  final env = Platform.environment;
  final override = env['CHAT_DATA_DIR'];
  if (override != null && override.isNotEmpty) return Directory(override);
  if (Platform.isWindows) return Directory('${env['APPDATA']}\\Electron Messenger');
  if (Platform.isMacOS) return Directory('${env['HOME']}/Library/Application Support/com.corpchat.electronMessenger');
  final config = env['XDG_CONFIG_HOME'];
  return Directory('${config == null || config.isEmpty ? '${env['HOME']}/.config' : config}/electron-messenger');
}
