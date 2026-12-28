import 'dart:convert';
import 'dart:io';

import 'package:electron_messenger/core/socket.dart';
import 'package:flutter_test/flutter_test.dart';

/// Местный сервер: считает подключения и отвечает на ping, пока не велено молчать.
Future<(HttpServer, List<WebSocket>)> server({bool Function()? silent}) async {
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final sockets = <WebSocket>[];
  http.listen((request) async {
    final ws = await WebSocketTransformer.upgrade(request);
    sockets.add(ws);
    ws.listen((data) {
      if ((jsonDecode(data as String) as Map)['type'] == 'ping' && silent?.call() != true) ws.add(jsonEncode({'type': 'pong'}));
    });
  });
  return (http, sockets);
}

Future<void> until(bool Function() done, {int seconds = 3}) async {
  for (var i = 0; i < seconds * 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  ChatSocket make(HttpServer http, {void Function()? rejected, List<Map<String, dynamic>>? events, Duration? ping}) => ChatSocket(
        url: () => Uri.parse('ws://127.0.0.1:${http.port}/ws'),
        onEvent: (e) => events?.add(e),
        onRejected: rejected ?? () {},
        retryStep: const Duration(milliseconds: 20),
        pingEvery: ping ?? const Duration(seconds: 20),
      );

  test('после обрыва подключается заново', () async {
    final (http, sockets) = await server();
    final events = <Map<String, dynamic>>[];
    final socket = make(http, events: events)..connect();
    await until(() => sockets.length == 1 && socket.state == LinkState.online);
    await sockets.first.close();
    await until(() => sockets.length == 2 && socket.state == LinkState.online);
    sockets.last.add(jsonEncode({'type': 'connected'}));
    await until(() => events.length == 1);
    socket.close();
    await http.close(force: true);
  });

  test('отказ 1008 — без переподключения', () async {
    final (http, sockets) = await server();
    var rejected = 0;
    final socket = make(http, rejected: () => rejected++)..connect();
    await until(() => sockets.length == 1);
    await sockets.first.close(WebSocketStatus.policyViolation);
    await until(() => rejected == 1);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(sockets.length, 1);
    expect(socket.state, LinkState.offline);
    await http.close(force: true);
  });

  test('нет pong — соединение считается мёртвым', () async {
    var silent = true;
    final (http, sockets) = await server(silent: () => silent);
    final socket = make(http, ping: const Duration(milliseconds: 50))..connect();
    await until(() => sockets.length >= 2);
    silent = false;
    socket.close();
    await http.close(force: true);
  });

  test('пауза растёт и не больше десяти шагов; сервера нет — не падает', () async {
    final (http, _) = await server();
    final port = http.port;
    await http.close(force: true);
    final states = <LinkState>[];
    final socket = ChatSocket(
      url: () => Uri.parse('ws://127.0.0.1:$port/ws'),
      onEvent: (_) {},
      onRejected: () {},
      onState: states.add,
      retryStep: const Duration(milliseconds: 5),
    )..connect();
    // Windows отказывает в соединении не сразу, а после нескольких повторов — около двух секунд на попытку
    await until(() => states.where((s) => s == LinkState.offline).length >= 12, seconds: 40);
    expect(socket.nextDelay, const Duration(milliseconds: 50));
    socket.close();
  });

  test('токен идёт в заголовке; прежнему серверу, который его там не видит, — в адресе', () async {
    for (final old in [false, true]) {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final seen = <(String?, String?)>[];
      http.listen((request) async {
        final header = request.headers.value('authorization'), query = request.uri.queryParameters['token'];
        seen.add((header, query));
        final ws = await WebSocketTransformer.upgrade(request);
        if (query == null && (old || header == null)) {
          await ws.close(WebSocketStatus.policyViolation, 'Unauthorized');
          return;
        }
        ws.listen((data) {
          if ((jsonDecode(data as String) as Map)['type'] == 'ping') ws.add(jsonEncode({'type': 'pong'}));
        });
      });
      final states = <LinkState>[];
      var opened = 0;
      var rejected = 0;
      final socket = ChatSocket(
        url: () => Uri.parse('ws://127.0.0.1:${http.port}/ws?inst=x'),
        token: () => 'abc',
        onEvent: (_) {},
        onRejected: () => rejected++,
        onState: states.add,
        onOpen: () => opened++,
        retryStep: const Duration(milliseconds: 20),
      )..connect();
      await until(() => seen.length == (old ? 2 : 1) && socket.state == LinkState.online);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(seen, old ? [('Bearer abc', null), (null, 'abc')] : [('Bearer abc', null)]);
      expect(rejected, 0);
      // Отказ прежнего сервера на заголовок не виден: ни обрыва, ни второго «подключился»
      expect(states, [LinkState.connecting, LinkState.online]);
      expect(opened, 1);
      socket.close();
      await http.close(force: true);
    }
  });
}
