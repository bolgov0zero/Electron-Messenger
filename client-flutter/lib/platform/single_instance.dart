// Одна копия приложения: повторный запуск не открывает второе окно, а показывает первое
// (requestSingleInstanceLock в client/main.js). Связь — по локальному порту, адрес лежит в папке данных.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'app_shell.dart';

File _file(Directory dir) => File('${dir.path}${Platform.pathSeparator}instance.json');

/// Первая копия: ждёт вторых и получает их аргументы.
Future<void> serveInstance(Directory dir, void Function(List<String> args) onSecond) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final token = List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  server.listen((socket) {
    utf8.decoder.bind(socket).transform(const LineSplitter()).listen((line) {
      try {
        final message = jsonDecode(line) as Map<String, dynamic>;
        if (message['token'] == token) onSecond((message['args'] as List).cast<String>());
      } catch (_) {
        // чужое подключение
      }
      socket.destroy();
    }, onError: (_) => socket.destroy());
  });
  _file(dir).writeAsStringSync(jsonEncode({'port': server.port, 'token': token, 'pid': pid}));
}

/// Вторая копия: передать первой аргументы и разрешить ей выйти на передний план.
Future<void> wakeInstance(Directory dir, List<String> args) async {
  try {
    final saved = jsonDecode(_file(dir).readAsStringSync()) as Map<String, dynamic>;
    await shellCall('allowForeground', {'pid': saved['pid']});
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, saved['port'] as int, timeout: const Duration(seconds: 3));
    socket.writeln(jsonEncode({'token': saved['token'], 'args': args}));
    await socket.flush();
    await socket.close();
  } catch (_) {
    // первая копия только запускается или уже закрывается
  }
}
