import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../platform/system_info.dart';
import '../platform/video_prep.dart';
import 'announcements.dart';
import 'api.dart';
import 'calls.dart';
import 'chat_cache.dart';
import 'conversation.dart';
import 'flag.dart';
import 'media_cache.dart';
import 'models.dart';
import 'outbox.dart';
import 'recording.dart';
import 'secret_chats.dart';
import 'secret_store.dart';
import 'server_address.dart';
import 'socket.dart';
import 'uploads.dart';
import 'format.dart';
import 'ha.dart';
import 'gif.dart';
import '../platform/mobile.dart';

enum Phase { loading, signedOut, passwordChange, signedIn }

class Activity extends ChangeNotifier {
  void stir() => notifyListeners();
}

/// Бета-сборка: стоит на канале беты и помечает свой номер.
const clientBeta = bool.fromEnvironment('BETA');
/// Установочные сборки задают версию сами (tool/package.sh).
const _version = String.fromEnvironment('VERSION', defaultValue: '4.0.0-dev');
/// Номер, который видят человек и сервер: у беты с припиской, по ней она заметна в списке клиентов админки.
const clientVersion = clientBeta ? '$_version-beta' : _version;

/// Всё, что относится к одной учётной записи: вход, ключ устройства, соединение, список чатов.
/// Правила входа и продления — как в client/src/app.js (keyRotate, refreshToken, logout, connectWS).
class AccountSession extends ChangeNotifier {
  AccountSession({
    required this.store,
    required this.cache,
    required this.system,
    ApiClient? api,
    this.refreshEvery = const Duration(hours: 24),
    this.pingEvery = const Duration(seconds: 20),
    this.retryStep = const Duration(seconds: 1),
    this.awayDelay = const Duration(seconds: 5),
    this.log,
  }) : api = api ?? ApiClient();

  final SecretStore store;
  final ChatCache cache;
  final SystemInfo system;
  final ApiClient api;
  final Duration refreshEvery, pingEvery, retryStep;
  /// Через сколько после потери фокуса собеседники увидят «отошёл».
  final Duration awayDelay;
  /// Вышли по кнопке (до показа окна входа): при нескольких записях эта убирается.
  void Function()? onLeft;
  /// Уведомление системы (заголовок, текст, чат) и звук нового сообщения: показывает оболочка приложения.
  void Function(String title, String body, int? chatId)? onAlert;
  void Function()? onBeep;
  /// Команды из админки: обновиться (адрес файла прислал сервер) и перезапуститься.
  /// [version] — поставить эту версию с этого сервера; [url] — релиз на GitHub.
  void Function(String? url, String? version)? onForceUpdate;
  /// Канал обновлений приложения: сервер по нему решает, какую версию предлагать.
  String Function()? updateChannel;
  void Function()? onForceRestart;

  /// Журнал работы для админки этого сервера (только приложение: в тестах и без него — пусто).
  String Function()? onJournal;

  /// Ход дистанционного обновления — в админку.
  void reportUpdate(int percent, String status, String? error) => _socket?.send({'type': 'update_progress', 'pct': percent, 'status': status, 'error': error});

  void notice(String text) => _notices.add(text);
  final void Function(String message)? log;

  Phase phase = Phase.loading;
  Session? session;
  List<Chat> chats = const [];
  /// Открытая переписка; null — не открыт ни один чат.
  Conversation? conversation;

  /// Темы комнат.
  final topics = <int, List<Chat>>{};
  /// Комната, темы которой сейчас вместо списка чатов.
  int? activeRoom;
  /// Кого заблокировали.
  var blocked = <int>{};
  var blockedPeople = <Map<String, dynamic>>[];
  /// Уведомления: показывать ли текст и тихие часы (минуты от полуночи) — общие с телефоном, хранятся на сервере.
  var pushPrefs = <String, dynamic>{'show_text': true, 'quiet_from': null, 'quiet_to': null};
  /// Люди, которых видно этой учётной записи (GET /users): свои, контакты и знакомые по общим чатам.
  var people = <Map<String, dynamic>>[];
  /// Личные папки: [{id, name, icon, color, chat_ids}], по порядку.
  var folders = <Map<String, dynamic>>[];
  /// Пространства этой учётной записи.
  var spaces = <Map<String, dynamic>>[];
  Timer? _foldersReload;
  var _folderWrites = 0;
  /// Объявления: права, всплывающее окно и полосы.
  late final announcements = Announcements(request);
  /// Модули, которые включил администратор.
  var modules = <Map<String, dynamic>>[];
  /// Голосовые включает и выключает администратор.
  var voiceEnabled = true;
  Timer? _muteTimer;

  /// Где остановились в чатах, из которых ушли, оставив ниже больше 300 точек истории (savePos).
  final places = <int, FeedPlace>{};
  /// Неотправленные сообщения.
  late final Outbox outbox = Outbox(send: send);
  /// Набранное и не отправленное — по чатам.
  final drafts = <int, String>{};
  /// Черновики переживают перезапуск (localStorage «chat_drafts»).
  File? _draftsFile;
  var _emptySwept = false;
  /// Приложенные к сообщению, но ещё не отправленные файлы.
  late final uploads = Uploads(
    request: request,
    prepare: prepareVideo,
    endpoint: (path) => session == null ? null : _server.api(path),
    token: () => session?.token,
  );
  /// Ключи и расшифровка секретных чатов этой учётной записи.
  late final SecretChats secrets = SecretChats(
    store: store,
    request: request,
    deviceId: deviceId,
    deviceLabel: Platform.isIOS ? 'iPhone' : (Platform.isMacOS ? 'Mac' : (Platform.isWindows ? 'Windows' : 'Linux')),
    notice: (text) => _notices.add(text),
    token: () => session?.token,
    onGranted: (_) => unawaited(loadChats()),
    log: log,
  )..addListener(_notify);
  /// Звонки этой учётной записи: настройки, сигналы, идущий и входящий звонок.
  late final Calls calls = Calls(
    request: request,
    notice: (text) => _notices.add(text),
    chatById: (id) => chats.where((c) => c.id == id).firstOrNull,
    people: () => people,
    myId: () => session?.userId ?? 0,
    soundOn: () => soundEnabled,
    avatarFile: _avatarFile,
    avatarCached: _avatarCached,
    alert: (title, body, chatId) {
      if (!_viewing) onAlert?.call(title, body, chatId);
    },
  )..addListener(_notify);
  /// Собеседник ввёл код и ждёт подтверждения: окно показывает тот, кто слушает.
  Stream<SecretRedeemed> get secretRequests => _secretRequests.stream;
  final _secretRequests = StreamController<SecretRedeemed>.broadcast();
  /// Меняется от «печатает», «в сети» и «был(а) в сети». Это приходит постоянно, поэтому перерисовывает не весь экран,
  /// а только те места, что это показывают. Всё остальное сообщает сама запись.
  final activity = Activity();

  /// Кто сейчас печатает: чат → имена.
  final typing = <int, Map<String, Timer>>{};
  /// Кто из них записывает голосовое.
  final typingVoice = <int, Set<String>>{};
  /// Их номера — для аватарок в поле ввода: чат → имя → номер.
  final typingUsers = <int, Map<String, int>>{};
  /// «в сети N из M» открытой группы.
  final online = <int, ({int online, int total})>{};
  /// Когда человека видели в последний раз, секунды.
  Map<int, int> lastSeen = {};
  /// Кто в сети: номер человека → online | away.
  Map<int, String> presence = {};
  /// Кто из тех, что в сети, сидит с телефона.
  Set<int> presenceMobile = {};
  /// У кого есть фото: 'u5' или 'c3' → версия файла.
  Map<String, int> avatars = const {};
  LinkState link = LinkState.offline;
  String lastServer = '';
  String lastUsername = '';

  /// События сокета для тех, кому нужно больше, чем список чатов (лента, уведомления).
  Stream<Map<String, dynamic>> get events => _events.stream;
  final _events = StreamController<Map<String, dynamic>>.broadcast();

  ChatSocket? _socket;
  Timer? _refresh, _reload, _status;
  Future<bool>? _keyOperation;
  var _viewing = true, _shownAway = false, _idle = false;
  Timer? _away;
  var _epoch = 0; // растёт при выходе: ответы прежнего входа не применяются
  var _disposed = false;

  int get userId => session!.userId;
  ServerAddress get _server => ServerAddress.parse(session!.server);
  /// Адрес сайта сервера: для ссылок, которые открывают в браузере.
  /// Режим «Высокая доступность»: профиль на сетевом диске. null — выключен.
  HaDisk? ha;

  String get siteUrl => '${_server.file('')}';

  // ── Запуск и вход ──

  /// Сохранённый вход показывается сразу (и без связи — из кэша), затем вход по ключу устройства, иначе окно входа.
  Future<void> start() async {
    final last = _decode(await store.read('last'));
    lastServer = last['server'] as String? ?? system.presetServer ?? '';
    lastUsername = last['username'] as String? ?? '';
    final saved = Session.fromJson(_decode(await store.read('session')));
    if (saved != null) {
      _enter(saved);
      return;
    }
    if (ha case final disk?) {
      final profile = await disk.load();
      if (profile != null && lastUsername.isEmpty) lastUsername = profile.username;
      if (profile != null && profile.server.isNotEmpty) lastServer = profile.server;
    }
    if (await keyLogin()) return;
    _show(Phase.signedOut);
  }

  Map<String, dynamic> _decode(String? json) {
    if (json == null) return const {};
    try {
      final value = jsonDecode(json);
      return value is Map<String, dynamic> ? value : const {};
    } on FormatException {
      return const {};
    }
  }

  Map<String, dynamic> get _device => {
        'name': system.name,
        'os': system.os,
        'os_user': system.osUser,
        'ha': ha != null,
      };

  /// Номер установки: один на компьютер, переживает выход из учётной записи.
  Future<Map<String, dynamic>> _devicePayload() async {
    var id = await store.read('device_id');
    if (id == null) {
      id = _randomId();
      await store.write('device_id', id);
    }
    return {..._device, 'id': id};
  }

  /// Номер этого компьютера для сервера.
  Future<String> deviceId() async => (await _devicePayload())['id'] as String;

