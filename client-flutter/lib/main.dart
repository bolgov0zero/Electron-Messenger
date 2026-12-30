import 'dart:async';
import 'ui/mobile/native.dart';
import 'ui/mobile/symbols.dart';
import 'ui/start_error.dart';
import 'platform/mobile.dart';
import 'calls/mobile_surface.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'core/account_session.dart';
import 'core/accounts.dart';
import 'core/appearance.dart';
import 'calls/bridge.dart';
import 'calls/call_window.dart';
import 'calls/host.dart';
import 'calls/incoming_window.dart';
import 'calls/local.dart';
import 'calls/tones.dart';
import 'core/audio.dart';
import 'core/calls.dart';
import 'core/downloads.dart';
import 'core/media_cache.dart';
import 'platform/app_shell.dart';
import 'platform/single_instance.dart';
import 'core/chat_cache.dart';
import 'core/electron_cleanup.dart';
import 'core/electron_import.dart';
import 'core/ha.dart';
import 'core/secret_store.dart';
import 'core/update.dart';
import 'platform/crashes.dart';
import 'platform/diag.dart';
import 'platform/electron_secrets.dart';
import 'platform/ha_windows.dart';
import 'platform/key_vault.dart';
import 'platform/system_info.dart';
import 'smoke.dart';
import 'ui/app.dart';
import 'ui/dialogs.dart';
import 'ui/design/emoji.dart';
import 'ui/design/motion.dart';

// Держит замок, пока приложение живёт. Именно список: переменную, которую никто не читает, релизная сборка
// выбрасывает — файл закрывался сборщиком мусора, замок снимался и запускалась вторая копия
final _held = <RandomAccessFile>[];

Future<void> main(List<String> args) async {
  AppBinding.ensure();
  if (!isMobile) return _start(args);
  // Без терминала и журналов системы человек увидел бы только пустой экран: ошибку запуска показываем на нём
  try {
    await _start(args);
  } catch (e, stack) {
    runApp(StartError('$e\n\n$stack'));
  }
}

