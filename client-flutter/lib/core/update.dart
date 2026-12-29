// Обновление приложения (client/main.js, AUTO UPDATE, и client/winupdater.js): загрузка с проверкой SHA-256,
// установка на каждой системе и дистанционные команды из админки.
// Каналов два: стабильный и бета (самый новый из стабильных и бета-релизов).
//
// Откуда брать — выбирает человек в настройках (UpdateSource):
//   «Сервер» (по умолчанию) — с сервера первой учётной записи, если он раздаёт обновления сам (server/src/updates.js):
//   тогда версию и суммы берём только из подписанного описания (update_manifest.dart). Сервер недоступен, старый или
//   ничего не загружено — с GitHub.
//   «GitHub» — только оттуда: стабильный releases/latest, бета — pre-release с тегом b… своего репозитория.
// Выбор действует на обновление из настроек (и проверки самого приложения). Команда из админки всегда идёт
// с того сервера, что её прислал, а на GitHub — только если он недоступен.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'server_address.dart';
import 'update_manifest.dart';

const _repo = 'bolgov0zero/Electron-Messenger';
const _releases = 'https://api.github.com/repos/$_repo/releases/latest';

enum UpdateChannel { stable, beta }

enum UpdateSource { server, github }

/// Сервер учётной записи — возможный источник обновлений.
class UpdateServer {
  const UpdateServer(this.address, this.token);

  final String address, token;

  Uri api(String path) => ServerAddress.parse(address).api(path);
}

/// Имя этой системы в описании релиза и в адресах сервера.
String get updateSystem => Platform.isWindows ? 'win32' : (Platform.isMacOS ? 'darwin' : 'linux');

class Release {
  Release({required this.version, this.notes = '', this.published, required this.url, this.sha256, this.beta = false, this.server, this.signed});

  /// Релиз с сервера: загрузка с токеном, а описание и подпись нужны службе обновления Windows.
  final UpdateServer? server;
  final SignedRelease? signed;

  /// Релиз помечен в GitHub как pre-release.
  final bool beta;

  final String version, notes, url;
  final DateTime? published;
  /// Контрольная сумма из поля digest ассета; без неё не ставим.
  final String? sha256;
}

/// Окна, которые обновление просит показать.
enum UpdateWindow { offer, forced }

/// Версия «4.1.0-dev» — это 4, 1, 0: всё после числа отбрасывается.
bool versionGreater(String a, String b) {
  List<int> parts(String v) {
    final p = v.split('.').map((s) => int.tryParse(RegExp(r'^\d+').stringMatch(s) ?? '') ?? 0).toList();
    return [...p, 0, 0, 0].sublist(0, 3);
  }

  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] > y[i];
  }
  return false;
}

/// `sha256:...` из ответа GitHub.
String? sha256Of(Object? digest) => RegExp(r'^sha256:([0-9a-f]{64})$', caseSensitive: false).firstMatch('${digest ?? ''}')?.group(1)?.toLowerCase();

String get _assetSuffix => Platform.isWindows ? '.exe' : (Platform.isMacOS ? '.dmg' : '.deb');

/// Разбор ответа о последнем релизе: null — новее установленной нет или нет файла для этой системы.
Release? parseRelease(Map<String, dynamic> data, String current, {String? suffix}) {
  final version = '${data['tag_name'] ?? ''}'.replaceFirst(RegExp(r'^[a-zA-Z]+'), '');
  if (version.isEmpty || !versionGreater(version, current)) return null;
  final asset = (data['assets'] as List? ?? const []).whereType<Map>().where((a) => '${a['name']}'.toLowerCase().endsWith(suffix ?? _assetSuffix)).firstOrNull;
  final url = asset?['browser_download_url'];
  if (url is! String) return null;
  return Release(
      version: version,
      notes: '${data['body'] ?? ''}',
      published: DateTime.tryParse('${data['published_at'] ?? ''}'),
      url: url,
      sha256: sha256Of(asset!['digest']),
      beta: data['prerelease'] == true);
}

