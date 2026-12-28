import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum LinkState { offline, connecting, online }

/// Соединение /ws с переподключением — поведение connectWS() в app.js: пауза 1, 2, 3… до 10 секунд,
/// свой ping раз в 20 секунд (без ответа соединение считается мёртвым), код 1008 — сессия недействительна.
class ChatSocket {
  ChatSocket({
    required this.url,
    this.token,
    required this.onEvent,
    required this.onRejected,
    this.onState,
    this.onOpen,
    this.pingEvery = const Duration(seconds: 20),
    this.retryStep = const Duration(seconds: 1),
  });

  /// Каждый раз заново: токен мог смениться.
  final Uri Function() url;
  final String Function()? token;
  /// Сервер прежней версии читает токен только из адреса: узнаём это по отказу на заголовок.
  var _inAddress = false;
  /// Токен отправлен заголовком, ответа сервера ещё не было: связь не считается установленной, и отказ прежнего
  /// сервера не выглядит обрывом.
  var _unconfirmed = false;
  final void Function(Map<String, dynamic> event) onEvent;
  final void Function() onRejected;
  final void Function(LinkState state)? onState;
  final void Function()? onOpen;
  /// Код, с которым закрылось последнее соединение; null — без кода (обрыв, нет ответа на ping).
  int? lastCode;
  final Duration pingEvery;
  final Duration retryStep;

  WebSocket? _socket;
  Timer? _ping, _retry;
  var _attempt = 0;
  var _pong = true;
  var _closed = true;
  var _generation = 0; // отличает нынешнее соединение от заменённых
  LinkState state = LinkState.offline;

  Duration get nextDelay => retryStep * _attempt.clamp(1, 10);

  void connect() {
    _closed = false;
    _open();
  }

  Future<void> _open() async {
    _retry?.cancel();
    _ping?.cancel();
    final generation = ++_generation;
    unawaited(_socket?.close());
    _socket = null;
    _set(LinkState.connecting);
    final WebSocket socket;
    var inHeader = false;
    try {
      var target = url();
      final key = token?.call();
      inHeader = key != null && !_inAddress;
      if (key != null && _inAddress) target = target.replace(queryParameters: {'token': key, ...target.queryParameters});
      socket = await WebSocket.connect(target.toString(), headers: key == null || _inAddress ? null : {'Authorization': 'Bearer $key'})
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      if (generation == _generation && !_closed) _later();
      return;
    }
    if (generation != _generation || _closed) {
      unawaited(socket.close());
      return;
    }
    _socket = socket;
    _pong = true;
    _unconfirmed = inHeader;
    socket.listen(
      (data) {
        if (generation != _generation || data is! String) return;
        final Object? event;
        try {
          event = jsonDecode(data);
        } on FormatException {
          return;
        }
        if (event is! Map<String, dynamic>) return;
        if (_unconfirmed) _confirm();
        if (event['type'] == 'pong') {
          _pong = true;
        } else {
          onEvent(event);
        }
      },
      onError: (_) {},
      onDone: () {
        if (generation == _generation && !_closed && _unconfirmed && socket.closeCode == WebSocketStatus.policyViolation && socket.closeReason == 'Unauthorized') {
          _inAddress = true;
          _open();
          return;
        }
        lastCode = socket.closeCode;
        _lost(generation, socket.closeCode);
      },
      cancelOnError: false,
    );
    _ping = Timer.periodic(pingEvery, (_) {
      if (!_pong) {
        // Зомби-соединение (сон, обрыв VPN): закрытие не дождётся ответа, переподключаемся сразу
        _lost(generation, null);
        return;
      }
      _pong = false;
      socket.add(jsonEncode({'type': 'ping'}));
    });
    // Ответ на этот ping и подтверждает, что заголовок принят
    if (_unconfirmed) {
      socket.add(jsonEncode({'type': 'ping'}));
    } else {
      _confirm();
    }
  }

  void _confirm() {
    _unconfirmed = false;
    _attempt = 0;
    _set(LinkState.online);
    onOpen?.call();
  }

  void _lost(int generation, int? code) {
    if (generation != _generation || _closed) return;
    _generation++;
    _ping?.cancel();
    unawaited(_socket?.close());
    _socket = null;
    if (code == WebSocketStatus.policyViolation) {
      close();
      onRejected();
      return;
    }
    _later();
  }

  void _later() {
    _set(LinkState.offline);
    _attempt++;
    _retry = Timer(nextDelay, _open);
  }

  bool send(Map<String, dynamic> message) {
    final socket = _socket;
    if (socket == null || _unconfirmed || socket.readyState != WebSocket.open) return false;
    socket.add(jsonEncode(message));
    return true;
  }

  /// Переподключиться сейчас, не дожидаясь паузы (вернулись из сна, окно получило фокус).
  void retryNow() {
    if (!_closed && state == LinkState.offline) _open();
  }

  void close() {
    _closed = true;
    _generation++;
    _ping?.cancel();
    _retry?.cancel();
    unawaited(_socket?.close());
    _socket = null;
    _set(LinkState.offline);
  }

  void _set(LinkState next) {
    if (state == next) return;
    state = next;
    onState?.call(next);
  }
}
