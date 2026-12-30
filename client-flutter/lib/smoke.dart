// Проверка сборки без участия человека. Есть только при --dart-define=SMOKE=true, в обычной сборке выключена.
//   CHAT_SMOKE_SERVER/USER/PASSWORD — войти, если нет сохранённого входа (только тестовая учётная запись)
//   CHAT_SMOKE_SECONDS — через сколько секунд сохранить снимок (CHAT_SMOKE_SHOT) и выйти
//   CHAT_SMOKE_THEME=light|dark — тема независимо от системной; снимок всегда с двойной плотностью
//   CHAT_SMOKE_DO=menu:номер|reply:номер|edit:номер|forward:номер|delete:номер|jump:номер — действие в открытом чате
//                |pop|reactions:номер|mention|search:слово|linkask|lprev|hover:x:y — панели и окна
//                |upmenu|upmenuon|fmtbar|fmttext|fmtprev|fmtempty|fmtplain|fmtlink|fmtstate|fmtspell|inmenu — форматирование
//                |room:номер|topic:комната:тема|find:слово|filter:имя|ctx:номер|ctxmute:номер — список слева
//                |tab:имя|settings:раздел — вкладки и настройки
//                |win:окно[:номер] — addcontact, newchat, newperson, newgroup, chatkind, profile, group, foldernew
//                |ctxfolder:чат|folder:номер — меню «В папку», выбор папки
//                |popup|banner|headmenu|win:announce|win:anpick|win:anpopupkind — объявления
//                |acc:add|acc:номер — несколько учётных записей (новая входит по CHAT_SMOKE_ADD_USER/PASSWORD)
//                |rec:hold|rec:will|rec:lock|rec:send|rec:short — запись голосового (микрофон подменён)
//                |gifon|gifpop[:emoji] — включить модуль GIF и открыть окно смайлов (CHAT_SMOKE_GIF — адрес подставного Klipy)
//   CHAT_SMOKE_ATTACH=путь — приложить файл к открытому чату и отправить; CHAT_SMOKE_VIDEO_ANY=1 — переделывать любое видео
//   CHAT_SMOKE_TAB=media|files|links — вкладка окна группы
//   CHAT_SMOKE_MOUSE=1 — не отключать мышь (нужно для hover)
//   CHAT_SMOKE_OPEN=название или номер — открыть этот чат; CHAT_SMOKE_SEND=текст — отправить в него сообщение
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'core/account_session.dart';
import 'core/accounts.dart';
import 'core/recording.dart';
import 'core/gif.dart';
import 'core/uploads.dart';
import 'ui/voice_bar.dart' show voiceMicrophone;

const smokeEnabled = bool.fromEnvironment('SMOKE');

/// Вкладка, с которой открыть окно группы (CHAT_SMOKE_TAB).
final smokeTab = smokeEnabled ? Platform.environment['CHAT_SMOKE_TAB'] : null;

/// Действие для снимка: его выполняет открытый чат.
final smokeCommand = ValueNotifier<String?>(null);

/// Отступы вырезов телефона для проверки на компьютере.
final EdgeInsets? smokeInsets = () {
  final parts = smokeEnabled ? Platform.environment['CHAT_SMOKE_INSETS']?.split(',') : null;
  return parts == null || parts.length != 2 ? null : EdgeInsets.only(top: double.parse(parts[0]), bottom: double.parse(parts[1]));
}();

ThemeMode get smokeTheme => switch (Platform.environment['CHAT_SMOKE_THEME']) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