  String _randomId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// Вход по паролю. Возвращает текст ошибки или null.
  Future<String?> login(String serverInput, String username, String password) async {
    final server = ServerAddress.parse(serverInput);
    username = username.trim();
    if (server.isEmpty || username.isEmpty || password.isEmpty) return 'Заполните все поля';
    final r = await api.send(server, 'POST', '/auth/login',
        body: {'username': username, 'password': password, 'device': await _devicePayload()});
    if (r.unreachable) return 'Не удалось подключиться к серверу';
    final token = r.map['token'], user = r.map['user'];
    if (token is! String || user is! Map<String, dynamic>) return r.error ?? 'Неверный логин или пароль';
    lastUsername = username;
    await _storeKey(server.value, r.map, username: user['username'] as String? ?? username);
    log?.call('Вход: Выполнен на сервере ${server.value}');
    _enter(Session(server: server.value, token: token, user: user));
    await _saveSession();
    return null;
  }

  /// Обязательная смена временного пароля. Возвращает текст ошибки или null.
  Future<String?> changePassword(String oldPassword, String newPassword) async {
    final r = await request('POST', '/users/me/password', {'old_password': oldPassword, 'new_password': newPassword});
    if (r.unreachable) return 'Не удалось подключиться к серверу';
    if (!r.ok) return r.error ?? 'Не удалось сменить пароль';
    session = session!.copyWith(user: {...session!.user, 'must_change_password': false});
    await _saveSession();
    _show(Phase.signedIn);
    _connect();
    await _ensureKey(newProfile: true);
    return null;
  }

  void _enter(Session next) {
    session = next;
    lastServer = next.server;
    outbox.restore(File('${cache.dir.path}${Platform.pathSeparator}outbox-${next.userId}.json'));
    _restoreDrafts(File('${cache.dir.path}${Platform.pathSeparator}drafts-${next.userId}.json'));
    _emptySwept = false;
    _loadEmojiFreq();
    chats = cache.load(server: next.server, userId: next.userId);
    unawaited(secrets.open(next.userId));
    _refresh?.cancel();
    _refresh = Timer.periodic(refreshEvery, (_) => refreshToken());
    unawaited(store.write('last', jsonEncode({'server': next.server, 'username': next.username})));
    if (next.mustChangePassword) {
      _show(Phase.passwordChange);
      return;
    }
    _show(Phase.signedIn);
    unawaited(_verifyThenConnect());
  }

  /// Как bootSession() в app.js: сначала проверить сохранённый вход обычным запросом. Иначе просроченный токен
  /// получил бы от сокета отказ 1008, а это выход со стиранием ключа устройства. Без связи остаётся список из кэша.
  Future<void> _verifyThenConnect() async {
    final epoch = _epoch;
    for (var attempt = 1; epoch == _epoch && session != null && !_disposed; attempt++) {
      final r = await api.send(_server, 'GET', '/users/presence', token: session!.token);
      if (epoch != _epoch || session == null || _disposed) return;
      if (r.ok) return _connect();
      if (r.status == 401) {
        if (const ['revoked', 'banned', 'user_not_found'].contains(r.code)) return logout();
        if (await keyLogin()) return _connect();
        if (epoch != _epoch) return;
        // Токен не принят: окно входа, ключ устройства не трогаем
        _epoch++;
        session = null;
        await store.delete('session');
        return _show(Phase.signedOut);
      }
      log?.call('Вход: Сервер не отвечает на проверку, попытка $attempt');
      await Future<void>.delayed(retryStep * min(attempt + 2, 5));
    }
  }

  Future<void> _saveSession() async {
    final s = session;
    if (s != null) await store.write('session', jsonEncode(s.toJson()));
  }

  // ── Ключ устройства ──

  Future<void> _storeKey(String server, Map<String, dynamic> reply, {String? username}) async {
    final key = reply['device_key'];
    if (key is String) await store.write('device_key', jsonEncode({'server': server, 'key': key}));
    final profile = reply['profile_key'];
    final name = username ?? session?.username ?? '';
    if (profile is String && name.isNotEmpty) await ha?.save(server: server, username: name, profileKey: profile);
  }

  /// Обмен ключа устройства на новый и новый токен. Один обмен за раз: два параллельных оставили бы не тот ключ,
  /// и сервер принял бы это за копию.
  Future<bool> keyLogin() => _keyOperation ??= _rotate().whenComplete(() => _keyOperation = null);

  Future<bool> _rotate() async {
    final saved = _decode(await store.read('device_key'));
    final key = saved['key'], server = saved['server'];
    if (key is! String || server is! String) return _profileLogin();
    if (session != null && session!.server != server) return false; // ключ от другого сервера
    final epoch = _epoch;
    final r = await api.send(ServerAddress.parse(server), 'POST', '/auth/device-login',
        body: {'key': key, 'device': await _devicePayload()});
    if (epoch != _epoch) return false;
    final token = r.map['token'], user = r.map['user'];
    if (r.ok && token is String && user is Map<String, dynamic>) {
      await _storeKey(server, r.map);
      // Вышли, пока сохранялся новый ключ: вход не возвращаем
      if (epoch != _epoch) {
        await store.delete('device_key');
        return false;
      }
      final current = session;
      if (current != null && current.server == server) {
        session = current.copyWith(token: token, user: user);
      } else {
        log?.call('Вход: По ключу устройства');
        _enter(Session(server: server, token: token, user: user));
      }
      await _saveSession();
      return true;
    }
    if (r.status != 401) return false; // сервер не ответил или заблокировал вход: профиль не пробуем
    await store.delete('device_key'); // отозван, не найден, истёк или использован повторно
    return _profileLogin();
  }

  /// Новый компьютер в режиме «Высокая доступность» регистрирует своё устройство по ключу профиля с диска.
  Future<bool> _profileLogin() async {
    if (session != null) return false;
    final epoch = _epoch;
    final profile = await ha?.load();
    final key = profile?.key;
    if (profile == null || key == null || profile.server.isEmpty) return false;
    final r = await api.send(ServerAddress.parse(profile.server), 'POST', '/auth/device-register',
        body: {'profile_key': key, 'device': await _devicePayload()});
    if (epoch != _epoch) return false;
    final token = r.map['token'], user = r.map['user'];
    if (!r.ok || token is! String || user is! Map<String, dynamic>) {
      log?.call('ОШИБКА · Вход: Ключ профиля не принят (${r.code ?? r.status})');
      return false;
    }
    log?.call('Вход: По ключу профиля, устройство зарегистрировано');
    _enter(Session(server: profile.server, token: token, user: user));
    await _storeKey(profile.server, r.map);
    await _saveSession();
    return true;
  }

  /// Ключ по действующему входу: если его нет (вход перенесён или сменили пароль).
  /// [newProfile] — выдать ключ профиля заново: после смены пароля сервер прежние сбрасывает.
  Future<void> _ensureKey({bool newProfile = false}) async {
    final s = session;
    final epoch = _epoch;
    if (s == null) return;
    final hasKey = _decode(await store.read('device_key'))['server'] == s.server;
    var needProfile = false;
    if (ha case final disk?) {
      final profile = await disk.load();
      needProfile = newProfile || profile?.key == null || profile?.server != s.server;
    }
    if (hasKey && !needProfile) return;
    final r = await request('POST', '/auth/device-keys', {'device': await _devicePayload(), 'device_key': !hasKey, 'profile': needProfile});
    if (!r.ok || epoch != _epoch || session?.server != s.server) return;
    await _storeKey(s.server, r.map);
    if (epoch != _epoch) return store.delete('device_key');
    final token = r.map['token'];
    if (token is String) {
      session = session!.copyWith(token: token);
      await _saveSession();
    }
  }

  /// Продление токена: раз в сутки и после подключения, чтобы срок не подходил к концу незаметно.
  Future<bool> refreshToken() async {
    final s = session;
    if (s == null) return false;
    final epoch = _epoch;
    if (await keyLogin()) return true;
    // Пока шёл обмен ключа, могли выйти
    if (epoch != _epoch || session == null) return false;
    final r = await api.send(_server, 'GET', '/auth/refresh', token: s.token);
    final token = r.map['token'];
    if (epoch != _epoch || !r.ok || token is! String) return false;
    session = session!.copyWith(token: token);
    await _saveSession();
    return true;
  }

  // ── Запросы ──

  /// Запрос от имени вошедшего. Выход — только когда вход действительно недействителен: прочие отказы
  /// (сервер поднимается, база недоступна) вход не сбрасывают.
  Future<ApiResult> request(String method, String path, [Object? body]) => _request(method, path, body, false);

  Future<ApiResult> _request(String method, String path, Object? body, bool retried) async {
    final s = session;
    if (s == null) return const ApiResult(401);
    final epoch = _epoch;
    final r = await api.send(_server, method, path, body: body, token: s.token);
    if (epoch != _epoch) return const ApiResult(401);
    if (r.unreachable) _logUnreachable('$method ${path.split('?').first}');
    if (r.status == 401) {
      if (const ['revoked', 'banned', 'user_not_found'].contains(r.code)) {
        await logout();
      } else if (r.code == 'expired' && !retried) {
        if (await refreshToken()) return _request(method, path, body, true);
        await logout();
      }
    }
    return r;
  }

  // Одинаковую ошибку в журнал не чаще раза в полминуты, чтобы он не забивался повторами
  final _logged = <String, DateTime>{};

  void _logUnreachable(String request) {
    final now = DateTime.now(), last = _logged[request];
    if (last != null && now.difference(last) < const Duration(seconds: 30)) return;
    _logged[request] = now;
    log?.call('ОШИБКА · Соединение: Сервер не ответил на запрос $request');
  }

  // ── Соединение ──

  void _connect() {
    _socket?.close();
    final socket = ChatSocket(
      url: () => _server.socket(),
      token: () => session!.token,
      onEvent: _onEvent,
      onRejected: () {
        log?.call('Вход: Сервер закрыл соединение, вход недействителен');
        unawaited(logout());
      },
      onState: (state) {
        if (state == LinkState.online && link != LinkState.online) {
          log?.call('Соединение: Установлено с сервером ${session?.server}');
        } else if (link == LinkState.online && state != LinkState.online) {
          final code = _socket?.lastCode;
          log?.call('ОШИБКА · Соединение: Разорвано${code == null ? '' : ' (код $code)'}, буду подключаться заново');
        }
        link = state;
        _notify();
      },
      onOpen: _onOpen,
      pingEvery: pingEvery,
      retryStep: retryStep,
    );
    _socket = socket;
    socket.connect();
  }

  String? _avatarCached(String kind, int id) {
    final url = avatarUrl(kind, id);
    try {
      return url == null ? null : media.cached(url)?.path;
    } catch (_) {
      return null; // кэша картинок нет (тесты)
    }
  }

