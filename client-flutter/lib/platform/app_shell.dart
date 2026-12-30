// Окно приложения, значок в трее, счётчик непрочитанного, уведомления, автозапуск и скрытие панели (client/main.js).
// Системные вызовы — в runner каждой платформы (канал app/shell).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/account_session.dart';
import '../core/accounts.dart';
import '../core/appearance.dart';
import '../core/format.dart';
import '../core/media_cache.dart';
import '../core/socket.dart';
import 'mobile.dart';
import 'sound.dart';
import 'video_prep.dart';

const _channel = MethodChannel('app/shell');

/// Вызов runner; в тестах и там, где функции нет, — null.
Future<T?> shellCall<T>(String method, [Object? arguments]) async {
  try {
    return await _channel.invokeMethod<T>(method, arguments);
  } on MissingPluginException {
    return null;
  }
}

class AppShell with WidgetsBindingObserver {
  AppShell(this.dir, {required this.log, this.quiet = false});

  /// Запущенная оболочка; null — в тестах.
  static AppShell? current;

  final Directory dir;
  final void Function(String message) log;
  /// Проверка без человека: уведомления только в журнал, звука нет.
  final bool quiet;

  Accounts? _accounts;
  Accounts? get accounts => _accounts;
  /// Спросить человека, входить ли в звонок по внешней ссылке; не задано — не входить.
  Future<bool> Function()? confirmCall;
  final _alerts = <int, (AccountSession, int?)>{};
  /// Номер уведомления не должен повторяться после перезапуска: macOS считает уведомление с номером того, что ещё
  /// лежит в центре уведомлений, его обновлением и баннер не показывает. Windows и Linux держат номер в 32 битах.
  var _alertId = Random().nextInt(1 << 30);
  var _count = 0;
  Timer? _blink, _saveBounds;
  var _lit = false;
  var _taskbarDark = true;
  final _icons = <String, Uint8List>{};
  /// На сколько окно сузилось при скрытии панели: на столько же и расширится.
  int? _narrowed;

  File get _boundsFile => File('${dir.path}${Platform.pathSeparator}window-bounds.json');

  void attach(AccountSession session) {
    session.onAlert = (title, body, chatId) => unawaited(_notify(session, title, body, chatId));
    session.onBeep = () {
      if (!quiet) unawaited(playNotificationSound());
    };
  }

  Future<void> start(Accounts accounts) async {
    current = this;
    _accounts = accounts;
    _channel.setMethodCallHandler(_onCall);
    Object? bounds;
    try {
      bounds = jsonDecode(_boundsFile.readAsStringSync());
    } catch (_) {
      // окно ещё не двигали
    }
    // Проверка телефонного интерфейса на компьютере: окно может быть шириной с телефон
    final state = await shellCall<Map>('start', {'bounds': bounds is Map ? bounds : null, 'minWidth': isMobile ? 360 : (appearance.hideSidebar ? 400 : 1000), 'minHeight': 700});
    _taskbarDark = state?['taskbarDark'] != false;
    final link = state?['link'];
    if (link is String) unawaited(openLink(link));
    WidgetsBinding.instance.addObserver(this);
    accounts.addListener(_update);
    await _tray();
    _update();
  }

