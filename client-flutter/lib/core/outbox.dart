// Очередь отправки, как в нынешнем клиенте (_outbox): сообщение живёт здесь, пока сервер не вернул его с тем же
// client_id. Очередь переживает перезапуск; после восстановления связи отправляется снова — сервер не задвоит.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Длиннее сервер молча обрезает (ws.js); считается в единицах UTF-16, как там.
const maxMessageLength = 4096;

enum SendState { sending, failed }

class Pending {
  Pending({required this.clientId, required this.chatId, required this.text, required this.createdAt, this.state = SendState.sending, this.extra = const {}, this.view = const {}});

  /// Что уходит на сервер вместе с текстом (ответ, пересылка) и что показывать, пока сообщение в пути.
  final Map<String, dynamic> extra, view;

  final String clientId;
  final int chatId;
  final String text;
  final int createdAt; // секунды
  SendState state;
  Timer? _timeout;

  Map<String, dynamic> get payload => {'type': 'message', 'chat_id': chatId, 'text': text, 'client_id': clientId, ...extra};

  Map<String, dynamic> toJson() => {'cid': clientId, 'chat': chatId, 'text': text, 'at': createdAt, if (extra.isNotEmpty) 'extra': extra, if (view.isNotEmpty) 'view': view};
}

class Outbox extends ChangeNotifier {
  Outbox({required this.send, this.file, this.failAfter = const Duration(seconds: 20)});

  /// Отправить в сокет; false — связи нет.
  final bool Function(Map<String, dynamic> payload) send;
  File? file;
  final Duration failAfter;

  final _items = <Pending>[];
  final _random = Random();

  List<Pending> forChat(int chatId) => [for (final p in _items) if (p.chatId == chatId) p];
  bool get isEmpty => _items.isEmpty;

  /// Недоставленное прошлого запуска: показывается как неотправленное, уйдёт после подключения.
  void restore(File from) {
    file = from;
    _items.clear();
    try {
      for (final x in (jsonDecode(from.readAsStringSync()) as List).cast<Map<String, dynamic>>()) {
        _items.add(Pending(
            clientId: x['cid'] as String,
            chatId: x['chat'] as int,
            text: x['text'] as String,
            createdAt: x['at'] as int,
            state: SendState.failed,
            extra: (x['extra'] as Map?)?.cast<String, dynamic>() ?? const {},
            view: (x['view'] as Map?)?.cast<String, dynamic>() ?? const {}));
      }
    } catch (_) {
      // очереди нет или файл испорчен
    }
    notifyListeners();
  }

  void add(int chatId, String text, {Map<String, dynamic> extra = const {}, Map<String, dynamic> view = const {}}) {
    final id = 'c${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';
    final item = Pending(clientId: id, chatId: chatId, text: text, createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000, extra: extra, view: view);
    _items.add(item);
    _save();
    _flush(item);
  }

  void _flush(Pending item) {
    item._timeout?.cancel();
    if (send(item.payload)) {
      item.state = SendState.sending;
      item._timeout = Timer(failAfter, () {
        item.state = SendState.failed;
        notifyListeners();
      });
    } else {
      item.state = SendState.failed;
    }
    notifyListeners();
  }

  Pending? byId(String clientId) => _items.where((p) => p.clientId == clientId).firstOrNull;

  void retry(String clientId) {
    for (final p in _items) {
      if (p.clientId == clientId) _flush(p);
    }
  }

  /// Связь восстановилась: отправляем всё по порядку.
  void retryAll() {
    for (final p in [..._items]) {
      _flush(p);
    }
  }

  /// Сервер принял сообщение (или человек удалил неотправленное).
  void remove(String clientId) {
    final before = _items.length;
    _items.removeWhere((p) {
      if (p.clientId != clientId) return false;
      p._timeout?.cancel();
      return true;
    });
    if (_items.length == before) return;
    _save();
    notifyListeners();
  }

  /// Сервер отклонил отправку в чат (только чтение, блокировка): уже отправленные в сокет не уйдут никогда.
  void reject(int chatId) {
    for (final p in forChat(chatId)) {
      if (p.state == SendState.sending) remove(p.clientId);
    }
  }

  void clear() {
    for (final p in _items) {
      p._timeout?.cancel();
    }
    _items.clear();
    try {
      file?.deleteSync();
    } on FileSystemException {
      // файла могло не быть
    }
    notifyListeners();
  }

  void _save() {
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(jsonEncode([for (final p in _items) p.toJson()]), flush: true);
    } on FileSystemException {
      // очередь в памяти продолжает работать
    }
  }
}