  Future<String?> _avatarFile(String kind, int id) async {
    final url = avatarUrl(kind, id);
    if (url == null) return null;
    try {
      await media.bytes(url, MediaKind.other, MediaTier.small);
      return media.cached(url)?.path;
    } catch (_) {
      return null;
    }
  }

  /// Адрес фото человека ('users') или чата ('chats'); null — фото нет, рисуем буквы.
  Uri? avatarUrl(String kind, int id) {
    final version = avatars['${kind == 'users' ? 'u' : 'c'}$id'];
    if (version == null || session == null) return null;
    return _server.api('/$kind/$id/avatar').replace(queryParameters: {'t': '$version'});
  }

  Future<void> _loadPresence() async {
    final r = await request('GET', '/users/presence');
    if (!r.ok) return;
    presence = {
      for (final e in r.map.entries)
        if (e.value is Map) int.parse(e.key): (e.value as Map)['status'] as String? ?? 'offline',
    };
    presenceMobile = {
      for (final e in r.map.entries)
        if (e.value is Map && (e.value as Map)['status'] == 'online' && (e.value as Map)['mobile'] == true) int.parse(e.key),
    };
    lastSeen = {
      for (final e in r.map.entries)
        if (e.value is Map && (e.value as Map)['last_seen'] is num) int.parse(e.key): ((e.value as Map)['last_seen'] as num).toInt(),
    };
    _stirred();
  }

  /// Название сервера и пространства могли поменять уже после входа.
  Future<void> loadMe() async {
    final r = await request('GET', '/auth/me');
    final s = session;
    if (!r.ok || s == null || r.map['id'] != s.userId) return;
    final next = {
      ...s.user,
      for (final key in const ['server_name', 'server_id', 'workspaces', 'workspace_id', 'workspace_name'])
        if (r.map.containsKey(key)) key: r.map[key],
      for (final key in const ['display_name', 'tag', 'is_admin', 'is_manager'])
        if (r.map.containsKey(key)) key: r.map[key],
    };
    if (jsonEncode(next) == jsonEncode(s.user)) return;
    session = s.copyWith(user: next);
    await _saveSession();
    _notify();
  }

  Future<void> _loadAvatars() async {
    final r = await request('GET', '/users/avatars/index');
    if (!r.ok) return;
    final versions = r.map['v'] as Map<String, dynamic>? ?? const {};
    int version(String key) => (versions[key] as num?)?.toInt() ?? 0;
    final next = {
      for (final id in (r.map['u'] as List? ?? const [])) 'u$id': version('u$id'),
      for (final id in (r.map['c'] as List? ?? const [])) 'c$id': version('c$id'),
    };
    if (mapEquals(next, avatars)) return;
    avatars = next;
    _notify();
  }

  void _onOpen() {
    unawaited(loadChats());
    unawaited(loadMe());
    unawaited(loadBlocks());
    unawaited(loadPushPrefs());
    unawaited(loadModules());
    unawaited(loadVoice());
    unawaited(loadPeople());
    unawaited(loadFolders());
    unawaited(loadSpaces());
    unawaited(announcements.sync());
    unawaited(calls.load());
    unawaited(_loadPresence());
    unawaited(_loadAvatars());
    outbox.retryAll();
    unawaited(conversation?.catchUp() ?? Future<void>.value());
    _watch();
    unawaited(refreshToken().then((_) => _ensureKey()));
    // Статус — чуть позже: сразу после запуска окно ещё может считаться скрытым
    _status?.cancel();
    _status = Timer(const Duration(milliseconds: 300), _sendStatus);
    sendClientInfo();
  }

  /// Телефон вернулся из фона: система могла тихо оборвать соединение, а узнали бы мы об этом лишь по ping.
  void wake() => _socket?.connect();

  /// Что это за приложение: для раздела «Клиенты» в админке.
  void sendClientInfo() {
    _socket?.send({
      'type': 'client_info',
      'clientVersion': clientVersion,
      'hostname': system.name,
      'osPlatform': system.os,
      'osRelease': system.osRelease,
      'installScope': system.installScope,
      // На телефоне приложение само себя не обновляет: ставится заново
      'updates': isMobile ? 0 : 1,   // умеет брать обновления с сервера
      // Значок «с телефона» у статуса
      if (isMobile) 'mobile': true,
      'channel': updateChannel?.call() ?? 'stable',
      if (onJournal != null) 'journal': true,
    });
  }

  void _sendStatus() {
    _shownAway = !_viewing;
    _socket?.send({'type': 'set_status', 'status': _viewing ? 'online' : 'away', 'idle': _idle});
    _notify();
  }

  /// Свой статус, каким его видят другие: online | away | offline.
  String get ownStatus => link != LinkState.online ? 'offline' : (_shownAway ? 'away' : 'online');

  /// Непрочитанное по всем чатам — счётчик записи.
  int get unreadTotal => chats.fold(0, (n, c) => n + unreadOf(c).unread);

  /// Меняется вместе с фото: полосе записей нужно перерисовать аватарку.
  int get avatarVersion => session == null ? 0 : avatars['u$userId'] ?? 0;

  /// Человек смотрит в окно или нет.
  bool get viewing => _viewing;

  // ── Открытый чат ──

  /// Чат из списка или тема комнаты.
  Chat? findChat(int id) =>
      chats.where((c) => c.id == id).firstOrNull ?? topics.values.expand((t) => t).where((t) => t.id == id).firstOrNull;

  /// Непрочитанное строки списка: у комнаты с темами — сумма по темам.
  ({int unread, int mentions}) unreadOf(Chat chat) {
    final list = chat.hasTopics ? topics[chat.id] : null;
    if (list == null) return (unread: chat.unread, mentions: chat.unreadMentions);
    return (unread: list.fold(0, (n, t) => n + t.unread), mentions: list.fold(0, (n, t) => n + t.unreadMentions));
  }

  /// Темы вместо списка чатов; переписка открывается выбором темы.
  void openRoom(int roomId) {
    if (activeRoom == roomId) return;
    closeChat();
    activeRoom = roomId;
    unawaited(loadTopics(roomId));
    _notify();
  }

  void leaveRoom() {
    activeRoom = null;
    closeChat();
    _notify();
  }

  Future<void> loadTopics(int roomId) async {
    final r = await request('GET', '/chats/$roomId/topics');
    final data = r.data;
    if (!r.ok || data is! List) return;
    topics[roomId] = [for (final t in data.cast<Map<String, dynamic>>()) Chat(t)];
    _notify();
  }

  /// Нажали на уведомление (openFromNotification в app.js): открыть чат. Чата ещё нет в списке — откроется после загрузки.
  /// [notified] — сообщение из уведомления на телефоне: переписка открывается заново, с плашкой «Непрочитанные».
  void openFromAlert(int chatId, {int? notified}) {
    final chat = findChat(chatId);
    if (chat == null) {
      _pendingOpen = chatId;
      return;
    }
    _pendingOpen = null;
    if (chat.parentId case final room?) {
      openRoom(room);
    } else if (chat.hasTopics) {
      return openRoom(chatId);
    } else if (activeRoom != null) {
      leaveRoom();
    }
    openChat(chatId, notified: notified);
    _opened.add(chatId);
  }

  int? _pendingOpen;
  /// Открыт чат по уведомлению: окно переходит на вкладку чатов.
  Stream<int> get opened => _opened.stream;
  final _opened = StreamController<int>.broadcast();

  void openChat(int chatId, {int? notified}) {
    final again = conversation?.chatId == chatId;
    if (again && notified == null) return;
    // Уходим из пустого личного чата — он больше не нужен ни здесь, ни на сервере
    final left = conversation?.chatId;
    if (left != null && !again) unawaited(_dropEmptyDirect(left));
    conversation?.dispose();
    // С непрочитанным чат открывается на нём, а не на оставленном месте
    final unread = findChat(chatId)?.unread ?? 0;
    final fresh = unread > 0 || notified != null;
    final place = fresh ? null : places.remove(chatId);
    if (fresh) places.remove(chatId);
    conversation = Conversation(this, chatId, restore: place);
    // Чат был открыт, когда приложение свернули, — вернувшись, оно могло уже отметить пришедшее прочитанным:
    // тогда плашка встаёт по сообщению из уведомления
    if (again || unread > 0) conversation!.unreadHint = notified;
    // Чат без непрочитанного открывается сразу из сохранённого хвоста; настоящие сообщения заменят его
    if (!fresh && place == null) conversation!.showTail();
    unawaited(conversation!.load());
    _watch();
    _notify();
  }

  // ── Пустые личные чаты и черновики ──

  /// Выбрали человека, передумали писать — чат без сообщений и черновика удаляется (dropEmptyDirect).
  Future<void> _dropEmptyDirect(int chatId) async {
    final chat = findChat(chatId);
    if (chat == null || chat.type != 'direct' || chat.secret || chat.lastMessage != null) return;
    if ((drafts[chatId] ?? '').trim().isNotEmpty || outbox.forChat(chatId).isNotEmpty) return;
    await removeChat(chatId);
  }

  void _restoreDrafts(File file) {
    _draftsFile = file;
    drafts.clear();
    try {
      final saved = jsonDecode(file.readAsStringSync());
      if (saved is Map) {
        for (final e in saved.entries) {
          final id = int.tryParse('${e.key}');
          if (id != null && e.value is String) drafts[id] = e.value as String;
        }
      }
    } on Object {
      // файла ещё нет или он испорчен — черновиков нет
    }
  }

  void saveDrafts() {
    try {
      // Черновики секретных чатов живут только в памяти: на диск открытый текст не пишется
      _draftsFile?.writeAsStringSync(jsonEncode({
        for (final e in drafts.entries)
          if (!(findChat(e.key)?.secret ?? false)) '${e.key}': e.value
      }));
    } on FileSystemException {
      // диск недоступен: черновики останутся только до выхода из приложения
    }
  }

  // ── Ограничения и приглашения ──

  /// Комната (или тема комнаты) только для чтения.
  bool readOnly(Chat chat) => chat.readOnly || (chat.parentId != null && (chats.where((c) => c.id == chat.parentId).firstOrNull?.readOnly ?? false));

  Chat _root(Chat chat) => chats.where((c) => c.id == chat.parentId).firstOrNull ?? chat;