  Future<Object?> _onCall(MethodCall call) async {
    final args = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'activate':
        await shellCall('show');
      case 'quit':
        await quit();
      case 'link':
        final link = args['url'];
        if (link is String) unawaited(openLink(link));
      case 'notification':
        final target = _alerts.remove((args['id'] as num?)?.toInt());
        await shellCall('show');
        if (target == null) return null;
        final (session, chatId) = target;
        final entry = _accounts?.entries.where((e) => identical(e.session, session)).firstOrNull;
        // Уведомление записи, которая сейчас не открыта, — переключаемся на неё
        if (entry != null) _accounts!.select(entry.id);
        if (chatId != null) session.openFromAlert(chatId);
      case 'bounds':
        _saveBounds?.cancel();
        _saveBounds = Timer(const Duration(milliseconds: 400), () {
          try {
            _boundsFile.writeAsStringSync(jsonEncode(args));
          } on FileSystemException {
            // положение окна не переживёт перезапуск
          }
        });
      case 'videoProgress':
        videoProgress(args);
      case 'theme':
        _taskbarDark = args['taskbarDark'] != false;
        await _icon();
    }
    return null;
  }

  /// Ссылка electron-messenger:// — вход в звонок на сервере открытой учётной записи.
  Future<void> openLink(String link) async {
    if (chatLinkTarget(link) case final chat?) return openChatLink(chat.chat, server: chat.server, message: chat.message);
    final target = deepLinkTarget(link);
    if (target == null) return;
    await shellCall('show');
    // Приложение может ещё входить в учётную запись: ждём до двадцати секунд
    for (var i = 0; i < 40; i++) {
      final session = _accounts?.current.session;
      if (session != null && session.phase == Phase.signedIn && session.link == LinkState.online && session.calls.enabled) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final session = _accounts?.current.session;
    if (session == null || session.phase != Phase.signedIn) return;
    final token = callLinkToken(target, session.siteUrl);
    if (token == null) return session.notice('Эта ссылка с другого сервера. Войдите на нужный сервер и откройте её снова');
    // Ссылку мог открыть любой сайт, а звонок включает камеру и микрофон
    if (!(await confirmCall?.call() ?? false)) return;
    await session.calls.joinLink(token);
  }

  /// Ссылка на переписку (уведомление с телефона): выбрать учётную запись того сервера и открыть чат.
  Future<void> openChatLink(int chat, {String? server, int? message}) async {
    final accounts = _accounts;
    if (accounts == null) return;
    await shellCall('show');
    // Приложение могло только что запуститься: ждём входа и списка чатов
    bool ready(AccountSession s) => s.phase == Phase.signedIn && s.chats.isNotEmpty;
    AccountEntry? entry;
    for (var i = 0; i < 40; i++) {
      final suitable = [
        for (final e in [accounts.current, ...accounts.listed])
          if (e.session.session != null && (server == null || sameServer(e.session.siteUrl, server))) e
      ];
      // Номера чатов у разных серверов свои, а у двух записей одного — общие: берём ту, где такой чат есть
      entry = suitable.where((e) => ready(e.session) && e.session.findChat(chat) != null).firstOrNull ?? suitable.firstOrNull;
      if (entry != null && ready(entry.session)) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (entry == null) {
      if (server != null) accounts.current.session.notice('Эта ссылка с другого сервера. Войдите на нужный сервер и откройте её снова');
      return;
    }
    accounts.select(entry.id);
    final session = entry.session;
    // Тема комнаты известна только вместе с темами: догружаем
    if (session.findChat(chat) == null) {
      for (final room in [for (final c in session.chats) if (c.hasTopics) c.id]) {
        await session.loadTopics(room);
        if (session.findChat(chat) != null) break;
      }
    }
    // Телефон, нажали на уведомление: чат открывается как обычно, с плашкой «Непрочитанные», без прыжка и подсветки
    if (isMobile) {
      session.openFromAlert(chat, notified: message);
      // Уведомление могло быть о звонке: пока приложение спало, вызов по связи не дошёл — спрашиваем сами
      unawaited(session.calls.load());
    } else {
      session.openFromAlert(chat);
      if (message != null) unawaited(session.conversation?.jumpToMessage(message) ?? Future<void>.value());
    }
  }

  /// Windows: записать в реестр, что такие ссылки открывает это приложение.
  Future<void> registerLinks() async {
    if (Platform.isWindows) await shellCall('registerLinks');
  }

  Future<void> quit() async {
    _blink?.cancel();
    // Опись кэша пишется с задержкой: без этого скачанное за последние секунды пропало бы
    media.flush();
    await shellCall('quit');
  }

  Future<void> _notify(AccountSession session, String title, String body, int? chatId) async {
    final id = ++_alertId;
    _alerts[id] = (session, chatId);
    if (_alerts.length > 50) _alerts.remove(_alerts.keys.first);
    if (quiet) {
      stdout.writeln('SMOKE уведомление системы: $title | $body | $chatId');
      return;
    }
    final error = await shellCall<String>('notify', {'id': id, 'title': title, 'body': body});
    if (error != null) log('ОШИБКА · Уведомления: Уведомление не показано ($error)');
  }

  // ── Значок и счётчик ──

  Future<Uint8List> _asset(String name) async => _icons[name] ??= (await rootBundle.load('assets/tray/$name')).buffer.asUint8List();

  Future<Map<String, Object>> _image() async {
    if (_lit) return {'icon': await _asset('tray-message.png'), 'icon2x': await _asset('tray-message-2x.png'), 'template': false};
    if (Platform.isMacOS) return {'icon': await _asset('trayTemplate.png'), 'icon2x': await _asset('trayTemplate-2x.png'), 'template': true};
    final dark = Platform.isWindows ? _taskbarDark : WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark;
    return {'icon': await _asset(dark ? 'tray-white-24.png' : 'tray-dark-24.png'), 'template': false};
  }

  Future<void> _tray() async => shellCall('tray', {'label': _count > 0 ? 'Electron ($_count)' : 'Electron', ...await _image()});
  Future<void> _icon() async => shellCall('trayIcon', await _image());

  @override
  void didChangePlatformBrightness() => unawaited(_icon());

  /// Счётчик — сумма по всем учётным записям.
  void _update() {
    final accounts = _accounts!;
    final count = accounts.entries.fold(0, (n, e) => n + e.session.unreadTotal);
    if (count == _count) return;
    final grew = count > _count;
    _count = count;
    if (count > 0) {
      _blink ??= Timer.periodic(const Duration(milliseconds: 600), (_) {
        _lit = !_lit;
        unawaited(_icon());
      });
    } else {
      _blink?.cancel();
      _blink = null;
      _lit = false;
    }
    unawaited(_tray());
    unawaited(() async {
      await shellCall('badge', {'count': count, 'overlay': count > 0 && Platform.isWindows ? await _asset(count > 99 ? 'overlay-more.png' : 'overlay-$count.png') : null});
      if (count == 0) {
        await shellCall('flash', {'on': false});
      } else if (grew && !accounts.focused) {
        await shellCall('flash', {'on': true});
      }
    }());
  }

  // ── Скрытие боковой панели ──

  /// Окно меняется на ширину убранных колонок (toggleSidebar в app.js).
  Future<void> toggleSidebar({required bool rail}) async {
    final hide = !appearance.hideSidebar;
    appearance.change(hideSidebar: hide);
    final delta = _narrowed ?? (rail ? 304 : 376) - 70 + (rail ? 84 : 0);
    _narrowed = hide ? delta : null;
    await shellCall('resize', {'delta': hide ? -delta : delta, 'minWidth': hide ? 400 : 1000, 'minHeight': 700});
  }

  // ── Автозапуск ──

  File get _desktopEntry {
    final env = Platform.environment;
    final config = env['XDG_CONFIG_HOME'];
    final base = config != null && config.isNotEmpty ? config : '${env['HOME']}/.config';
    return File('$base/autostart/electron-messenger-flutter.desktop');
  }

  Future<bool> autostart() async => Platform.isLinux ? _desktopEntry.existsSync() : await shellCall<bool>('autostart') ?? false;

  /// Приложение открывается само после входа в систему, свёрнутым. null — получилось.
  Future<String?> setAutostart(bool on) async {
    try {
      if (Platform.isLinux) {
        if (on) {
          _desktopEntry.parent.createSync(recursive: true);
          _desktopEntry.writeAsStringSync('[Desktop Entry]\nType=Application\nName=Electron Messenger\nExec="${Platform.resolvedExecutable}" --hidden\nTerminal=false\n');
        } else if (_desktopEntry.existsSync()) {
          _desktopEntry.deleteSync();
        }
        return null;
      }
      final error = await shellCall<String>('setAutostart', {'on': on});
      if (error != null) log('ОШИБКА · Приложение: Автозапуск не изменён ($error)');
      return error == null ? null : 'Не удалось изменить автозапуск';
    } on FileSystemException catch (e) {
      log('ОШИБКА · Приложение: Автозапуск не изменён ($e)');
      return 'Не удалось изменить автозапуск';
    }
  }
}
