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
  Pending({required this.clientId, required this.chatId, required this.text, required this.createdAt, this.state = SendState.sending, this.extra = const {}, this.view = const {}, this.rejected = false});

  /// Что уходит на сервер вместе с текстом (ответ, пересылка) и что показывать, пока сообщение в пути.
  final Map<String, dynamic> extra, view;

  final String clientId;
  final int chatId;
  final String text;
  final int createdAt; // секунды
  SendState state;
  /// Сервер отказался принять: само после переподключения не уходит, только по «Повторить».
  bool rejected;
  /// Ждёт общего повтора по просьбе сервера.
  bool _held = false;
  Timer? _timeout;

  Map<String, dynamic> get payload => {'type': 'message', 'chat_id': chatId, 'text': text, 'client_id': clientId, ...extra};

  Map<String, dynamic> toJson() => {'cid': clientId, 'chat': chatId, 'text': text, 'at': createdAt, if (extra.isNotEmpty) 'extra': extra, if (view.isNotEmpty) 'view': view, if (rejected) 'rejected': true};
}

class Outbox extends ChangeNotifier {
  Outbox({required this.send, this.file, this.failAfter = const Duration(seconds: 20)});

  /// Отправить в сокет; false — связи нет.
  final bool Function(Map<String, dynamic> payload) send;
  File? file;
  final Duration failAfter;

  final _items = <Pending>[];
  final _random = Random();
  Timer? _resume;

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
            rejected: x['rejected'] == true,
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
    item._held = false;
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
      if (p.clientId != clientId) continue;
      p.rejected = false;
      _flush(p);
    }
    _save();
  }

  /// Связь восстановилась: отправляем всё по порядку.
  void retryAll() {
    for (final p in [..._items]) {
      if (!p.rejected) _flush(p);
    }
  }

  /// Сервер просит подождать (отправлено слишком много подряд): уйдёт само через [wait].
  /// Задержанные уходят разом и по порядку: по своим таймерам они обгоняли бы друг друга.
  void postpone(String clientId, Duration wait) {
    final item = byId(clientId);
    if (item == null || item.state != SendState.sending) return;
    item._timeout?.cancel();
    item._held = true;
    _resume?.cancel();
    _resume = Timer(wait, () {
      for (final p in [..._items]) {
        if (p._held) _flush(p);
      }
    });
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

  /// Сервер отклонил отправку (только чтение, блокировка, нет связи с группой): сообщение остаётся
  /// неотправленным, набранное не пропадает. Без [clientId] (старый сервер) — всё, что ушло в этот чат.
  void reject(int chatId, [String? clientId]) {
    var changed = false;
    for (final p in forChat(chatId)) {
      if (p.state != SendState.sending || (clientId != null && p.clientId != clientId)) continue;
      p._timeout?.cancel();
      p.state = SendState.failed;
      p.rejected = changed = true;
    }
    if (!changed) return;
    _save();
    notifyListeners();
  }

  void clear() {
    _resume?.cancel();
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