/// Самый новый релиз канала беты из списка: черновики и чужие pre-release (не с тегом b…) пропускаются.
Release? newestRelease(List<dynamic> list, String current, {String? suffix, bool Function(Release release)? where}) {
  Release? best;
  for (final data in list.whereType<Map>()) {
    if (data['draft'] == true) continue;
    if (data['prerelease'] == true && !RegExp(r'^b\d').hasMatch('${data['tag_name']}')) continue;
    final release = parseRelease(data.cast<String, dynamic>(), best?.version ?? current, suffix: suffix);
    if (release != null && (where == null || where(release))) best = release;
  }
  return best;
}

class Updater extends ChangeNotifier {
  Updater({required this.dir, required this.version, required this.log, required this.quit, this.releasesUrl, this.dryRun = false, this.betaByDefault = false, this.publicKey = updatePublicKey, this.temp});

  /// Где заводить папку под установщик; null — общая временная. Подмена — только в тестах: они идут разом.
  final Directory? temp;
  /// Ключ, которым подписаны релизы; подмена — только в тестах.
  final String publicKey;
  /// Серверы учётных записей по порядку добавления: обновления берутся с первого.
  List<UpdateServer> Function() servers = () => const [];
  /// Канал или источник сменили: серверам надо сообщить заново.
  void Function()? onPreferences;

  /// Бета-сборка стоит на канале беты, пока человек не выбрал другой.
  final bool betaByDefault;

  /// Обновление запущенного приложения; null — в тестах.
  static Updater? current;

  final Directory dir;
  final String version;
  final void Function(String message) log;
  final Future<void> Function() quit;
  /// Подмена источника релизов для проверки без GitHub; в обычной сборке всегда null.
  final String? releasesUrl;
  /// Проверка: всё до запуска установщика.
  final bool dryRun;

  /// Найденное обновление.
  Release? available;
  /// Красная точка: есть обновление, которое не пропустили.
  bool badge = false;
  bool checking = false;
  /// Строка под кнопкой «Проверить».
  String status = '';
  /// Ход установки из окна «Доступно обновление»: null — не начата.
  int? progress;
  String? error;
  /// Окно дистанционного обновления.
  String forcedText = '';
  int forcedPercent = 0;
  bool forcedFailed = false;
  bool _busy = false;
  Timer? _first, _every;
  final _windows = StreamController<UpdateWindow>.broadcast();

  Stream<UpdateWindow> get windows => _windows.stream;
  File get _file => File('${dir.path}${Platform.pathSeparator}update.json');

