import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Список чатов для запуска без связи (в нынешнем клиенте — cache_…chats в localStorage).
/// Секретные чаты и темы в кэш не попадают. База сообщений — этап 2.
class ChatCache {
  ChatCache(this.dir);

  final Directory dir;

  File get _file => File('${dir.path}${Platform.pathSeparator}chats.json');

  List<Chat> load({required String server, required int userId}) {
    _writeList();
    try {
      final json = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      // Кэш другого входа не показывается
      if (json['server'] != server || json['user'] != userId) return const [];
      return [for (final c in (json['chats'] as List).cast<Map<String, dynamic>>()) Chat(c)];
    } catch (_) {
      return const [];
    }
  }

  Timer? _listWrite;
  ({List<Chat> chats, String server, int userId})? _list;

  /// Список меняется на каждое сообщение и прочтение — на диск не чаще раза в секунду: запись ждёт сброса на носитель
  /// и идёт в потоке окна.
  void save(List<Chat> chats, {required String server, required int userId}) {
    _list = (chats: chats, server: server, userId: userId);
    _listWrite ??= Timer(const Duration(seconds: 1), _writeList);
  }

  void _writeList() {
    _listWrite?.cancel();
    _listWrite = null;
    final pending = _list;
    if (pending == null) return;
    _list = null;
    final (:chats, :server, :userId) = pending;
    try {
      dir.createSync(recursive: true);
      final temp = File('${_file.path}.tmp');
      temp.writeAsStringSync(jsonEncode({
        'server': server,
        'user': userId,
        'chats': [for (final c in chats) if (!c.secret && c.json['parent_id'] == null) c.json],
      }), flush: true);
      temp.renameSync(_file.path);
    } on FileSystemException {
      // кэш не обязателен
    }
  }

  // ── Хвосты переписок: последние 40 сообщений 12 последних чатов (tailSave в app.js) ──
  File get _tails => File('${dir.path}${Platform.pathSeparator}tails.json');
  Map<String, dynamic>? _tailMemory;
  Timer? _tailWrite;

  Map<String, dynamic> _readTails(String server, int userId) {
    var all = _tailMemory;
    if (all == null) {
      try {
        all = jsonDecode(_tails.readAsStringSync()) as Map<String, dynamic>;
      } catch (_) {
        all = null;
      }
    }
    // Кэш другого входа не показывается
    if (all == null || all['server'] != server || all['user'] != userId) all = {'server': server, 'user': userId, 'chats': <String, dynamic>{}};
    return _tailMemory = all;
  }

  List<Map<String, dynamic>>? tail(int chatId, {required String server, required int userId}) {
    final entry = (_readTails(server, userId)['chats'] as Map<String, dynamic>)['$chatId'];
    return entry is Map ? (entry['m'] as List).cast<Map<String, dynamic>>() : null;
  }

  void saveTail(int chatId, List<Map<String, dynamic>> messages, {required String server, required int userId}) {
    if (messages.isEmpty) return;
    final chats = _readTails(server, userId)['chats'] as Map<String, dynamic>;
    chats['$chatId'] = {'t': DateTime.now().microsecondsSinceEpoch, 'm': messages.length > 40 ? messages.sublist(messages.length - 40) : messages};
    final order = chats.keys.toList()..sort((a, b) => ((chats[b] as Map)['t'] as int).compareTo((chats[a] as Map)['t'] as int));
    for (final old in order.skip(12)) {
      chats.remove(old);
    }
    // Сообщения сыплются потоком — на диск не чаще раза в полторы секунды
    _tailWrite ??= Timer(const Duration(milliseconds: 1500), flush);
  }

  /// Новое сообщение чата, который сейчас не открыт: в сохранённый хвост (tailPush в app.js).
  void pushTail(int chatId, Map<String, dynamic> message, {required String server, required int userId}) {
    final kept = tail(chatId, server: server, userId: userId);
    if (kept == null || kept.any((m) => m['id'] == message['id'])) return;
    saveTail(chatId, [...kept, message], server: server, userId: userId);
  }

  /// Правка, удаление или новая отметка сообщения в сохранённом хвосте (tailPatch): иначе при открытии чата
  /// мелькало бы то, чего уже нет.
  void patchTail(int chatId, Object? id, Map<String, dynamic> changes, {required String server, required int userId}) {
    final kept = tail(chatId, server: server, userId: userId);
    if (kept == null || !kept.any((m) => m['id'] == id)) return;
    saveTail(chatId, [for (final m in kept) m['id'] == id ? {...m, ...changes} : m], server: server, userId: userId);
  }

  /// Забыть сохранённый хвост чата (историю стёрли).
  void dropTail(int chatId, {required String server, required int userId}) {
    if ((_readTails(server, userId)['chats'] as Map<String, dynamic>).remove('$chatId') != null) flush();
  }

  /// Записать отложенное сейчас.
  void flush() {
    _writeList();
    _tailWrite?.cancel();
    _tailWrite = null;
    final all = _tailMemory;
    if (all == null) return;
    try {
      dir.createSync(recursive: true);
      final temp = File('${_tails.path}.tmp')..writeAsStringSync(jsonEncode(all), flush: true);
      temp.renameSync(_tails.path);
    } on FileSystemException {
      // кэш не обязателен
    }
  }

  void clear() {
    _listWrite?.cancel();
    _listWrite = null;
    _list = null;
    _tailWrite?.cancel();
    _tailWrite = null;
    _tailMemory = null;
    if (_file.existsSync()) _file.deleteSync();
    if (_tails.existsSync()) _tails.deleteSync();
  }
}
