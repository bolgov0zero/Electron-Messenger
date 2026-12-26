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
    try {
      final json = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      // Кэш другого входа не показывается
      if (json['server'] != server || json['user'] != userId) return const [];
      return [for (final c in (json['chats'] as List).cast<Map<String, dynamic>>()) Chat(c)];
    } catch (_) {
      return const [];
    }
  }

  void save(List<Chat> chats, {required String server, required int userId}) {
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

  void clear() {
    if (_file.existsSync()) _file.deleteSync();
  }
}