  Map<String, dynamic> get _saved {
    try {
      return (jsonDecode(_file.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  void _save(String key, String value) {
    try {
      _file.writeAsStringSync(jsonEncode({..._saved, key: value}));
    } on FileSystemException {
      // не запомнится до следующего раза
    }
  }

  String? get _skipped => _saved['skipped'] as String?;

  UpdateChannel get channel => switch (_saved['channel']) {
        'beta' => UpdateChannel.beta,
        'stable' => UpdateChannel.stable,
        _ => betaByDefault ? UpdateChannel.beta : UpdateChannel.stable,
      };

  /// Переключатель в настройках: найденное в прежнем канале забывается, новый проверяется сразу.
  Future<void> setChannel(UpdateChannel value) async {
    if (value == channel) return;
    _save('channel', value.name);
    log('Обновление: Канал — ${value == UpdateChannel.beta ? 'бета' : 'стабильный'}');
    await _recheck();
  }

  UpdateSource get source => _saved['source'] == 'github' ? UpdateSource.github : UpdateSource.server;

  Future<void> setSource(UpdateSource value) async {
    if (value == source) return;
    _save('source', value.name);
    log('Обновление: Источник — ${value == UpdateSource.github ? 'GitHub' : 'сервер'}');
    await _recheck();
  }

  /// Настройку сменили: найденное прежней забывается, новая проверяется сразу.
  Future<void> _recheck() async {
    onPreferences?.call();
    available = null;
    badge = false;
    status = '';
    progress = null;
    error = null;
    notifyListeners();
    await check(silent: true);
    if (available == null && status.isEmpty) status = 'Версия актуальна';
    notifyListeners();
  }

  /// Проверка через 10 секунд после запуска и дальше каждые два часа.
  void schedule() {
    _first = Timer(const Duration(seconds: 10), () => unawaited(check(silent: true)));
    _every = Timer.periodic(const Duration(hours: 2), (_) => unawaited(check(silent: true)));
  }

  @override
  void dispose() {
    _first?.cancel();
    _every?.cancel();
    unawaited(_windows.close());
    super.dispose();
  }

  Future<(int, Object?)> _get(Uri url, {String? token}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(url);
      request.headers.set(HttpHeaders.userAgentHeader, 'Electron');
      if (token != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close().timeout(const Duration(seconds: 20));
      final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
      Object? data;
      try {
        data = jsonDecode(body);
      } on FormatException {
        if (response.statusCode == 200) rethrow;
      }
      return (response.statusCode, data);
    } finally {
      client.close(force: true);
    }
  }

  /// Что предлагает сервер по адресу [path]. null — взять у него нечего (недоступен, старый или сам не раздаёт):
  /// тогда идём на GitHub. Чужая подпись — не «недоступен»: это ошибка, о которой надо сказать.
  Future<({Release? release})?> _offered(UpdateServer server, String path, UpdateChannel channel) async {
    final (int, Object?) answer;
    try {
      answer = await _get(server.api(path), token: server.token);
    } catch (e) {
      log('Обновление: Сервер недоступен ($e), проверяю на GitHub');
      return null;
    }
    final (status, data) = answer;
    if (status != 200 || data is! Map) {
      if (status != 404) log('Обновление: Сервер ответил $status, проверяю на GitHub');
      return null;
    }
    if (data['managed'] != true) return null;
    if (data['version'] == null) return (release: null);
    final SignedRelease signed;
    try {
      signed = await SignedRelease.verify(data['manifest'], data['signature'], publicKey: publicKey);
    } on FormatException catch (e) {
      throw UpdaterException(e.message);
    }
    // бету стабильному каналу сервер подсунуть не может
    if (signed.channel == 'beta' && channel == UpdateChannel.stable) return (release: null);
    final file = signed.files[updateSystem];
    if (file == null) return (release: null);
    final released = data['releasedAt'];
    return (
      release: Release(
          version: signed.version,
          notes: '${data['notes'] ?? ''}',
          published: released is int ? DateTime.fromMillisecondsSinceEpoch(released * 1000) : null,
          url: server.api('/client-update/v/${signed.version}/file/$updateSystem').toString(),
          sha256: file.sha256,
          beta: signed.channel == 'beta',
          server: server,
          signed: signed)
    );
  }

  /// Новее [current] в канале; null — такого нет.
  Future<Release?> _find(UpdateChannel channel, String current) async {
    final server = source == UpdateSource.server ? servers().firstOrNull : null;
    if (server != null) {
      final offered = await _offered(server, '/client-update?channel=${channel.name}', channel);
      if (offered != null) {
        final release = offered.release;
        return release != null && versionGreater(release.version, current) ? release : null;
      }
    }
    return _newest(channel, current);
  }

  /// Релиз на GitHub с этой версией (стабильный или бета); null — такого нет среди последних.
  Future<Release?> _githubVersion(String wanted) async {
    final latest = Uri.parse(releasesUrl ?? _releases);
    final (_, data) = await _get(latest.replace(pathSegments: latest.pathSegments.sublist(0, latest.pathSegments.length - 1), queryParameters: {'per_page': '30'}));
    if (data is! List) return null;
    for (final item in data.whereType<Map>()) {
      if (item['draft'] == true || (item['prerelease'] == true && !RegExp(r'^b\d').hasMatch('${item['tag_name']}'))) continue;
      final release = parseRelease(item.cast<String, dynamic>(), '0.0.0');
      if (release?.version == wanted) return release;
    }
    return null;
  }

  /// Новее [current] в канале на GitHub; null — такого нет. [where] отбирает нужный релиз.
  Future<Release?> _newest(UpdateChannel channel, String current, {bool Function(Release release)? where}) async {
    final latest = Uri.parse(releasesUrl ?? _releases);
    // Список всех релизов — тот же адрес без «latest»
    final url = channel == UpdateChannel.stable
        ? latest
        : latest.replace(pathSegments: latest.pathSegments.sublist(0, latest.pathSegments.length - 1), queryParameters: {'per_page': '30'});
    final (_, data) = await _get(url);
    if (data is Map) {
      if (data['status'] == '404' || data['message'] == 'Not Found') return null;
      if (data['message'] != null) throw HttpException('${data['message']}');
    }
    if (channel == UpdateChannel.beta) return newestRelease(data as List, current, where: where);
    final release = parseRelease((data as Map).cast<String, dynamic>(), current);
    return release != null && (where == null || where(release)) ? release : null;
  }

  Future<void> check({bool silent = false}) async {
    if (checking) return;
    checking = true;
    if (!silent) status = 'Проверяю…';
    notifyListeners();
    try {
      log('Обновление: Проверяю наличие новой версии');
      // Канал могли переключить, пока шёл запрос: тогда ответ не о том
      UpdateChannel asked;
      Release? release;
      do {
        asked = channel;
        release = await _find(asked, version);
      } while (asked != channel);
      if (release == null) {
        log('Обновление: Установлена актуальная версия $version');
        available = null;
        badge = false;
        if (!silent) status = 'Версия актуальна';
      } else {
        log('Обновление: Доступна версия ${release.version} (установлена $version)');
        // Пропущенную версию тихая проверка не предлагает
        if (!silent || _skipped != release.version) {
          available = release;
          badge = true;
          if (!silent) {
            status = 'Доступна v${release.version}';
            progress = null;
            error = null;
            _windows.add(UpdateWindow.offer);
          }
        }
      }
    } catch (e) {
      log('ОШИБКА · Обновление: Проверка не удалась ($e)');
      if (!silent) status = 'Ошибка проверки';
    }
    checking = false;
    notifyListeners();
  }

  /// «Установить» в настройках.
  void offer() {
    if (!_busy) {
      progress = null;
      error = null;
    }
    _windows.add(UpdateWindow.offer);
  }

  /// «Пропустить»: эту версию больше не напоминать.
  void skip() {
    final release = available;
    if (release == null) return;
    badge = false;
    _save('skipped', release.version);
    notifyListeners();
  }

  /// «Обновить и перезапустить».
  Future<void> install() async {
    final release = available;
    if (release == null || _busy) return;
    progress = 0;
    error = null;
    notifyListeners();
    error = await _install(release.url, known: release, onProgress: (p) {
      progress = p;
      notifyListeners();
    }, onRestarting: () {});
    notifyListeners();
  }

  /// Команда из админки, ход ей же и сообщаем. [version] — поставить эту версию с сервера [server]
  /// (не обязательно раздаваемую всем); [url] — адрес релиза на GitHub от сервера, который сам не раздаёт.
  Future<void> force(String? url, {String? version, UpdateServer? server, required void Function(int percent, String status, String? error) report, required void Function(String text) notice}) async {
    if (_busy) return;
    log('Обновление: Сервер запросил обновление приложения');
    Release? target;
    if (version != null && server != null) {
      try {
        // бету ставим, только когда админ назвал её сам
        final offered = await _offered(server, '/client-update/v/${Uri.encodeComponent(version)}', UpdateChannel.beta);
        // сервер ничего не ответил по существу — ту же версию берём с GitHub
        target = offered == null ? await _githubVersion(version) : offered.release;
      } catch (e) {
        log('ОШИБКА · Обновление: Не удалось получить версию $version ($e)');
      }
      if (target == null || target.version != version) {
        notice('Обновление недоступно: не удалось получить версию $version');
        report(0, 'error', 'не удалось получить версию $version');
        return;
      }
      url = target.url;
    } else if (url == null) {
      await check();
      url = available?.url;
      if (url == null) {
        notice('Обновление недоступно: файл не найден в релизе');
        report(0, 'error', 'файл не найден в релизе');
        return;
      }
    }
    forcedText = 'Загрузка обновления…';
    forcedPercent = 0;
    forcedFailed = false;
    _windows.add(UpdateWindow.forced);
    notifyListeners();
    report(0, 'downloading', null);
    final problem = await _install(url, known: target, onProgress: (p) {
      forcedPercent = p;
      if (p >= 100) forcedText = 'Установка…';
      report(p, p >= 100 ? 'installing' : 'downloading', null);
      notifyListeners();
    }, onRestarting: () {
      forcedText = 'Перезапуск…';
      report(100, 'restarting', null);
      notifyListeners();
    });
    if (problem != null) {
      forcedText = 'Ошибка: $problem';
      forcedFailed = true;
      report(0, 'error', problem);
      notifyListeners();
    }
  }

  bool _trusted(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return false;
    final local = releasesUrl == null ? null : Uri.parse(releasesUrl!);
    if (local != null) return u.origin == local.origin;
    return u.scheme == 'https' && u.host == 'github.com' && u.path.startsWith('/$_repo/releases/download/');
  }

  /// null — установка пошла; иначе что помешало.
  Future<String?> _install(String url, {Release? known, required void Function(int percent) onProgress, required void Function() onRestarting}) async {
    known ??= available?.url == url ? available : null;
    // релизу с сервера верим по подписи описания, остальное — только с GitHub
    if (known?.server == null && !_trusted(url)) {
      log('ОШИБКА · Обновление: Отклонён недоверенный адрес');
      return 'Недоверенный адрес обновления';
    }
    _busy = true;
    try {
      // Ставим только файл, адрес и сумма которого получены от GitHub: при дистанционном обновлении адрес
      // приходит от сервера, сверяем его со свежим ответом
      var release = known;
      if (release?.url != url) {
        try {
          release = await _newest(UpdateChannel.stable, '0.0.0', where: (r) => r.url == url);
          if (release == null && channel == UpdateChannel.beta) release = await _newest(channel, '0.0.0', where: (r) => r.url == url);
        } catch (e) {
          return 'Не удалось проверить обновление: $e';
        }
      }
      if (release == null || release.url != url) return 'Адрес обновления не совпадает с найденным. Проверьте обновление ещё раз';
      // Админка предлагает последний стабильный релиз, а стоять может бета новее: назад не откатываемся
      if (versionGreater(version, release.version)) return 'Установлена более новая версия';
      final expected = release.sha256;
      if (expected == null) return 'У релиза нет контрольной суммы, установка остановлена';

      // Windows, установка «для всех»: ставит служба, без запроса прав. Не вышло до начала установки — обычный путь.
      // С GitHub служба качает сама; релиз с сервера ей приносим готовым вместе с подписью
      final service = Platform.isWindows && !dryRun && WindowsUpdater.available() && (release.server == null || WindowsUpdater.takesFiles());
      if (service && release.server == null) {
        if (await _viaService(release, onProgress, onRestarting) case (true, final problem)) return problem;
      }

      final folder = await _freshFolder();
      final file = File('${folder.path}${Platform.pathSeparator}${service ? 'setup.exe' : 'electron-update$_assetSuffix'}');
      log('Обновление: Начата загрузка установочного файла${release.server == null ? '' : ' с сервера'}');
      try {
        await _download(url, file, onProgress, token: release.server?.token);
      } catch (e) {
        final spare = release.server == null ? null : await _githubVersion(release.version).catchError((_) => null);
        if (spare == null) rethrow;
        log('Обновление: Сервер не отдал файл ($e), беру эту версию с GitHub');
        _busy = false;
        return await _install(spare.url, known: spare, onProgress: onProgress, onRestarting: onRestarting);
      }
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString() != expected) {
        await file.delete();
        throw const UpdaterException('Контрольная сумма файла не совпала, установка остановлена');
      }
      log('Обновление: Контрольная сумма совпала');
      if (service && release.signed != null) {
        await File('${folder.path}${Platform.pathSeparator}update.json').writeAsString(release.signed!.manifest);
        await File('${folder.path}${Platform.pathSeparator}update.json.sig').writeAsString(release.signed!.signature);
        if (await _viaService(release, onProgress, onRestarting, folder: folder.path) case (true, final problem)) return problem;
      }
      onProgress(100);
      log('Обновление: Файл загружен, запускаю установку, приложение перезапустится');
      onRestarting();
      // Чтобы сообщение «перезапускаюсь» успело уйти на сервер
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (dryRun) {
        stdout.writeln('SMOKE установка: ${file.path}, ${await file.length()} байт');
        return null;
      }
      await _apply(file);
      return null;
    } on UpdaterException catch (e) {
      log('ОШИБКА · Обновление: Не установлено (${e.message})');
      return e.message;
    } catch (e) {
      log('ОШИБКА · Обновление: Не установлено ($e)');
      return '$e';
    } finally {
      _busy = false;
    }
  }

  /// Установка службой. (true, ошибка или null) — она взялась; (false, …) — не вышло, ставим обычным путём.
  Future<(bool, String?)> _viaService(Release release, void Function(int percent) onProgress, void Function() onRestarting, {String? folder}) async {
    try {
      log('Обновление: Передаю службе обновления');
      await WindowsUpdater.update(beta: release.beta, folder: folder, onProgress: onProgress, onInstalling: () {
        log('Обновление: Служба начала установку, приложение перезапустится');
        onRestarting();
      });
      return (true, null);
    } on UpdaterException catch (e) {
      log('ОШИБКА · Обновление: Служба обновления: ${e.message}');
      return (e.installing, e.message);
    }
  }

  /// Новая папка под установщик: по заранее известному имени в общей /tmp другой пользователь мог бы подложить свой файл
  /// и подменить его после проверки суммы. Папки прошлых обновлений убираются.
  Future<Directory> _freshFolder() async {
    final root = temp ?? Directory.systemTemp;
    try {
      await for (final old in root.list(followLinks: false)) {
        if (old is! Directory || !old.path.split(Platform.pathSeparator).last.startsWith('electron-update-')) continue;
        try {
          await old.delete(recursive: true);
        } on FileSystemException {
          // чужая или занята
        }
      }
    } on FileSystemException {
      // уборка не обязательна
    }
    final folder = await root.createTemp('electron-update-');
    // Писать может только хозяин; читать нужно и установщику apt, который работает от своей учётной записи
    if (Platform.isLinux) await Process.run('/bin/chmod', ['755', folder.path]);
    return folder;
  }

  // Три попытки: сеть хранилища релизов иногда обрывает соединение
  Future<void> _download(String url, File file, void Function(int percent) onProgress, {String? token}) async {
    for (var attempt = 1;; attempt++) {
      try {
        onProgress(0);
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
        try {
          final request = await client.getUrl(Uri.parse(url));
          request.headers.set(HttpHeaders.userAgentHeader, 'Electron');
          if (token != null) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
          final response = await request.close();
          if (response.statusCode != 200) throw UpdaterException('сервер ответил ${response.statusCode}');
          final total = response.contentLength;
          var received = 0, shown = 0;
          final sink = file.openWrite();
          try {
            await for (final chunk in response.timeout(const Duration(seconds: 60))) {
              sink.add(chunk);
              received += chunk.length;
              // 100 скажем после проверки суммы
              final percent = total > 0 ? (received * 100 ~/ total).clamp(0, 99) : 0;
              if (percent != shown) onProgress(shown = percent);
            }
          } finally {
            await sink.close();
          }
          return;
        } finally {
          client.close(force: true);
        }
      } on UpdaterException {
        rethrow;
      } catch (e) {
        if (attempt >= 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 1500 * attempt));
      }
    }
  }

  /// Запуск установщика и перезапуск.
  Future<void> _apply(File file) async {
    if (Platform.isWindows) {
      // Антивирус может держать только что скачанный файл
      for (var i = 0;; i++) {
        try {
          await Process.start(file.path, ['/S'], mode: ProcessStartMode.detached);
          break;
        } on ProcessException {
          if (i >= 4) rethrow;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      await quit();
    } else if (Platform.isLinux) {
      // Абсолютные пути: после перезапуска PATH бывает урезан. Пароль спросит системное окно PolicyKit
      final env = {'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${Platform.environment['PATH'] ?? ''}'};
      final pkexec = File('/usr/bin/pkexec').existsSync() ? '/usr/bin/pkexec' : 'pkexec';
      final apt = File('/usr/bin/apt-get').existsSync() ? '/usr/bin/apt-get' : 'apt-get';
      final result = await Process.run(pkexec, [apt, 'install', '-y', file.path], environment: env);
      if (result.exitCode != 0) throw UpdaterException('Установка отменена или не удалась (код ${result.exitCode})');
      await relaunch('--after-update');
    } else {
      await _applyDmg(file);
    }
  }

  Future<void> _applyDmg(File file) async {
    Future<String> run(String tool, List<String> args) async {
      final result = await Process.run(tool, args);
      if (result.exitCode != 0) throw UpdaterException('$tool: ${'${result.stderr}'.trim()}');
      return '${result.stdout}';
    }

    final out = await run('/usr/bin/hdiutil', ['attach', file.path, '-nobrowse']);
    final mount = out.split('\n').map((l) => RegExp(r'\t(/Volumes/.+)').firstMatch(l)?.group(1)?.trim()).nonNulls.lastOrNull;
    if (mount == null) throw const UpdaterException('Не удалось смонтировать DMG');
    String target;
    try {
      final app = Directory(mount).listSync().whereType<Directory>().where((d) => d.path.endsWith('.app')).firstOrNull;
      if (app == null) throw const UpdaterException('Приложение не найдено в DMG');
      final name = app.path.split('/').last;
      target = '/Applications/$name';
      final staged = '/Applications/.$name.new';
      // Копируем рядом и подменяем целиком: поверх старого остались бы файлы прежней версии
      await run('/bin/rm', ['-rf', staged]);
      await run('/usr/bin/ditto', [app.path, staged]);
      await run('/bin/rm', ['-rf', target]);
      await run('/bin/mv', [staged, target]);
      await Process.run('/usr/bin/xattr', ['-dr', 'com.apple.quarantine', target]);
    } finally {
      await Process.run('/usr/bin/hdiutil', ['detach', mount, '-quiet']);
    }
    final binary = Directory('$target/Contents/MacOS').listSync().whereType<File>().first.path;
    await relaunch('--after-update', executable: binary);
  }

  /// Новая копия дожидается, пока эта отпустит замок, поэтому выходим сразу после запуска.
  Future<void> relaunch(String flag, {String? executable}) async {
    await Process.start(executable ?? Platform.resolvedExecutable, [flag], mode: ProcessStartMode.detached);
    await quit();
  }
}

class UpdaterException implements Exception {
  const UpdaterException(this.message, {this.installing = false});

  final String message;
  /// Ошибка уже после начала установки: обычным путём повторять нельзя.
  final bool installing;

  @override
  String toString() => message;
}

/// Служба ElectronUpdater (updater/): клиент только запускает её и читает ход из файла состояния.
class WindowsUpdater {
  static const _service = 'ElectronUpdater';

  static String get _dir => '${Platform.environment['ProgramW6432'] ?? Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\Electron Updater';

  static String _text(File file) {
    final bytes = file.readAsBytesSync();
    final text = bytes.length > 1 && bytes[0] == 0xFF && bytes[1] == 0xFE
        ? String.fromCharCodes([for (var i = 2; i + 1 < bytes.length; i += 2) bytes[i] | (bytes[i + 1] << 8)])
        : utf8.decode(bytes, allowMalformed: true);
    return text.replaceAll('\u0000', '').trim();
  }

  /// Служба поставлена именно для этой копии клиента.
  static bool available() {
    try {
      String same(String path) => path.replaceAll('/', r'\').replaceAll(RegExp(r'\\+$'), '').toLowerCase();
      return same(_text(File('$_dir\\app-dir.txt'))) == same(File(Platform.resolvedExecutable).parent.path);
    } catch (_) {
      return false;
    }
  }

  /// Служба умеет ставить принесённый файл (отметку пишет установщик). Прежняя такой аргумент пропустила бы
  /// и поставила последний релиз с GitHub, поэтому без отметки её не зовём.
  static bool takesFiles() {
    try {
      return (int.tryParse(_text(File('$_dir\\service-api.txt'))) ?? 0) >= 2;
    } catch (_) {
      return false;
    }
  }

  static Map? _status() {
    try {
      return jsonDecode(File('$_dir\\status.json').readAsStringSync()) as Map;
    } catch (_) {
      return null;
    }
  }

  /// [beta] — ставить бета-релиз: служба из клиента 3.99.0 этого не умеет, тогда он ставится установщиком.
  /// [folder] — папка с setup.exe, update.json и подписью: служба проверит и поставит их, в сеть не выходя.
  static Future<void> update({bool beta = false, String? folder, required void Function(int percent) onProgress, required void Function() onInstalling}) async {
    final previous = _status()?['run'];
    final sc = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\sc.exe';
    final started = await Process.run(sc, ['start', _service, if (folder != null) ...['file', folder] else if (beta) 'beta']);
    final running = started.exitCode == 1056; // уже работает
    // служба занята другим обновлением: наш файл она не получила
    if (running && folder != null) throw const UpdaterException('служба обновления занята');
    if (started.exitCode != 0 && !running) throw UpdaterException('служба обновления не запустилась (код ${started.exitCode})');
    var installing = false;
    var changedAt = DateTime.now();
    var last = '';
    UpdaterException fail(String message) => UpdaterException(message, installing: installing);
    while (true) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final s = _status();
      final fresh = s != null && (running || s['run'] != previous);
      final mark = fresh ? '${s['state']}:${s['percent']}' : '';
      if (mark != last) {
        last = mark;
        changedAt = DateTime.now();
      }
      if (DateTime.now().difference(changedAt) > (fresh ? const Duration(minutes: 10) : const Duration(seconds: 30))) throw fail('служба обновления не отвечает');
      if (!fresh) continue;
      switch (s['state']) {
        case 'downloading':
          onProgress((s['percent'] as num?)?.toInt() ?? 0);
        case 'installing':
          if (!installing) {
            installing = true;
            onProgress(100);
            onInstalling();
          }
        case 'done':
          return;
        case 'uptodate':
          throw fail('служба считает установленную версию последней');
        case 'error':
          throw fail('${s['error'] ?? 'ошибка службы обновления'}');
      }
    }
  }
}