Future<void> _start(List<String> args) async {
  // Окна звонка запускают тот же main: у них свои связь и память, ни замка, ни учётных записей им не нужно
  final window = isMobile ? null : await subWindowKind();
  if (window == callWindowKind || window == incomingWindowKind) {
    // Свои ошибки окно отдаёт главному: журнал пишет он
    catchErrors((where, error, stack) => unawaited(
        toMain.invokeMethod('error', {'where': where, 'error': '$error', 'stack': '$stack'}).catchError((Object _) => null)));
    unawaited(watchCrashes(appDataDir()));
  }
  switch (window) {
    case callWindowKind:
      await startCallWindow();
      return;
    case incomingWindowKind:
      await startIncomingWindow();
      return;
  }
  // Песочница iOS: вне папки приложения писать некуда, поэтому без ответа системы запускаться незачем
  if (Platform.isIOS) iosHome = (await shellCall<String>('home'))!;
  final dir = appDataDir();
  await dir.create(recursive: true);
  // Одна копия на папку данных: две по очереди меняли бы ключ устройства, и сервер отозвал бы его как украденный.
  // Повторный запуск показывает уже открытое окно
  final lock = File('${dir.path}${Platform.pathSeparator}lock').openSync(mode: FileMode.append);
  // Перезапуск после обновления и по команде: прежняя копия ещё закрывается, ждём, пока отпустит замок
  final relaunched = args.contains('--after-update') || args.contains('--restart');
  // На телефоне второй копии не бывает
  for (var attempt = 0; !isMobile; attempt++) {
    try {
      lock.lockSync();
      break;
    } on FileSystemException {
      if (relaunched && attempt < 75) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        continue;
      }
      stdout.writeln('клиент уже запущен');
      await wakeInstance(dir, args);
      exit(0);
    }
  }
  _held.add(lock);
  final diag = Diag(dir);
  catchErrors(diag.error);
  unawaited(watchCrashes(dir));
  unawaited(reportCrashes(dir, diag));
  appearance = Appearance(File('${dir.path}${Platform.pathSeparator}appearance.json'));
  final vault = SharedVault(smokeEnabled && Platform.environment['CHAT_SMOKE_PLAIN_KEY'] == '1'
      ? PlainFileVault(File('${dir.path}${Platform.pathSeparator}vault.key'))
      : platformKeyVault(dir, log: diag.call));
  if (Platform.isIOS) SystemInfo.iosTimeZone = await shellCall<String>('timeZone') ?? '';
  final system = SystemInfo.current();
  // Переход с Electron: только в установочной сборке, которая заменяет прежний клиент, и только пока своих данных нет
  const replaces = bool.fromEnvironment('REPLACES_ELECTRON');
  final forced = smokeEnabled ? Platform.environment['CHAT_IMPORT_ELECTRON'] : null;
  if (replaces || forced != null) {
    final from = forced != null ? Directory(forced) : electronDataDir();
    try {
      final imported = await importElectron(
        from: from,
        to: dir,
        decrypt: electronDecrypt(from, log: diag.call),
        store: (folder) => FileSecretStore(folder, vault, log: diag.call),
        log: diag.call,
      );
      if (imported && Platform.isWindows) await shellCall('takeAutostart');
      // Метка переживает неудачную уборку: занятые файлы удалятся при следующем запуске
      final pending = File('${dir.path}${Platform.pathSeparator}electron-cleanup');
      if (imported) await pending.writeAsString('');
      if (await pending.exists()) {
        unawaited(cleanElectronData(from, log: diag.call).then((clean) async {
          if (clean) await pending.delete();
        }));
      }
    } catch (e) {
      diag.call('ОШИБКА · Перенос: Данные Electron не перенесены: $e');
    }
    if (replaces && Platform.isMacOS) {
      final program = File(Platform.resolvedExecutable);
      unawaited(cleanBundle(program.parent.parent, executable: 'MacOS/${program.uri.pathSegments.last}', log: diag.call));
    }
    appearance = Appearance(File('${dir.path}${Platform.pathSeparator}appearance.json'));
  }
  // «Высокая доступность» (Windows): профиль и оформление на выбранном диске
  final ha = openHaDisk(log: diag.call);
  if (ha != null) appearance = Appearance(File('${dir.path}${Platform.pathSeparator}appearance.json'), ha.settings);
  if (Platform.isWindows && haSetup == null) {
    haSetup = HaSetup(
      current: haDrive(),
      drives: listDrives,
      apply: (letter) async {
        if (!setHaDrive(letter)) return false;
        await Updater.current?.relaunch('--restart');
        return true;
      },
    );
  }
  // Проверка окна «Высокой доступности» на других системах: выдуманные диски, ничего не записывается
  if (smokeEnabled && Platform.environment['CHAT_SMOKE_HA'] == '1') {
    haSetup = HaSetup(
      current: 'U',
      drives: () => const [Drive('C', '', 'local'), Drive('U', 'Мои документы', 'network')],
      apply: (letter) async => false,
    );
  }
  final shell = AppShell(dir, log: diag.call, quiet: smokeEnabled && Platform.environment['CHAT_SMOKE_NOTIFY'] != '1');
  final env = Platform.environment;
  // Телефон сам себя не обновляет: приложение ставится заново тем же способом
  final updater = Updater.current = isMobile
      ? null
      : Updater(
          betaByDefault: clientBeta,
          dir: dir,
          version: clientVersion,
          log: diag.call,
          quit: shell.quit,
          releasesUrl: smokeEnabled ? env['CHAT_SMOKE_RELEASES'] : null,
          dryRun: smokeEnabled && env['CHAT_SMOKE_INSTALL'] == 'dry',
        );
  late final Accounts accounts;
  accounts = Accounts(
    dir: dir,
    create: (folder) {
      late final AccountSession session;
      // Строка журнала называет запись: «Имя (сервер)» (accLabel в main.js)
      void log(String message) {
        final saved = session.session;
        final label = saved != null
            ? 'Запись «${saved.user['display_name']}» (${saved.server})'
            : folder.path == dir.path ? 'Первая запись' : 'Запись ${folder.path.split('acc-').last}';
        diag.call('$label: $message');
      }

      session = AccountSession(store: FileSecretStore(folder, vault, log: diag.call), cache: ChatCache(folder), system: system, log: log);
      session.ha = ha;
      shell.attach(session);
      if (updater != null) {
        session.updateChannel = () => updater.channel.name;
        session.onForceUpdate = (url, version) {
          final saved = session.session;
          unawaited(updater.force(url,
              version: version,
              server: saved == null ? null : UpdateServer(saved.server, saved.token),
              report: session.reportUpdate,
              notice: session.notice));
        };
        session.onForceRestart = () => unawaited(updater.relaunch('--restart'));
      }
      session.onJournal = () {
        final own = session.session;
        if (own == null) return '';
        return journalFor(diag.read(), server: own.server, others: [
          for (final entry in accounts.listed)
            if (entry.session.session case final s?) s.server,
        ]);
      };
      return session;
    },
    log: diag.call,
    single: ha != null,
  );
  // Обновления берутся с сервера первой добавленной учётной записи (core/update.dart)
  updater?.servers = () => [
        for (final entry in accounts.listed)
          if (entry.session.session case final s?) UpdateServer(s.server, s.token),
      ];
  updater?.onPreferences = () {
    for (final entry in accounts.listed) {
      entry.session.sendClientInfo();
    }
  };
  await loadEmoji();
  MediaKit.ensureInitialized();
  final sep = Platform.pathSeparator;
  downloads = Downloads(File('${dir.path}${sep}downloads.json'));
  media = MediaCache(appCacheDir());
  voicePlayer = VoicePlayer(File('${dir.path}${sep}voice.json'));
  trackTouches();
  await loadSymbols(allSymbols);
  Calls.surface = isMobile ? MobileCallSurface(log: diag.call) : CallHost(log: diag.call);
  Calls.tones = PlayerTones(dir);
  Calls.local = FileCallLocal(File('${dir.path}${sep}calls.json'));
  Calls.theme = () {
    final forced = smokeEnabled ? smokeTheme : ThemeMode.system;
    final dark = switch (forced) {
      ThemeMode.light => false,
      ThemeMode.dark => true,
      _ => switch (appearance.theme) {
          ThemeChoice.light => false,
          ThemeChoice.navy => true,
          ThemeChoice.system => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark,
        },
    };
    final accent = accents[appearance.accent]!;
    return {'dark': dark, 'accent': '#${((dark ? accent.dark : accent.light) & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'};
  };
  final shot = GlobalKey();
  await accounts.load();
  diag.call('Приложение: Запущено, версия $clientVersion, учётных записей: ${accounts.listed.length}');
  final app = ChatApp(accounts: accounts, themeMode: smokeEnabled ? smokeTheme : ThemeMode.system);
  // Пока снимается экран для сверки, мышь не действует: окно проверки появляется поверх работы человека
  final capturing = smokeEnabled && Platform.environment.containsKey('CHAT_SMOKE_SHOT') && !Platform.environment.containsKey('CHAT_SMOKE_MOUSE');
  runApp(RepaintBoundary(key: shot, child: capturing ? AbsorbPointer(child: app) : app));
  shell.confirmCall = () async {
    final context = appNavigator.currentContext;
    return context != null && await confirmDialog(context, 'Войти в звонок по ссылке? Включатся камера и микрофон.', ok: 'Войти', danger: false);
  };
  await shell.start(accounts);
  // Повторный запуск показывает окно; со ссылкой electron-messenger:// — ещё и открывает звонок
  String? linkIn(List<String> args) => args.where((a) => a.startsWith('electron-messenger://')).firstOrNull;
  if (!isMobile) {
    await serveInstance(dir, (args) {
      final link = linkIn(args);
      unawaited(link != null ? shell.openLink(link) : shellCall('show'));
    });
  }
  final link = linkIn(args);
  if (link != null) unawaited(shell.openLink(link));
  // Сборка для разработки не забирает ссылки у установленного клиента
  if (!clientVersion.contains('-dev') || (smokeEnabled && env['CHAT_SMOKE_PROTOCOL'] == '1')) unawaited(shell.registerLinks());
  // Проверка без человека к GitHub не обращается
  if (updater != null && (!smokeEnabled || updater.releasesUrl != null)) updater.schedule();
  if (smokeEnabled) runSmoke(accounts, shot, relaunched: relaunched);
}
