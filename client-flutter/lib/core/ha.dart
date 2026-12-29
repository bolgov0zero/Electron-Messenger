// «Высокая доступность» (main.js): на сетевой диск уходит только переносимое — ключ профиля и оформление,
// в папку <диск>:\Electron\<пользователь Windows>\. Пароль и токен туда не попадают.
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
  HaDisk(this.dir, {required this.seal, required this.open, this.log, this.owner});

  final Directory dir;
  /// SID учётной записи домена: им помечается папка, чтобы тёзка из другого домена взял другую. Вне домена — null.
  final String? owner;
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

  /// Адрес сервера берётся из зашифрованного вместе с ключом: подменив открытое поле в файле, ключ на чужой сервер
  /// не выманить. Незашифрованный ключ и ключ без адреса не принимаются — вошедший клиент выпишет их заново.
  Future<HaProfile?> load() async {
    final json = _read();
    if (json == null) return null;
    var server = '${json['server'] ?? ''}';
    String? key;
    final sealed = json['key'];
    if (sealed is Map && sealed['data'] is String) {
      final plain = await open('${sealed['enc']}', sealed['data'] as String);
      if (plain != null) {
        try {
          if (jsonDecode(plain) case {'server': final String inner, 'key': final String value}) {
            server = inner;
            key = value;
          }
        } on FormatException {
          // ключ прежнего вида
        }
      }
      if (key != null) {
        await _claim();
        // Ключ, привязанный к этому компьютеру, переписывается так, чтобы открылся и на другом
        if (sealed['enc'] != haRoaming) await _upgrade(json, plain!);
      }
    }
    return HaProfile(server: server, username: '${json['username'] ?? ''}', key: key);
  }

  Future<void> _claim() async {
    final sid = owner;
    if (sid == null) return;
    try {
      await haOwnerFile(dir).writeAsString(sid, flush: true);
    } on FileSystemException catch (e) {
      log?.call('ОШИБКА · Диск: Владелец папки не отмечен: $e');
    }
  }

  Future<void> _upgrade(Map<String, dynamic> json, String plain) async {
    try {
      final (kind, data) = await seal(plain);
      if (kind != haRoaming) return;
      await _write({...json, 'key': {'enc': kind, 'data': data}});
      log?.call('Диск: Ключ профиля перезаписан для учётной записи домена');
    } catch (e) {
      log?.call('ОШИБКА · Диск: Ключ профиля не перезаписан: $e');
    }
  }

  Future<void> _write(Map<String, dynamic> json) async {
    await dir.create(recursive: true);
    await _claim();
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(_file.path);
  }

  Future<bool> save({required String server, required String username, required String profileKey}) async {
    try {
      final (kind, data) = await seal(jsonEncode({'server': server, 'key': profileKey}));
      await _write({'v': 2, 'server': server, 'username': username, 'key': {'enc': kind, 'data': data}});
      return true;
    } catch (e) {
      log?.call('ОШИБКА · Диск: Профиль не сохранён: $e');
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

File haOwnerFile(Directory dir) => File('${dir.path}${Platform.pathSeparator}owner');

/// Имя папки человека на диске. Имя в Windows может совпасть у разных людей (два домена, локальные «admin»):
/// [holder] — кто уже занял папку с этим именем, [sid] — своя учётная запись домена (вне домена — null).
String haFolderName(String user, String domain, {String? holder, String? sid}) =>
    holder == null || holder.isEmpty || holder == sid || domain.isEmpty ? user : '$user.$domain';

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