  /// Что написать над полем ввода: [soft] — подсказка в поле, иначе плашка вместо него (composerNote).
  ({String text, bool soft})? composerNote(Chat chat) {
    if (readOnly(chat)) return (text: 'Доступно только для чтения', soft: false);
    final limit = chat.dmLimit;
    if (limit != null && limit.used >= limit.max) {
      return (text: 'Больше писать нельзя: собеседник не ответил и не добавил вас в контакты', soft: false);
    }
    final root = _root(chat);
    if (root.mirror && !root.invited && !root.serverOnline) return (text: 'Группа на другом сервере, связи с ним нет. Писать пока нельзя', soft: false);
    if (limit != null && limit.used > 0) {
      return (text: 'Без ответа: ${limit.used} из ${limit.max}. Дальше нужно дождаться ответа или добавления в контакты', soft: true);
    }
    return null;
  }

  Future<String?> answerInvite(int chatId, {required bool accept}) async {
    final r = await request('POST', '/chats/$chatId/invite/${accept ? 'accept' : 'decline'}');
    if (!r.ok) return r.error ?? 'Не удалось вступить. Попробуйте позже.';
    await loadChats();
    return null;
  }

  /// Подтвердить или заблокировать устройство по кнопке в служебном сообщении.
  Future<String?> decideDevice(int deviceId, {required bool block}) async {
    final r = await request('POST', '/users/me/devices/$deviceId/${block ? 'block' : 'confirm'}');
    return r.ok ? null : r.error ?? 'Не удалось выполнить действие';
  }

  /// Короткие уведомления от сервера, которые надо показать человеку.
  Stream<String> get notices => _notices.stream;
  final _notices = StreamController<String>.broadcast();

  static const _rejections = {
    'limit': 'Больше писать нельзя, пока собеседник не ответит или не добавит вас в контакты',
    'you_blocked': 'Вы заблокировали этого человека. Разблокируйте его в настройках.',
    'blocked': 'Сообщение не доставлено',
    'rate': 'Сервер собеседника пока не принимает новые переписки. Повторите позже',
    'no_user': 'Такого человека на его сервере больше нет',
    'read_only': 'Здесь можно только читать',
    'not_member': 'Вы больше не участник этой группы',
    'federation_off': 'Нет связи с сервером этого человека',
    'fed_offline': 'Нет связи с сервером этой группы. Писать пока нельзя',
    'gif_off': 'GIF сейчас недоступны',
    'forward_gone': 'Пересылаемое сообщение удалено или вам недоступно',
    'maintenance': 'Сервер на обслуживании. Отправьте чуть позже',
  };

  // ── Действия над чатом ──

  Future<bool> togglePin(int chatId) async {
    final r = await request('POST', '/chats/$chatId/pin');
    if (r.ok) await loadChats();
    return r.ok;
  }

  /// «Без звука» на [seconds] секунд; 0 — навсегда. Возвращает текст ошибки.
  Future<String?> mute(int chatId, int seconds) async {
    final r = await request('POST', '/chats/$chatId/mute', seconds > 0 ? {'seconds': seconds} : const {});
    if (!r.ok) return r.error ?? 'Нет соединения с сервером';
    final until = seconds > 0 ? DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds : null;
    _change(chatId, {'muted': true, 'muted_until': until});
    _watchMutes();
    return null;
  }

  Future<void> unmute(int chatId) async {
    final r = await request('DELETE', '/chats/$chatId/mute');
    if (r.ok) _change(chatId, {'muted': false, 'muted_until': null});
  }

  /// Удалить чат у себя или выйти из группы. false — не получилось.
  Future<bool> removeChat(int chatId, {bool leave = false}) async {
    final r = leave ? await request('POST', '/chats/$chatId/leave') : await request('DELETE', '/chats/$chatId');
    if (!r.ok) return false;
    if (conversation?.chatId == chatId) closeChat();
    chats = [for (final c in chats) if (c.id != chatId) c];
    _saveCache();
    _notify();
    return true;
  }

  Future<void> loadBlocks() async {
    final r = await request('GET', '/blocks');
    final data = r.data;
    if (!r.ok || data is! List) return;
    blockedPeople = data.cast<Map<String, dynamic>>();
    blocked = {for (final b in blockedPeople) (b['id'] as num).toInt()};
    _notify();
  }

  // ── Папки и пространства ──

  static const maxFolders = 20;

  Future<void> loadFolders() async {
    final r = await request('GET', '/folders');
    final data = r.data;
    if (!r.ok || data is! List) return;
    folders = data.cast<Map<String, dynamic>>();
    _notify();
  }

  // «Папки изменились»: перечитываем, когда нет своих незавершённых правок
  void _foldersChanged() {
    _foldersReload?.cancel();
    _foldersReload = Timer(const Duration(milliseconds: 350), () => _folderWrites > 0 ? _foldersChanged() : unawaited(loadFolders()));
  }

  /// Выбранная папка; null — «Все чаты».
  int? get folder {
    final id = (preference('folder') as num?)?.toInt();
    return folders.any((f) => (f['id'] as num).toInt() == id) ? id : null;
  }

  void selectFolder(int? id) {
    setPreference('folder', id);
    _notify();
  }

  Map<String, dynamic>? folderById(int? id) => folders.where((f) => (f['id'] as num).toInt() == id).firstOrNull;
  List<int> folderChats(Map<String, dynamic> f) => [for (final c in (f['chat_ids'] as List? ?? const [])) (c as num).toInt()];
  /// Первая по порядку папка с этим чатом — для значка на аватарке.
  Map<String, dynamic>? folderOf(int chatId) => folders.where((f) => folderChats(f).contains(chatId)).firstOrNull;

  /// Непрочитанное в чатах папки или пространства, без чатов «без звука».
  int unreadIn(bool Function(Chat) pass) => chats.fold(0, (n, c) => c.muted || c.invited || !pass(c) ? n : n + unreadOf(c).unread);

  Future<String?> _folderWrite(String method, String path, [Object? body]) async {
    _folderWrites++;
    try {
      final r = await request(method, path, body);
      if (!r.ok) return r.error ?? 'Не удалось сохранить папку';
      return null;
    } finally {
      _folderWrites--;
      _foldersChanged();
    }
  }

  Future<String?> createFolder(String name, int color, String icon, {int? withChat}) async {
    if (folders.length >= maxFolders) return 'Не больше $maxFolders папок';
    final r = await request('POST', '/folders', {'name': name, 'color': '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', 'icon': icon});
    if (!r.ok) return r.error ?? 'Не удалось создать папку';
    final id = (r.map['id'] as num?)?.toInt();
    if (id != null && withChat != null) await request('PUT', '/folders/chat/$withChat', {'folder_ids': [...[for (final f in folders) if (folderChats(f).contains(withChat)) f['id']], id]});
    await loadFolders();
    return null;
  }

  Future<String?> updateFolder(int id, Map<String, dynamic> changes) {
    // Правка видна сразу, до ответа сервера
    folders = [for (final f in folders) (f['id'] as num).toInt() == id ? {...f, ...changes} : f];
    _notify();
    return _folderWrite('PATCH', '/folders/$id', changes);
  }

  Future<String?> deleteFolder(int id) {
    folders = [for (final f in folders) if ((f['id'] as num).toInt() != id) f];
    _notify();
    return _folderWrite('DELETE', '/folders/$id');
  }

  Future<String?> moveFolder(int from, int to) {
    if (from == to || from < 0 || from >= folders.length || to < 0 || to >= folders.length) return Future.value();
    final next = [...folders];
    next.insert(to, next.removeAt(from));
    folders = next;
    _notify();
    return _folderWrite('PUT', '/folders/order', {'ids': [for (final f in next) f['id']]});
  }

  /// Положить чат в папку или вынуть.
  Future<String?> toggleInFolder(int chatId, int folderId) {
    folders = [
      for (final f in folders)
        (f['id'] as num).toInt() == folderId
            ? {...f, 'chat_ids': folderChats(f).contains(chatId) ? [for (final c in folderChats(f)) if (c != chatId) c] : [...folderChats(f), chatId]}
            : f,
    ];
    _notify();
    return _folderWrite('PUT', '/folders/chat/$chatId', {'folder_ids': [for (final f in folders) if (folderChats(f).contains(chatId)) f['id']]});
  }

  Future<void> loadSpaces() async {
    final r = await request('GET', '/contacts/spaces');
    final data = r.data;
    if (!r.ok || data is! List) return;
    spaces = data.cast<Map<String, dynamic>>();
    _notify();
  }

  bool get spacesShown => preference('spacesRail') == true && spaces.isNotEmpty;

  /// Выбранное пространство; null — «Общий вид».
  int? get space {
    if (!spacesShown) return null;
    final id = (preference('space') as num?)?.toInt();
    return spaces.any((s) => (s['id'] as num).toInt() == id) ? id : null;
  }

  void selectSpace(int? id) {
    setPreference('space', id);
    _notify();
  }

  bool personInSpace(Map<String, dynamic>? u, int id) => (u?['ws_ids'] as List?)?.any((w) => (w as num).toInt() == id) ?? false;

  /// Чат остаётся, если в нём есть кто-то из пространства, кроме вас.
  bool chatInSpace(Chat c, int? id) => id == null || c.members.any((m) {
        final uid = (m['id'] as num?)?.toInt();
        return uid != null && uid != userId && personInSpace(person(uid), id);
      });

  // ── Люди, контакты и группы ──

  Future<void> loadPeople() async {
    final r = await request('GET', '/users');
    final data = r.data;
    if (!r.ok || data is! List) return;
    people = data.cast<Map<String, dynamic>>();
    _notify();
  }

  Map<String, dynamic>? person(int id) => people.where((u) => (u['id'] as num?)?.toInt() == id).firstOrNull;

  /// Знаком только по общему чату: такому предлагается «Добавить контакт».
  bool needsContact(int id) => person(id)?['rel'] == 'chat';

  /// «Добавить контакт» из шапки чата и списка участников; возвращает, что показать.
  Future<String> addContactOf(int id) async {
    final username = person(id)?['username'] as String?;
    if (username == null) return 'Не удалось добавить контакт';
    final (error, name) = await addContact(username);
    return error ?? '$name добавлен в контакты';
  }

  /// Те, кого можно выбрать в списках: знакомые только по общему чату туда не попадают.
  List<Map<String, dynamic>> get pickable => [for (final u in people) if (u['rel'] != 'chat' && (u['id'] as num).toInt() != userId) u];

  /// Добавить контакт по точному логину или «@сервер:логин». Возвращает (ошибку, имя).
  Future<(String?, String)> addContact(String login) async {
    final r = await request('POST', '/contacts', {'username': login});
    if (!r.ok && r.code != 'already') return (r.error ?? 'Не удалось добавить. Проверьте соединение.', login);
    final data = r.data;
    final name = data is Map && data['user'] is Map ? (data['user'] as Map)['display_name'] as String? : null;
    await loadPeople();
    return (null, name ?? login);
  }