void runSmoke(Accounts accounts, GlobalKey shot, {bool relaunched = false}) {
  // Перезапущенная копия унаследовала переменные: команды повторять не должна, иначе перезапускалась бы без конца
  final env = relaunched ? (Map.of(Platform.environment)..remove('CHAT_SMOKE_DO')) : Platform.environment;
  final account = accounts.current.session;
  voiceMicrophone = _SmokeMicrophone.new;
  if (env['CHAT_SMOKE_GIF'] != null) gifApi = env['CHAT_SMOKE_GIF']!;
  // «acc:add», «acc:номер» — добавить запись, переключиться; в новую входит CHAT_SMOKE_ADD_USER/PASSWORD
  var added = false;
  smokeCommand.addListener(() {
    final parts = (smokeCommand.value ?? '').split(':');
    if (parts.first != 'acc') return;
    if (parts.last != 'add') return accounts.select(accounts.entries[int.parse(parts.last)].id);
    accounts.add();
    final next = accounts.current.session;
    next.addListener(() {
      if (next.phase != Phase.signedOut || added || env['CHAT_SMOKE_ADD_USER'] == null) return;
      added = true;
      unawaited(next.login(env['CHAT_SMOKE_SERVER'] ?? '', env['CHAT_SMOKE_ADD_USER']!, env['CHAT_SMOKE_ADD_PASSWORD'] ?? '').then((error) {
        if (error != null) stdout.writeln('SMOKE ошибка входа второй записи: $error');
      }));
    });
  });
  var last = '';
  var tried = false;
  var opened = false;
  void watch() {
    final wanted = env['CHAT_SMOKE_OPEN'];
    if (wanted != null && !opened && account.phase == Phase.signedIn && account.link.name == 'online' && account.chats.isNotEmpty) {
      final chat = account.chats.where((c) => c.title(account.userId) == wanted || '${c.id}' == wanted).firstOrNull;
      if (chat != null) {
        opened = true;
        scheduleMicrotask(() {
          account.openChat(chat.id);
          final action = env['CHAT_SMOKE_DO'];
          if (action != null) _play(action);
          final file = env['CHAT_SMOKE_ATTACH'];
          if (file != null) {
            Timer(const Duration(seconds: 2), () async {
              await account.uploads.add([UploadSource.file(file)], (text) => stdout.writeln('SMOKE вложение: $text'));
              Timer.periodic(const Duration(milliseconds: 500), (timer) {
                if (account.uploads.busy) return;
                timer.cancel();
                final a = account.uploads.attachment;
                stdout.writeln('SMOKE вложение готово: ${a?['name']} ${a?['mime']} ${a?['size']}');
              });
            });
          }
          final text = env['CHAT_SMOKE_SEND'];
          // В секретный чат — через поле ввода: там текст шифруется
          if (text != null && chat.secret) {
            Timer(const Duration(seconds: 3), () => smokeCommand.value = 'type:$text');
          } else if (text != null) {
            Timer(const Duration(seconds: 2), () => account.sendText(chat.id, text));
          }
        });
      }
    }
    // Действие без открытого чата — для списка слева
    final alone = env['CHAT_SMOKE_DO'];
    if (wanted == null && alone != null && !opened && account.phase == Phase.signedIn && account.link.name == 'online' && account.chats.isNotEmpty) {
      opened = true;
      _play(alone);
    }
    final now = 'вход=${account.phase.name} связь=${account.link.name} чатов=${account.chats.length}';
    if (now != last) stdout.writeln('SMOKE $now');
    last = now;
    final server = env['CHAT_SMOKE_SERVER'];
    if (account.phase == Phase.signedOut && server != null && !tried) {
      tried = true;
      unawaited(account.login(server, env['CHAT_SMOKE_USER'] ?? '', env['CHAT_SMOKE_PASSWORD'] ?? '').then((error) {
        if (error != null) stdout.writeln('SMOKE ошибка входа: $error');
      }));
    } else if (account.phase == Phase.signedIn && !tried) {
      tried = true;
      stdout.writeln('SMOKE вход восстановлен без пароля: ${account.session!.username}');
    }
  }

  account.addListener(watch);
  // Окно входа могло появиться раньше подписки
  watch();
  // Выдача доступа к секретному чату: код — в вывод, подтверждение — через CHAT_SMOKE_APPROVE секунд после запроса
  var shownCode = false;
  account.secrets.addListener(() {
    final grant = account.secrets.grants.values.firstOrNull;
    if (grant == null || shownCode) return;
    shownCode = true;
    stdout.writeln('SMOKE код ${grant.code}');
  });
  account.secretRequests.listen((request) {
    stdout.writeln('SMOKE запрос доступа');
    final after = int.tryParse(env['CHAT_SMOKE_APPROVE'] ?? '');
    if (after == null) return;
    Timer(Duration(seconds: after), () async => stdout.writeln('SMOKE подтверждение: ${await account.secrets.approve(request) ?? 'готово'}'));
  });
  var callState = '';
  account.addListener(() {
    final c = account.calls.call, inc = account.calls.incoming;
    final state = c != null ? '${c.phase} mic=${c.mic} cam=${c.cam} ${c.peerName}' : inc != null ? 'входящий ${inc['call_id']}' : '';
    if (state == callState) return;
    callState = state;
    stdout.writeln('SMOKE звонок: ${state.isEmpty ? 'нет' : state}');
    // «answer:…» из CHAT_SMOKE_ANSWER — ответить на первый входящий
    if (inc != null && c == null && env['CHAT_SMOKE_ANSWER'] != null) {
      Timer(const Duration(seconds: 3), () => smokeCommand.value = 'answer:${env['CHAT_SMOKE_ANSWER']}');
    }
  });
  account.notices.listen((text) => stdout.writeln('SMOKE уведомление: $text'));
  account.events.listen((e) {
    if (e['type'] != 'message') return;
    final m = e['message'] as Map<String, dynamic>;
    stdout.writeln('SMOKE получено сообщение от ${m['sender_name']}: ${m['text']}');
  });

  final seconds = int.tryParse(env['CHAT_SMOKE_SECONDS'] ?? '');
  if (seconds == null) return;
  Timer(Duration(seconds: seconds), () async {
    final path = env['CHAT_SMOKE_SHOT'];
    final boundary = shot.currentContext?.findRenderObject();
    if (path != null && boundary is RenderRepaintBoundary) {
      final png = await (await boundary.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    }
    exit(0);
  });
}

// Команды через «;» выполняются по очереди: сначала, например, раздел, потом окно поверх него
void _play(String actions) {
  for (final (i, action) in actions.split(';').indexed) {
    Timer(Duration(milliseconds: 3000 + i * 800), () => smokeCommand.value = action);
  }
}

// Вместо настоящего микрофона: громкость «как у речи», а записью служит готовый файл из CHAT_SMOKE_VOICE
class _SmokeMicrophone implements Microphone {
  var _step = 0;
  String? _path;

  @override
  Future<bool> allowed() async => true;

  @override
  Future<void> start(String path) async {
    _path = path;
    final sample = Platform.environment['CHAT_SMOKE_VOICE'];
    if (sample != null) await File(sample).copy(path);
  }

  @override
  Future<double> peak() async => .12 + .5 * ((_step++ * 37) % 19) / 19;

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {
    if (_path != null && await File(_path!).exists()) await File(_path!).delete();
  }

  @override
  Future<void> dispose() async {}
}

/// Проверка без человека для окон звонка: снимок окна раз в две секунды в файл из переменной [shot] и
/// команды из переменной [play] (через «;», первая через три секунды).
Widget smokeWindow(Widget app, {required String shot, required String play, required void Function(String command) run, bool Function()? when}) {
  if (!smokeEnabled) return app;
  final env = Platform.environment;
  final key = GlobalKey();
  final path = env[shot];
  if (path != null) {
    Timer.periodic(const Duration(seconds: 2), (_) async {
      final boundary = key.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || when?.call() == false) return;
      try {
        final png = await (await boundary.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
        File(path).writeAsBytesSync(png!.buffer.asUint8List());
      } catch (_) {
        // окно ещё ничего не нарисовало
      }
    });
  }
  for (final (i, command) in (env[play] ?? '').split(';').where((c) => c.isNotEmpty).indexed) {
    Timer(Duration(seconds: 5 + i * 3), () => run(command));
  }
  return RepaintBoundary(key: key, child: app);
}
