// «Высокая доступность» (main.js): на сетевой диск уходит только переносимое — ключ профиля и оформление,
// в папку <диск>:\Electron\<пользователь Windows>\. Пароль и токен туда не попадают. Формат — как у клиента на Electron.
import 'dart:convert';
import 'dart:io';

/// Вид шифрования, который открывается на другом компьютере (DPAPI-NG на учётную запись домена).
const haRoaming = 'dpapi-ng';

/// Профиль с диска; key — null, если открыть его здесь нечем (зашифровал другой компьютер вне домена).
class HaProfile {
  const HaProfile({required this.server, required this.username, this.key});

  final String server;
  final String username;
  final String? key;
}

class HaDisk {
  HaDisk(this.dir, {required this.seal, required this.open, this.log});

  final Directory dir;
  /// Зашифровать средствами системы: (вид, base64).
  final Future<(String, String)> Function(String plain) seal;
  /// Расшифровать по виду; null — не получилось.
  final Future<String?> Function(String kind, String data) open;
  final void Function(String message)? log;

  File get _file => File('${dir.path}${Platform.pathSeparator}profile.json');
  /// Оформление едет за человеком, в формате app-settings.json.
  File get settings => File('${dir.path}${Platform.pathSeparator}app-settings.json');

  Map<String, dynamic>? _read() {
    try {
      final value = jsonDecode(_file.readAsStringSync());
      return value is Map<String, dynamic> ? value : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<HaProfile?> load() async {
    final json = _read();
    if (json == null) return null;
    String? key;
    final sealed = json['key'];
    if (sealed is Map && sealed['data'] is String) {
      final data = sealed['data'] as String;
      key = sealed['enc'] == 'plain' ? data : await open('${sealed['enc']}', data);
      // Ключ, привязанный к этому компьютеру, переписывается так, чтобы открылся и на другом
      if (key != null && sealed['enc'] != haRoaming) await _upgrade(json, key);
    }
    return HaProfile(server: '${json['server'] ?? ''}', username: '${json['username'] ?? ''}', key: key);
  }

  Future<void> _upgrade(Map<String, dynamic> json, String key) async {
    try {
      final (kind, data) = await seal(key);
      if (kind != haRoaming) return;
      await _write({...json, 'key': {'enc': kind, 'data': data}});
      log?.call('ключ профиля перезаписан для учётной записи домена');
    } catch (e) {
      log?.call('ключ профиля не перезаписан: $e');
    }
  }

  Future<void> _write(Map<String, dynamic> json) async {
    await dir.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(_file.path);
  }

  /// Без [profileKey] прежний ключ остаётся.
  Future<bool> save({required String server, required String username, String? profileKey}) async {
    try {
      final next = {'v': 1, 'server': server, 'username': username, 'key': _read()?['key']};
      if (profileKey != null) {
        final (kind, data) = await seal(profileKey);
        next['key'] = {'enc': kind, 'data': data};
      }
      await _write(next);
      return true;
    } catch (e) {
      log?.call('профиль на диске не сохранён: $e');
      return false;
    }
  }

  Future<void> clear() async {
    try {
      await _file.delete();
    } on FileSystemException {
      // файла или диска нет
    }
  }
}

class Drive {
  const Drive(this.letter, this.volume, this.kind);

  final String letter;
  final String volume;
  /// removable, local, network, optical или other.
  final String kind;

  String get kindLabel => const {'removable': 'Съёмный', 'local': 'Локальный', 'network': 'Сетевой', 'optical': 'Оптический'}[kind] ?? 'Диск';
}

/// Выбор диска в окне входа. null — режима на этой системе нет (он только на Windows).
class HaSetup {
  const HaSetup({required this.current, required this.drives, required this.apply});

  /// Буква включённого диска.
  final String? current;
  final List<Drive> Function() drives;
  /// Записать выбор (null — выключить) и перезапуститься; false — не записалось.
  final Future<bool> Function(String? letter) apply;
}

HaSetup? haSetup;