  Future<String?> removeContact(int id) async {
    final r = await request('DELETE', '/contacts/$id');
    if (!r.ok) return r.error ?? 'Не удалось удалить контакт';
    await loadPeople();
    return null;
  }

  /// Создать группу; [avatar] — квадрат 256×256 в base64. Возвращает (ошибку, номер чата).
  Future<(String?, int?)> createGroup(String name, List<int> members, {String? avatar}) async {
    final r = await request('POST', '/chats/group', {'name': name, 'member_ids': members});
    if (!r.ok) return (r.error ?? 'Не удалось создать группу', null);
    final id = ((r.map['id'] ?? r.map['chat_id']) as num?)?.toInt();
    if (id != null && avatar != null) await request('POST', '/chats/$id/avatar', {'data': avatar});
    await loadChats();
    if (avatar != null) await _loadAvatars();
    return (null, id);
  }

  Future<String?> _group(String method, String path, [Object? body]) async {
    final r = await request(method, path, body);
    if (!r.ok) return r.error ?? 'Не удалось выполнить действие';
    await loadChats();
    return null;
  }

  Future<String?> renameGroup(int chatId, String name) => _group('PATCH', '/chats/$chatId', {'name': name});
  Future<String?> addMember(int chatId, int userId) => _group('POST', '/chats/$chatId/members', {'user_id': userId});
  Future<String?> removeMember(int chatId, int userId) => _group('DELETE', '/chats/$chatId/members/$userId');

  Future<String?> setGroupAvatar(int chatId, String jpeg) async {
    final error = await _group('POST', '/chats/$chatId/avatar', {'data': jpeg});
    if (error == null) await _loadAvatars();
    return error;
  }

  /// Вложения чата по видам (media, files, links) для окон профиля и группы.
  Future<Map<String, dynamic>?> chatMedia(int chatId, String kind, {int? before}) async {
    final r = await request('GET', '/messages/chat/$chatId/media?type=$kind${before == null ? '' : '&before=$before'}');
    return r.ok ? r.map : null;
  }

  // ── Настройки учётной записи ──

  /// Перерисовать окно: настройки изменились снаружи сессии.
  void refresh() => _notify();

  Future<String?> saveName(String name) async {
    final r = await request('PATCH', '/users/me', {'display_name': name});
    if (!r.ok) return r.error ?? 'Не удалось сохранить имя';
    session = session!.copyWith(user: {...session!.user, 'display_name': name});
    await _saveSession();
    _notify();
    return null;
  }

  /// [jpeg] — квадрат 256×256 в base64.
  Future<String?> uploadAvatar(String jpeg) async {
    final r = await request('POST', '/users/me/avatar', {'data': jpeg});
    if (!r.ok) return r.error ?? 'Не удалось сохранить фото';
    await _loadAvatars();
    return null;
  }

  /// Своя смена пароля в настройках. Сервер сбрасывает остальные ключи входа, в том числе этот, — выдаётся новый.
  Future<String?> changeOwnPassword(String oldPassword, String newPassword) async {
    final r = await request('POST', '/users/me/password', {'old_password': oldPassword, 'new_password': newPassword});
    if (r.unreachable) return 'Не удалось подключиться к серверу';
    if (!r.ok) return r.error ?? 'Не удалось сменить пароль';
    await store.delete('device_key');
    // Ключ профиля HA сервер при смене пароля тоже сбрасывает
    await _ensureKey(newProfile: true);
    return null;
  }

  DateTime? _prefsAt;

  Future<void> loadPushPrefs() async {
    _prefsAt = DateTime.now();
    final r = await request('GET', '/push/prefs');
    if (!r.ok) return;
    pushPrefs = r.map;
    _notify();
    // Тихие часы без пояса сервер считает по UTC (так сохраняли прежние версии клиента на Windows) — дописываем
    if (pushPrefs['quiet_from'] != null && '${pushPrefs['tz'] ?? ''}'.isEmpty && system.timeZone.isNotEmpty) await savePushPrefs(const {});
  }

  Future<String?> savePushPrefs(Map<String, dynamic> part) async {
    // Неизвестный пояс не отправляется: пустой стёр бы тот, что задал телефон
    final zone = system.timeZone;
    final r = await request('PUT', '/push/prefs', {if (zone.isNotEmpty) 'tz': zone, ...part});
    if (!r.ok) return r.error ?? 'Не удалось сохранить';
    pushPrefs = r.map;
    _notify();
    return null;
  }

  // ── Уведомления на iPhone: страница /notify сервера ──

  /// Привязана ли страница к этому устройству; null — узнать не вышло (нет связи или сервер этого ещё не умеет).
  Future<bool?> notifyLinked() async {
    final r = await request('GET', '/push/link/mine');
    return r.ok ? flag(r.map['linked']) : null;
  }

  /// Одноразовый код, который вводят на странице. Ровно одно из двух: код или причина, почему его нет.
  Future<({String? code, String? error})> notifyCode() async {
    final r = await request('POST', '/push/link/code');
    final code = r.map['code'];
    if (r.ok && code is String) return (code: code, error: null);
    final error = r.unreachable
        ? 'Нет связи с сервером'
        : r.status == 404
            ? 'Сервер ещё не умеет этого: его нужно обновить'
            : r.error ?? 'Не удалось получить код';
    return (code: null, error: error);
  }

  Future<String?> notifyUnlink() async {
    final r = await request('DELETE', '/push/link/mine');
    return r.ok ? null : r.error ?? 'Не удалось отключить';
  }

  /// Сейчас тихие часы: ни звука, ни уведомлений.
  bool quietNow([DateTime? now]) {
    final from = (pushPrefs['quiet_from'] as num?)?.toInt(), to = (pushPrefs['quiet_to'] as num?)?.toInt();
    if (from == null || to == null || from == to) return false;
    final d = now ?? DateTime.now(), m = d.hour * 60 + d.minute;
    return from < to ? m >= from && m < to : m >= from || m < to;
  }

  /// «GIF через сервер»: null — напрямую в Klipy.
  final gifVia = ValueNotifier<GifRoute?>(null);
  Timer? _gifViaTimer;

  Future<void> loadGifRoute() async {
    final r = await request('GET', '/gif/config');
    final s = session;
    if (s == null || !r.ok) return; // нет связи или сервер без этой возможности — остаётся как было
    final ticket = r.map['ticket'];
    _setGifRoute(r.map['via'] == true && ticket is String && ticket.isNotEmpty ? GifRoute(_server, s.token, ticket) : null);
  }

  void _setGifRoute(GifRoute? route) {
    // Пропуск в адресе картинок живёт не вечно: пока путь включён, обновляем его
    if (route == null) {
      _gifViaTimer?.cancel();
      _gifViaTimer = null;
    } else {
      _gifViaTimer ??= Timer.periodic(const Duration(hours: 6), (_) => unawaited(loadGifRoute()));
    }
    if (gifVia.value == route) return;
    gifVia.value = route;
    _notify();
  }

  Future<void> loadModules() async {
    unawaited(loadGifRoute()); // отдельно: присланные GIF видны и при выключенном модуле
    final r = await request('GET', '/modules');
    final data = r.data;
    if (!r.ok) return;
    final list = data is List ? data : r.map['modules'];
    if (list is! List) return;
    modules = list.cast<Map<String, dynamic>>();
    _notify();
    for (final m in modules) {
      if (preference('module-${m['key']}') == true) unawaited(reportModule('${m['key']}'));
    }
  }

  /// Сообщить серверу, включён ли модуль на этом компьютере, — для статистики в админке (modules.js, report).
  /// Приложение для компьютера сервер знает под именем electron.
  Future<void> reportModule(String key) async => await request('POST', '/modules/$key/device', {
        'device_id': await deviceId(),
        'client': 'electron',
        'version': clientVersion,
        'enabled': preference('module-$key') == true,
        'pack': 0,
      });

  GifService? _gif;
  String? _gifOwner;

  /// Поиск GIF: модуль включён администратором, ключ задан и человек включил его на этом устройстве.
  GifService? get gif {
    final module = modules.where((m) => m['key'] == 'gif').firstOrNull;
    final key = (module?['config'] as Map?)?['key'] as String? ?? '';
    final s = session;
    if (s == null || key.isEmpty || preference('module-gif') != true) return null;
    final owner = '$key|${s.server}:${s.userId}';
    final via = gifVia.value;
    final route = via == null ? null : GifRoute(via.server, s.token, via.ticket);
    if (owner != _gifOwner || _gif?.route != route) {
      _gifOwner = owner;
      _gif = GifService(key, '${s.server}:${s.userId}', route: route);
    }
    return _gif;
  }

  // Сбой сети оставляет прежнее значение
  Future<void> loadVoice() async {
    final r = await request('GET', '/calls/voice');
    final enabled = r.ok ? r.map['enabled'] : null;
    if (enabled is! bool || enabled == voiceEnabled) return;
    voiceEnabled = enabled;
    _notify();
  }

  /// «Записывает голосовое…» у собеседников; повторяется, пока идёт запись.
  void sendVoiceTyping(int chatId) => send({'type': 'typing', 'chat_id': chatId, 'voice': true});

  /// Заблокировать или разблокировать. Возвращает текст ошибки.
  Future<String?> setBlocked(int userId, bool value) async {
    final r = value ? await request('POST', '/blocks', {'user_id': userId}) : await request('DELETE', '/blocks/$userId');
    if (!r.ok) return r.error ?? 'Не удалось заблокировать';
    await loadBlocks();
    return null;
  }

