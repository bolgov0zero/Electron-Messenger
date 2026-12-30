import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';

import '../platform/mobile.dart';

// Связь окон звонка с главным. У каждого окна свой экземпляр Flutter и своя память: всё идёт сообщениями.
//
// На Mac окна звонка — вторые экземпляры Flutter в том же процессе. На Windows и Linux — отдельные процессы этого же
// приложения, а сообщения идут строками JSON по соединению внутри машины: у движка Flutter 3.50 на Windows второй
// экземпляр в одном процессе роняет программу (flutter#197347), а плагин WebRTC на Linux во втором не работает вовсе.

const callWindowKind = 'call', incomingWindowKind = 'incoming';

final separateProcess = Platform.isWindows || Platform.isLinux;

/// Одна сторона разговора окон: тот же вид, что у канала desktop_multi_window.
class CallChannel {
  CallChannel(String name) : _window = WindowMethodChannel(name, mode: ChannelMode.unidirectional);

  final WindowMethodChannel _window;
  Future<dynamic> Function(MethodCall call)? _handler;
  Socket? _link;

  Future<void> setMethodCallHandler(Future<dynamic> Function(MethodCall call)? handler) async {
    _handler = handler;
    if (!separateProcess && !isMobile) await _window.setMethodCallHandler(handler);
  }

  Future<dynamic> invokeMethod(String method, [Object? arguments]) async {
    // Телефон: окон нет, звонок в этом же приложении — сообщение сразу попадает получателю
    if (isMobile) return _handler?.call(MethodCall(method, arguments));
    if (!separateProcess) return _window.invokeMethod<Object?>(method, arguments);
    final link = _link;
    if (link == null) throw StateError('окно звонка не подключено');
    link.writeln(jsonEncode({'m': method, 'a': ?arguments}));
    return true;
  }

  void _receive(String line) {
    final Object? message;
    try {
      message = jsonDecode(line);
    } catch (_) {
      return;
    }
    if (message is Map) unawaited(_handler?.call(MethodCall('${message['m']}', message['a'])));
  }
}

/// Слушает главное окно, пишут окна звонка.
final toMain = CallChannel('calls/main');
/// Слушает окно разговора.
final toCall = CallChannel('calls/window');
/// Слушает окно входящего звонка.
final toIncoming = CallChannel('calls/incoming');

/// Настройка своего окна кодом системы (macOS, Windows, Linux): размер, поверх всех, без фокуса, закрытие.
const nativeWindow = MethodChannel('app/callwin');

CallChannel _inbox(String kind) => kind == callWindowKind ? toCall : toIncoming;

Stream<String> _lines(Socket socket) => socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());

/// Что показывать в этом экземпляре: null — главное окно.
Future<String?> subWindowKind() async {
  if (separateProcess) {
    final kind = Platform.environment['CHAT_CALL_WINDOW'];
    if (kind == null) return null;
    await _connectToMain(kind);
    return kind;
  }
  try {
    final window = await WindowController.fromCurrentEngine();
    return window.arguments.isEmpty ? null : window.arguments;
  } catch (_) {
    return null;
  }
}

/// Сторона окна звонка: дозвониться до главного. Не стало главного — не нужно и окно.
Future<void> _connectToMain(String kind) async {
  try {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, int.parse(Platform.environment['CHAT_CALL_PORT']!));
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.writeln(Platform.environment['CHAT_CALL_TOKEN']);
    toMain._link = socket;
    _lines(socket).listen(_inbox(kind)._receive, onDone: () => exit(0), onError: (Object _) => exit(0));
    unawaited(socket.done.then((_) => exit(0), onError: (Object _) => exit(0)));
  } catch (_) {
    exit(1);
  }
}

/// Сторона главного окна: запустить процесс окна звонка и дождаться, пока он подключится.
/// [gone] — процесс кончился (закрылся или упал).
Future<int> startCallProcess(String kind, {required void Function() gone, void Function(String line)? output}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  // Случайное слово в окружении: чужая программа на этой машине подключиться вместо окна не сможет
  final random = Random.secure();
  final token = [for (var i = 0; i < 24; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  final connected = Completer<void>();
  server.listen((socket) {
    var trusted = false;
    socket.setOption(SocketOption.tcpNoDelay, true);
    _lines(socket).listen((line) {
      if (trusted) return toMain._receive(line);
      if (line != token || connected.isCompleted) return socket.destroy();
      trusted = true;
      _inbox(kind)._link = socket;
      connected.complete();
    }, onError: (Object _) {});
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
  });
  try {
    final process = await Process.start(Platform.resolvedExecutable, const [],
        environment: {'CHAT_CALL_WINDOW': kind, 'CHAT_CALL_PORT': '${server.port}', 'CHAT_CALL_TOKEN': token});
    // Вывод надо забирать, иначе окно встанет, когда переполнится труба
    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) => output?.call(line));
    }
    unawaited(process.exitCode.then((code) {
      output?.call('процесс окна звонка ($kind) завершился, код $code');
      _inbox(kind)._link = null;
      if (!connected.isCompleted) connected.completeError(StateError('окно звонка закрылось при запуске'));
      gone();
    }));
    try {
      await connected.future.timeout(const Duration(seconds: 15));
    } catch (_) {
      process.kill();
      rethrow;
    }
    return process.pid;
  } finally {
    await server.close();
  }
}

/// JSON из соседнего окна приходит картами без типов.
Map<String, dynamic> asMap(Object? value) => value is Map ? {for (final e in value.entries) '${e.key}': _plain(e.value)} : <String, dynamic>{};

Object? _plain(Object? value) => value is Map
    ? asMap(value)
    : value is List
        ? [for (final v in value) _plain(v)]
        : value;
