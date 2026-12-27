import 'dart:async';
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
import 'core/chat_cache.dart';
import 'core/secret_store.dart';
import 'platform/diag.dart';
import 'platform/key_vault.dart';
import 'platform/system_info.dart';
import 'smoke.dart';
import 'ui/app.dart';
import 'ui/design/emoji.dart';

// Держит замок, пока приложение живёт
// ignore: unused_element
RandomAccessFile? _lock;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Окна звонка запускают тот же main: у них свои связь и память, ни замка, ни учётных записей им не нужно
  switch (await subWindowKind()) {
    case callWindowKind:
      await startCallWindow();
      return;
    case incomingWindowKind:
      await startIncomingWindow();
      return;
  }
  final dir = appDataDir();
  await dir.create(recursive: true);
  // Одна копия на папку данных: две по очереди меняли бы ключ устройства, и сервер отозвал бы его как украденный.
  // Показ уже открытого окна — этап 8 (один экземпляр)
  final lock = File('${dir.path}${Platform.pathSeparator}lock').openSync(mode: FileMode.append);
  try {
    lock.lockSync();
  } on FileSystemException {
    stdout.writeln('клиент уже запущен');
    exit(0);
  }
  _lock = lock;
  final diag = Diag(dir);
  appearance = Appearance(File('${dir.path}${Platform.pathSeparator}appearance.json'));
  final vault = SharedVault(smokeEnabled && Platform.environment['CHAT_SMOKE_PLAIN_KEY'] == '1'
      ? PlainFileVault(File('${dir.path}${Platform.pathSeparator}vault.key'))
      : platformKeyVault(dir, log: diag.call));
  final system = SystemInfo.current();
  final accounts = Accounts(
    dir: dir,
    create: (folder) => AccountSession(store: FileSecretStore(folder, vault, log: diag.call), cache: ChatCache(folder), system: system, log: diag.call),
    log: diag.call,
  );
  await loadEmoji();
  MediaKit.ensureInitialized();
  final sep = Platform.pathSeparator;
  downloads = Downloads(File('${dir.path}${sep}downloads.json'));
  voicePlayer = VoicePlayer(File('${dir.path}${sep}voice.json'));
  Calls.surface = CallHost(log: diag.call);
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
  final app = ChatApp(accounts: accounts, themeMode: smokeEnabled ? smokeTheme : ThemeMode.system);
  // Пока снимается экран для сверки, мышь не действует: окно проверки появляется поверх работы человека
  final capturing = smokeEnabled && Platform.environment.containsKey('CHAT_SMOKE_SHOT') && !Platform.environment.containsKey('CHAT_SMOKE_MOUSE');
  runApp(RepaintBoundary(key: shot, child: capturing ? AbsorbPointer(child: app) : app));
  if (smokeEnabled) runSmoke(accounts, shot);
}