  /// Поиск по всем сообщениям (от двух знаков); найденное во фрагменте помечено знаками U+0001 и U+0002.
  Future<List<Map<String, dynamic>>?> searchMessages(String query) async {
    final r = await request('GET', '/messages/search?q=${Uri.encodeQueryComponent(query)}');
    if (!r.ok) return null;
    return (r.map['results'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  void _change(int chatId, Map<String, dynamic> changes) {
    chats = [for (final c in chats) c.id == chatId ? c.copy(changes) : c];
    _saveCache();
    _notify();
  }

  // Когда срок «без звука» выйдет, список перечитывается: звук и значки возвращаются
  void _watchMutes() {
    _muteTimer?.cancel();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final next = [for (final c in chats) if (c.muted && (c.mutedUntil ?? 0) > now) c.mutedUntil!];
    if (next.isEmpty) return;
    _muteTimer = Timer(Duration(seconds: min(next.reduce(min) - now + 1, 86400 * 24)), () => unawaited(loadChats()));
  }

  void closeChat() {
    if (conversation == null) return;
    conversation!.dispose();
    conversation = null;
    _watch();
    _notify();
  }

  // Сервер присылает «в сети N из M» только для открытой группы
  void _watch() {
    final id = conversation?.chatId;
    final chat = id == null ? null : findChat(id);
    send(chat != null && chat.type != 'direct' ? {'type': 'watch_chat', 'chat_id': id} : {'type': 'unwatch_chat'});
  }

  /// Отправить текст в чат: через очередь, чтобы не потерять при обрыве.
  void sendText(int chatId, String text, {Map<String, dynamic> extra = const {}, Map<String, dynamic> view = const {}}) {
    // В секретный чат уходит только зашифрованное, каким бы путём ни отправляли
    if ((findChat(chatId)?.secret ?? false) && extra['iv'] == null) {
      _notices.add('Сообщение не отправлено: чат не расшифрован');
      return;
    }
    drafts.remove(chatId);
    saveDrafts();
    outbox.add(chatId, text, extra: extra, view: view);
    _notify();
  }

  /// «Удалить» у неотправленного: вместе с ним стираются уже загруженные файлы. Отправленное сервер не отдаст (409).
  void dropPending(String clientId) {
    final attachment = outbox.byId(clientId)?.extra['attachment'];
    outbox.remove(clientId);
    if (attachment is! Map) return;
    for (final file in [attachment, ...?(attachment['more'] as List?)]) {
      if (file is Map && file['url'] is String && file['gif'] == null) {
        unawaited(request('DELETE', '/upload', {'url': file['url'], 'thumb': file['thumb']}));
      }
    }
  }

  // ── Голосовые ──

  /// Неотправленные записи: файл лежит во временной папке, пока человек не повторит или не удалит.
  final failedVoices = <UnsentVoice>[];

  /// Загрузить и отправить запись; текст ошибки — запись осталась в [failedVoices].
  Future<String?> sendVoice(UnsentVoice voice) async {
    failedVoices.remove(voice);
    final epoch = _epoch;
    final Map<String, dynamic> attachment;
    try {
      attachment = await uploads.voice(voice.record.path, seconds: max(1, voice.record.seconds.round()), wave: voice.record.wave);
    } catch (e) {
      if (epoch != _epoch) {
        File(voice.record.path).delete().ignore();
        return null;
      }
      failedVoices.add(voice);
      _notify();
      return e is String ? e : 'Не удалось отправить голосовое';
    }
    File(voice.record.path).delete().ignore();
    if (epoch != _epoch || findChat(voice.chatId) == null) return null;
    sendText(voice.chatId, '', extra: {...voice.extra, 'attachment': attachment}, view: {...voice.view, 'attachment': attachment});
    return null;
  }

  void dropVoice(UnsentVoice voice) {
    failedVoices.remove(voice);
    File(voice.record.path).delete().ignore();
    _notify();
  }

  /// Приложить файлы к сообщению чата: в секретном они шифруются до отправки.
  Future<void> attachFiles(int chatId, List<UploadSource> files, void Function(String text) complain) {
    if (!(findChat(chatId)?.secret ?? false)) return uploads.add(files, complain);
    if (!secrets.unlocked(chatId)) {
      complain('Чат не расшифрован на этом устройстве');
      return Future<void>.value();
    }
    return uploads.addSecret(chatId, files, (bytes) => secrets.sealFile(chatId, bytes), complain);
  }

  /// Удалить секретный чат на этом компьютере вместе с ключом.
  Future<void> forgetSecret(int chatId) async {
    if (conversation?.chatId == chatId) closeChat();
    await secrets.forget(chatId);
    chats = [for (final c in chats) if (c.id != chatId) c];
    _saveCache();
    _notify();
  }

  // ── Действия над сообщением ──

  /// Сколько секунд после отправки своё сообщение можно изменить (присылает сервер).
  var editLimit = 120;

  bool react(int messageId, String reaction) => send({'type': 'react', 'message_id': messageId, 'reaction': reaction});
  bool pin(int messageId) => send({'type': 'pin_message', 'message_id': messageId});
  bool unpin(int messageId) => send({'type': 'unpin_message', 'message_id': messageId});
  bool deleteMessage(int messageId) => send({'type': 'delete_message', 'message_id': messageId});

  /// «Повторить» у недоставленного: сервер отправляет то же сообщение снова.
  void resendMessage(int messageId) {
    if (!send({'type': 'resend_message', 'message_id': messageId})) _notices.add('Нет связи с сервером');
  }
  /// [linkPreview]: карточка ссылки (null — убрать); без [setPreview] сервер оставляет прежнюю.
  bool editMessage(int messageId, String text, {Map<String, dynamic>? linkPreview, bool setPreview = false}) =>
      send({'type': 'edit_message', 'message_id': messageId, 'text': text, if (setPreview) 'link_preview': linkPreview});

  // ── Ссылки, поиск, упоминания ──

  /// Картинка карточки ссылки лежит на самом сервере.
  Uri? fileUrl(String path) => session == null ? null : _server.file(path);

  /// Заголовок и картинку страницы забирает сервер; null — карточки нет.
  Future<Map<String, dynamic>?> linkPreview(String url) async {
    final r = await request('GET', '/preview?url=${Uri.encodeQueryComponent(url)}');
    return r.ok ? r.map['preview'] as Map<String, dynamic>? : null;
  }

  /// Номера найденных сообщений чата, от старых к новым; null — нет связи.
  Future<List<int>?> searchChat(int chatId, String query) async {
    final r = await request('GET', '/messages/search?chat_id=$chatId&q=${Uri.encodeQueryComponent(query)}');
    if (!r.ok) return null;
    final ids = [for (final x in (r.map['results'] as List? ?? const []).cast<Map<String, dynamic>>()) (x['id'] as num).toInt()];
    return ids..sort();
  }

  /// Первое непрочитанное сообщение с упоминанием.
  Future<int?> nextMention(int chatId) async {
    final r = await request('GET', '/messages/chat/$chatId/next-mention');
    return r.ok ? (r.map['id'] as num?)?.toInt() : null;
  }

  /// Кто какую реакцию поставил: реакция → люди.
  Future<Map<String, dynamic>?> reactionUsers(int messageId) async {
    final r = await request('GET', '/messages/$messageId/reactions');
    return r.ok ? r.map : null;
  }

  // ── Смайлы: частые общие для всех устройств, оттенок кожи — свой у каждого ──

  static const defaultEmojis = ['👍', '❤️', '😂', '🔥', '😎', '🎉', '😭', '🤔'];
  final _emojiFreq = <String, int>{};
  var _tone = 0;
  File get _emojiFile => File('${cache.dir.path}${Platform.pathSeparator}emoji-$userId.json');

  int get skinTone => _tone;

  // ── Настройки окна, которые помнятся на этом компьютере ──
  File get _uiFile => File('${cache.dir.path}${Platform.pathSeparator}ui.json');

  /// Фильтр списка чатов: all, unread, direct или group.
  String get listFilter => preference('chatFilter') as String? ?? 'all';

  set listFilter(String value) => setPreference('chatFilter', value);

  // Спрашивают на каждую строку списка при каждой перерисовке: с диска читаем один раз
  Map<String, dynamic>? _saved;
  Map<String, dynamic> get _preferences => _saved ??= _readPreferences();

  Map<String, dynamic> _readPreferences() {
    try {
      return jsonDecode(_uiFile.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// Настройка этой учётной записи на этом компьютере.
  Object? preference(String name) => _preferences[name];

  void setPreference(String name, Object? value) {
    final next = _saved = {..._preferences, name: value};
    try {
      cache.dir.createSync(recursive: true);
      _uiFile.writeAsStringSync(jsonEncode(next));
    } catch (_) {
      // не записалось — выбор не запомнится, работе это не мешает
    }
  }

  bool get soundEnabled => preference('sound') != false;
  set skinTone(int value) {
    _tone = value.clamp(0, 5);
    _saveEmoji();
    _notify();
  }

  List<String> frequentEmojis(int n) {
    final used = _emojiFreq.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final out = [for (final e in used) e.key];
    for (final e in defaultEmojis) {
      if (out.length >= n) break;
      if (!out.contains(e)) out.add(e);
    }
    return out.take(n).toList();
  }

  /// Человек выбрал смайл.
  void trackEmoji(String emoji) {
    _emojiFreq[emoji] = (_emojiFreq[emoji] ?? 0) + 1;
    _saveEmoji();
    _notify();
    unawaited(request('POST', '/users/me/emoji', {'use': emoji}));
  }

  // Счётчики только растут: берётся большее значение
  void _mergeEmoji(Object? freq) {
    if (freq is! Map) return;
    var changed = false;
    for (final e in freq.entries) {
      final n = (e.value as num?)?.toInt() ?? 0;
      if (n > (_emojiFreq['${e.key}'] ?? 0)) {
        _emojiFreq['${e.key}'] = n;
        changed = true;
      }
    }
    if (changed) {
      _saveEmoji();
      _notify();
    }
  }

  void _loadEmojiFreq() {
    _emojiFreq.clear();
    _tone = 0;
    try {
      final saved = jsonDecode(_emojiFile.readAsStringSync()) as Map<String, dynamic>;
      _tone = (saved['tone'] as num?)?.toInt() ?? 0;
      for (final e in (saved['freq'] as Map<String, dynamic>).entries) {
        _emojiFreq[e.key] = (e.value as num).toInt();
      }
    } catch (_) {
      // файла ещё нет или он испорчен
    }
  }

  void _saveEmoji() {
    if (session == null) return;
    try {
      _emojiFile.parent.createSync(recursive: true);
      _emojiFile.writeAsStringSync(jsonEncode({'tone': _tone, 'freq': _emojiFreq}));
    } on FileSystemException {
      // список частых остаётся в памяти
    }
  }

  Future<void> _syncEmoji() async {
    final r = await request('GET', '/users/me/emoji');
    if (r.ok) _mergeEmoji(r.map['freq']);
  }

  /// Кто получил и прочитал сообщение; null — нет связи.
  Future<Map<String, dynamic>?> readInfo(int messageId) async {
    final r = await request('GET', '/messages/$messageId/info');
    return r.ok ? r.map : null;
  }

  /// Люди, которым можно переслать.
  Future<List<Map<String, dynamic>>> loadUsers() async {
    final r = await request('GET', '/users');
    final data = r.data;
    return r.ok && data is List ? data.cast<Map<String, dynamic>>() : const [];
  }

  /// Личный чат с человеком: открыть существующий или создать.
  Future<int?> directChat(int userId) async {
    final r = await request('POST', '/chats/direct', {'user_id': userId});
    if (!r.ok) return null;
    final id = (r.map['id'] ?? r.map['chat_id']) as num?;
    await loadChats();
    return id?.toInt();
  }

  /// Сообщить «печатает» — не чаще раза в две секунды.
  var _typedAt = DateTime.fromMillisecondsSinceEpoch(0);
  void sendTyping(int chatId) {
    final now = DateTime.now();
    if (now.difference(_typedAt) < const Duration(seconds: 2)) return;
    _typedAt = now;
    send({'type': 'typing', 'chat_id': chatId});
  }

  void clearUnread(int chatId) {
    for (final entry in topics.entries) {
      final i = entry.value.indexWhere((t) => t.id == chatId);
      if (i < 0) continue;
      if (entry.value[i].unread == 0 && entry.value[i].unreadMentions == 0) return;
      topics[entry.key] = [...entry.value]..[i] = entry.value[i].copy({'unread': 0, 'unread_mentions': 0});
      _notify();
      return;
    }
    final i = chats.indexWhere((c) => c.id == chatId);
    if (i < 0 || (chats[i].unread == 0 && chats[i].unreadMentions == 0)) return;
    chats = [...chats]..[i] = Chat({...chats[i].json, 'unread': 0, 'unread_mentions': 0});
    _saveCache();
    _notify();
  }

  /// «Прочитать» в меню чата. У комнаты с темами непрочитанное складывается из тем — отмечается каждая.
  /// false — нет связи, ничего не отмечено.
  Future<bool> markChatRead(Chat chat) async {
    if (link != LinkState.online) return false;
    final ids = [chat.id];
    if (chat.hasTopics) {
      await loadTopics(chat.id); // свежий список: в тему могли написать, пока меню было открыто
      ids.addAll((topics[chat.id] ?? const <Chat>[]).where((t) => t.unread > 0 || t.unreadMentions > 0).map((t) => t.id));
    }
    for (final id in ids) {
      if (!send({'type': 'read', 'chat_id': id})) return false;
      // Своему соединению сервер «прочитано» не повторяет — счётчик убираем сами
      clearUnread(id);
    }
    return true;
  }

  void _typing(Map<String, dynamic> event) {
    final chat = (event['chat_id'] as num?)?.toInt(), name = event['sender_name'] as String?;
    if (chat == null || name == null) return;
    final names = typing.putIfAbsent(chat, () => {});
    names.remove(name)?.cancel();
    names[name] = Timer(const Duration(seconds: 5), () => _stopTyping(chat, name));
    final voice = typingVoice.putIfAbsent(chat, () => {});
    final user = (event['user_id'] as num?)?.toInt();
    if (user != null) typingUsers.putIfAbsent(chat, () => {})[name] = user;
    flag(event['voice']) ? voice.add(name) : voice.remove(name);
    _stirred();
  }

  void _stopTyping(int chat, String name) {
    typing[chat]?.remove(name)?.cancel();
    typingUsers[chat]?.remove(name);
    if (typing[chat]?.isEmpty ?? false) typing.remove(chat);
    _stirred();
  }

  set viewing(bool value) {
    if (_viewing == value) return;
    _viewing = value;
    _away?.cancel();
    // «В сети» сразу, «отошёл» через несколько секунд: переключение между окнами не должно мигать статусом
    if (value) {
      _sendStatus();
      _socket?.retryNow();
      conversation?.looked();
      // Тихие часы и показ текста могли поменять на телефоне
      final asked = _prefsAt;
      if (session != null && asked != null && DateTime.now().difference(asked) > const Duration(seconds: 30)) unawaited(loadPushPrefs());
    } else {
      // Телефон замораживает приложение почти сразу: отложенное «отошёл» не успело бы уйти, и сервер, считая
      // приложение открытым, не слал бы уведомления, пока не заметит мёртвое соединение
      if (isMobile) {
        _sendStatus();
      } else {
        _away = Timer(awayDelay, _sendStatus);
      }
      conversation?.left();
    }
  }

  /// Давно не трогали мышь и клавиатуру: статус это не меняет, но уведомления на телефон уходят без задержки.
  set idle(bool value) {
    if (_idle == value) return;
    _idle = value;
    if (_viewing) _sendStatus();
  }

  bool send(Map<String, dynamic> message) => _socket?.send(message) ?? false;

  /// События сервера, после которых список чатов надо перечитать.
  static const _changesList = {
    'message_edited',
    'message_deleted',
    'chat_updated',
    'chat_deleted',
    'chat_cleared',
    'chat_read',
    'reload_chats',
    'fed_link',
    'user_updated',
    'directory_changed',
    'perms',
  };

  // ── Уведомления (обработчики message, reaction_notify и объявлений в app.js) ──

  void _beep() {
    if (soundEnabled && !quietNow()) onBeep?.call();
  }

  /// Уведомление о сообщении: в тихие часы его нет, без показа текста — только «Новое сообщение».
  void _notifyMessage(String title, String body, int? chatId) {
    if (!quietNow()) onAlert?.call(title, pushPrefs['show_text'] == false ? 'Новое сообщение' : body, chatId);
  }

  void _alert(String type, Map<String, dynamic> event) {
    if (type == 'message') {
      final message = event['message'];
      if (message is! Map<String, dynamic> || (message['sender_id'] as num?)?.toInt() == userId) return;
      final chatId = (message['chat_id'] as num).toInt(), parent = (message['parent_id'] as num?)?.toInt();
      // Открытый перед глазами чат не шумит; другой чат — уведомляет, даже когда окно в фокусе
      if (_viewing && conversation?.chatId == chatId) return;
      final own = findChat(chatId), root = parent == null ? own : findChat(parent);
      if ((own?.muted ?? false) || (parent != null && (root?.muted ?? false))) return;
      final from = message['sender_name'] as String?;
      final chat = own ?? root;
      final title = (parent != null ? own?.json['name'] as String? : null) ?? chat?.title(userId) ?? from ?? 'Electron';
      _notifyMessage(title, (chat?.secret ?? false) ? 'Новое сообщение' : '$from: ${alertText(message)}', chatId);
      _beep();
    } else if (type == 'reaction_notify') {
      if (_viewing) return;
      if (!quietNow()) onAlert?.call('${event['reactorName']}', '${event['reaction']} на ваше сообщение', (event['chatId'] as num?)?.toInt());
      _beep();
    } else if (type == 'announcement' || type == 'banner') {
      // Окно свёрнуто или не в фокусе — объявление на экране человек не увидит
      if (_viewing) return;
      final text = type == 'announcement' ? event['text'] : (event['announcement'] as Map?)?['text'];
      final body = (text as String? ?? '').replaceAll(RegExp(r'\s+'), ' ');
      onAlert?.call('Системное объявление', body.length > 120 ? body.substring(0, 120) : body, null);
      _beep();
    }
  }

  @visibleForTesting
  void onServerEvent(Map<String, dynamic> event) => _onEvent(event);

  void _onEvent(Map<String, dynamic> event) {
    final type = event['type'] as String? ?? '';
    _alert(type, event);
    if (announcements.onEvent(event)) return;
    if (type == 'connected') {
      final limit = (event['edit_time_limit'] as num?)?.toInt() ?? 0;
      editLimit = limit > 0 ? limit : 120;
      unawaited(_syncEmoji());
    } else if (type == 'emoji_freq') {
      _mergeEmoji(event['freq']);
    } else if (type == 'typing') {
      _typing(event);
    } else if (type == 'chat_online') {
      final chat = (event['chat_id'] as num?)?.toInt();
      if (chat != null) {
        online[chat] = (online: (event['online'] as num).toInt(), total: (event['total'] as num).toInt());
        _stirred();
      }
    } else if (type == 'send_throttled') {
      final id = event['client_id'], wait = (event['retry_in'] as num?)?.toInt() ?? 10000;
      if (id is String) outbox.postpone(id, Duration(milliseconds: wait.clamp(100, 60000)));
    } else if (type == 'send_rejected') {
      final chat = (event['chat_id'] as num?)?.toInt();
      if (chat != null) {
        final id = event['client_id'];
        // message_id — отказ по уже принятому сообщению (его не принял другой сервер): очереди отправки он не касается
        if (event['message_id'] == null) outbox.reject(chat, id is String ? id : null);
        if (event['reason'] == 'limit' && event['dm_limit'] is Map) _change(chat, {'dm_limit': event['dm_limit']});
      }
      _notices.add(_rejections[event['reason']] ?? 'Писать сюда нельзя');
    } else if (type == 'chat_cleared') {
      final chat = (event['chat_id'] as num?)?.toInt(), s = session;
      if (chat != null && s != null) {
        cache.dropTail(chat, server: s.server, userId: s.userId);
        places.remove(chat);
      }
    } else if (type == 'chat_limit') {
      final chat = (event['chat_id'] as num?)?.toInt();
      if (chat != null) _change(chat, {'dm_limit': event['dm_limit']});
    } else if (type == 'edit_rejected') {
      if (conversation?.editing?.id == (event['message_id'] as num?)?.toInt()) conversation!.cancelEditing();
      final minutes = editLimit ~/ 60;
      _notices.add(event['reason'] == 'time'
          ? 'Редактировать можно только в течение ${editLimit % 60 == 0 && minutes > 0 ? '$minutes мин.' : '$editLimit сек.'}'
          : 'Не удалось отредактировать сообщение');
    }
    if (type == 'secret_key_ready' || type == 'secret_grant_redeemed') {
      final redeemed = secrets.onEvent(event);
      if (redeemed != null) _secretRequests.add(redeemed);
    }
    if (type.startsWith('call_')) calls.onEvent(event);
    conversation?.apply(event);
    _keepTail(type, event);
    if (_listPending > 0 && const ['message', 'status_update', 'status_range', 'chat_limit'].contains(type)) _listStale = true;
    if (type == 'status_update' || type == 'status_range') _markList(event);
    if (type == 'message') {
      final message = event['message'] as Map<String, dynamic>?;
      if (message == null) return;
      // Новое сообщение возвращает секретный чат, удалённый на этом компьютере
      secrets.reveal((message['chat_id'] as num).toInt());
      final clientId = message['client_id'];
      if (clientId is String) outbox.remove(clientId);
      final from = message['sender_name'] as String?;
      if (from != null) _stopTyping((message['chat_id'] as num).toInt(), from);
      if ((message['sender_id'] as num?)?.toInt() != userId) send({'type': 'delivered', 'message_id': message['id']});
      // Сообщение темы меняет и строку темы
      final room = (message['parent_id'] as num?)?.toInt();
      if (room != null && topics[room] != null) {
        final next = applyMessage(topics[room]!, {...message, 'parent_id': null}, userId);
        if (next == null) {
          unawaited(loadTopics(room));
        } else if (topics[room]!.length == next.length) {
          // Порядок тем задаёт сервер: ручной не меняется от новых сообщений
          topics[room] = [for (final t in topics[room]!) next.firstWhere((n) => n.id == t.id)];
          final manual = chats.where((c) => c.id == room).firstOrNull?.json['topics_manual'];
          if (manual == null || manual == 0 || manual == false) topics[room] = [...topics[room]!]..sort((a, b) => b.lastSentAt - a.lastSentAt);
        }
      }
      final next = applyMessage(chats, message, userId);
      if (next == null) {
        _reloadSoon();
      } else {
        chats = next;
        _saveCache();
        _notify();
      }
    } else if (type == 'presence') {
      final id = (event['user_id'] as num?)?.toInt();
      if (id != null) {
        final status = event['status'] as String? ?? 'offline';
        presence[id] = status;
        status == 'online' && flag(event['mobile']) ? presenceMobile.add(id) : presenceMobile.remove(id);
        if (event['last_seen'] is num) lastSeen[id] = (event['last_seen'] as num).toInt();
        _stirred();
      }
    } else if (const ['user_created', 'user_updated', 'contacts_changed', 'directory_changed', 'presence_refresh'].contains(type)) {
      if (type == 'user_updated') _renamed(event);
      unawaited(loadPeople());
      unawaited(loadSpaces());
      // Как refreshDirectory в app.js: у нового в списке людей должны сразу быть точка «в сети» и фото
      unawaited(loadMe());
      unawaited(_loadPresence());
      unawaited(_loadAvatars());
      _reloadSoon();
    } else if (type == 'force_update') {
      onForceUpdate?.call(event['downloadUrl'] as String?, event['version'] as String?);
    } else if (type == 'force_restart') {
      onForceRestart?.call();
    } else if (type == 'get_log') {
      final journal = onJournal?.call();
      if (journal != null) _socket?.send({'type': 'client_log', 'req': event['req'], 'text': journal});
    } else if (type == 'folders_changed') {
      _foldersChanged();
    } else if (type == 'blocks_changed') {
      unawaited(loadBlocks());
    } else if (type == 'modules_changed') {
      unawaited(loadModules());
    } else if (type == 'voice_changed') {
      voiceEnabled = event['enabled'] != false;
      _notify();
    } else if (type == 'avatar_updated') {
      unawaited(_loadAvatars());
    } else if (type == 'force_logout') {
      unawaited(logout(intentional: true)); // администратор удалил или выгнал: как в нынешнем клиенте
    } else if (_changesList.contains(type)) {
      _reloadSoon();
    }
    _events.add(event);
  }

  // ── События, которые меняют не только открытую переписку ──

  /// Своё имя или тег сменили на другом устройстве или в админке.
  void _renamed(Map<String, dynamic> event) {
    final s = session;
    if (s == null || (event['user_id'] as num?)?.toInt() != s.userId) return;
    session = s.copyWith(user: {
      ...s.user,
      if (event['display_name'] is String) 'display_name': event['display_name'],
      if (event.containsKey('tag')) 'tag': event['tag'],
    });
    unawaited(_saveSession());
    _notify();
  }

  // Отметки, уже учтённые в списке: то же событие второй раз счётчик не растит
  final _listMarks = <String>{};

  /// «Доставлено» и «прочитано» — в галочку строки списка и темы (status_update и status_range в app.js).
  void _markList(Map<String, dynamic> event) {
    final single = event['message'];
    final chatId = ((single is Map ? single['chat_id'] : event['chat_id']) as num?)?.toInt();
    Chat mark(Chat chat) {
      final last = chat.lastMessage, status = last?['status'];
      if (chat.id != chatId || last == null) return chat;
      final id = (last['id'] as num?)?.toInt() ?? 0;
      if (single is Map) {
        if (single['id'] != last['id'] || single['status'] == null) return chat;
        return chat.copy({'last_message': {...last, 'status': single['status']}});
      }
      final from = (event['min_id'] as num?)?.toInt() ?? 0, to = (event['max_id'] as num?)?.toInt() ?? 0;
      if (status is! Map<String, dynamic> || id < from || id > to || (last['sender_id'] as num?)?.toInt() != userId) return chat;
      if (!_listMarks.add('${event['kind']}:${event['reader_id']}:$id')) return chat;
      return chat.copy({'last_message': {...last, 'status': Conversation.bumpedStatus(status, event['kind'] == 'read')}});
    }

    var changed = false;
    List<Chat> all(List<Chat> list) => [
          for (final chat in list)
            () {
              final next = mark(chat);
              changed |= !identical(next, chat);
              return next;
            }(),
        ];
    chats = all(chats);
    for (final room in topics.keys.toList()) {
      topics[room] = all(topics[room]!);
    }
    if (!changed) return;
    _saveCache();
    _notify();
  }

  /// Сохранённые хвосты чатов, которые сейчас не открыты, не должны отставать: их показывают до ответа сервера.
  void _keepTail(String type, Map<String, dynamic> event) {
    final s = session;
    final message = event['message'];
    final chatId = ((message is Map ? message['chat_id'] : event['chat_id']) as num?)?.toInt();
    if (s == null || chatId == null || conversation?.chatId == chatId) return;
    switch (type) {
      case 'message':
        if (message is Map<String, dynamic>) cache.pushTail(chatId, message, server: s.server, userId: s.userId);
      case 'message_edited':
        if (message is Map<String, dynamic>) cache.patchTail(chatId, message['id'], message, server: s.server, userId: s.userId);
      case 'message_deleted':
        cache.patchTail(chatId, event['message_id'], const {'deleted': 1, 'text': '', 'attachment': null}, server: s.server, userId: s.userId);
      case 'status_update':
        if (message is Map && message['status'] != null) cache.patchTail(chatId, message['id'], {'status': message['status']}, server: s.server, userId: s.userId);
    }
  }

  // Несколько событий подряд не должны перечитывать список столько же раз
  void _reloadSoon() {
    _reload?.cancel();
    _reload = Timer(const Duration(milliseconds: 300), () => unawaited(loadChats()));
  }

  var _listRequest = 0, _listPending = 0;
  /// Пока список шёл с сервера, пришло то, что его меняет: ответ мог этого ещё не знать.
  var _listStale = false;

  Future<void> loadChats() async {
    final asked = ++_listRequest;
    _listPending++;
    _listStale = false;
    // Фото группы и комнаты меняют без отдельного события (loadChats в app.js перечитывал их всегда)
    unawaited(_loadAvatars());
    final ApiResult r;
    try {
      r = await request('GET', '/chats');
    } finally {
      _listPending--;
    }
    final data = r.data;
    final s = session;
    // Начат более новый запрос — этот ответ уже не нужен
    if (!r.ok || data is! List || s == null || asked != _listRequest) return;
    await secrets.open(s.userId);
    if (session == null) return;
    chats = [for (final c in data.cast<Map<String, dynamic>>()) if (!(Chat(c).secret && secrets.hidden(Chat(c).id))) Chat(c)];
    _saveCache();
    _watchMutes();
    _notify();
    if (_listStale) _reloadSoon();
    // Комнаты, которой больше нет, не остаётся и на экране
    if (activeRoom != null && !chats.any((c) => c.id == activeRoom)) leaveRoom();
    topics.removeWhere((id, _) => !chats.any((c) => c.id == id && c.hasTopics));
    // Приложение закрыли, не выходя из пустого чата, — убираем при запуске, один раз
    if (!_emptySwept) {
      _emptySwept = true;
      for (final c in [...chats]) {
        if (c.id != conversation?.chatId) unawaited(_dropEmptyDirect(c.id));
      }
    }
    _openPending();
    await Future.wait([for (final c in chats) if (c.hasTopics) loadTopics(c.id)]);
    _openPending();
  }

  void _openPending() {
    final pending = _pendingOpen;
    if (pending != null && findChat(pending) != null) openFromAlert(pending);
  }

  void _saveCache() {
    final s = session;
    if (s != null) cache.save(chats, server: s.server, userId: s.userId);
  }

  // ── Выход ──

  /// [intentional] — человек вышел сам: ключ этого устройства отзывается и на сервере.
  Future<void> logout({bool intentional = false}) async {
    if (session == null) return;
    _epoch++;
    final server = _server;
    session = null;
    _socket?.close();
    _socket = null;
    _refresh?.cancel();
    _reload?.cancel();
    _status?.cancel();
    chats = const [];
    conversation?.dispose();
    conversation = null;
    outbox.clear();
    drafts.clear();
    saveDrafts();
    _draftsFile = null;
    uploads.forget();
    for (final voice in [...failedVoices]) {
      dropVoice(voice);
    }
    secrets.close();
    calls.reset();
    places.clear();
    topics.clear();
    _listMarks.clear();
    activeRoom = null;
    blocked = {};
    blockedPeople = [];
    modules = [];
    _setGifRoute(null);
    announcements.clear();
    people = [];
    folders = [];
    spaces = [];
    _foldersReload?.cancel();
    _muteTimer?.cancel();
    lastSeen = {};
    presence = {};
    presenceMobile = {};
    avatars = const {};
    final key = _decode(await store.read('device_key'))['key'];
    await store.delete('device_key');
    await store.delete('session');
    cache.clear();
    // Явный выход убирает и скачанное с этого сервера: компьютер может перейти другому человеку
    if (intentional) media.forgetServer(server.file(''));
    // Явный выход снимает и профиль с диска, иначе следующий запуск вошёл бы снова
    if (intentional) await ha?.clear();
    if (intentional) onLeft?.call();
    _show(Phase.signedOut);
    if (intentional && key is String) await api.send(server, 'POST', '/auth/device-logout', body: {'key': key});
  }

  void _show(Phase next) {
    phase = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _stirred() {
    if (!_disposed) activity.stir();
  }

  @override
  void dispose() {
    _muteTimer?.cancel();
    _gifViaTimer?.cancel();
    _disposed = true;
    _epoch++;
    _socket?.close();
    _refresh?.cancel();
    _reload?.cancel();
    _status?.cancel();
    _away?.cancel();
    activity.dispose();
    _events.close();
    _notices.close();
    _secretRequests.close();
    _opened.close();
    secrets.dispose();
    calls.dispose();
    cache.flush();
    super.dispose();
  }
}
