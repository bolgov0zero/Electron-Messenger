/// Вход в том же виде, в каком его хранит нынешний клиент (session.bin): так проще перенести при переходе.
class Session {
  const Session({required this.server, required this.token, required this.user, this.settings});

  final String server;
  final String token;
  final Map<String, dynamic> user;
  final Object? settings;

  int get userId => (user['id'] as num).toInt();
  String get username => user['username'] as String? ?? '';
  String get displayName => user['display_name'] as String? ?? username;
  bool get mustChangePassword => user['must_change_password'] == true;

  Session copyWith({String? token, Map<String, dynamic>? user}) =>
      Session(server: server, token: token ?? this.token, user: user ?? this.user, settings: settings);

  Map<String, dynamic> toJson() => {'server': server, 'token': token, 'user': user, 'settings': settings};

  static Session? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final server = json['server'], token = json['token'], user = json['user'];
    if (server is! String || token is! String || user is! Map<String, dynamic> || user['id'] is! num) return null;
    return Session(server: server, token: token, user: user, settings: json['settings']);
  }
}

/// Чат из GET /chats. Поля сервера сохраняются как есть: следующие этапы возьмут из них больше, чем нужно сейчас.
class Chat {
  const Chat(this.json);

  final Map<String, dynamic> json;

  int get id => (json['id'] as num).toInt();
  String get type => json['type'] as String? ?? 'direct';
  bool get secret => json['is_secret'] == 1 || json['is_secret'] == true;
  int get unread => (json['unread'] as num?)?.toInt() ?? 0;
  /// Сколько непрочитанных сообщений упоминают меня.
  int get unreadMentions => (json['unread_mentions'] as num?)?.toInt() ?? 0;
  Map<String, dynamic>? get lastMessage => json['last_message'] as Map<String, dynamic>?;
  int get lastSentAt => (lastMessage?['sent_at'] as num?)?.toInt() ?? 0;

  /// Как chatName() в app.js: у группы и комнаты своё имя, у личного чата — имя собеседника.
  String title(int myId) {
    if (parentId != null) return json['name'] as String? ?? 'Тема';
    if (type == 'group') return json['name'] as String? ?? 'Группа';
    if (type == 'room') return json['name'] as String? ?? 'Комната';
    for (final m in (json['members'] as List?)?.cast<Map<String, dynamic>>() ?? const <Map<String, dynamic>>[]) {
      if ((m['id'] as num?)?.toInt() != myId) return m['display_name'] as String? ?? 'Чат';
    }
    return 'Чат';
  }

  bool get pinned => _flag(json['pinned']);
  static bool _flag(Object? v) => v != null && v != 0 && v != false;

  /// Комната с темами: по клику открывается список тем, а не переписка.
  bool get hasTopics => _flag(json['has_topics']);
  /// Тема — переписка внутри комнаты [parentId].
  int? get parentId => (json['parent_id'] as num?)?.toInt();
  bool get muted => _flag(json['muted']);
  /// Когда кончится «без звука»; null — навсегда или не выключен.
  int? get mutedUntil => (json['muted_until'] as num?)?.toInt();
  int? get createdBy => (json['created_by'] as num?)?.toInt();
  /// Группа другого сервера: управляет ей он.
  bool get mirror => _flag(json['fed_mirror']);

  Chat copy(Map<String, dynamic> changes) => Chat({...json, ...changes});

  /// Писать может только вебхук; реакции доступны.
  bool get readOnly => _flag(json['read_only']);
  /// Ограничение сообщений без ответа (люди из разных пространств).
  ({int used, int max})? get dmLimit {
    final l = json['dm_limit'];
    return l is Map ? (used: (l['used'] as num).toInt(), max: (l['max'] as num).toInt()) : null;
  }
  /// Приглашение в группу другого сервера, ещё не принятое.
  Map<String, dynamic>? get invite => json['invite'] is Map ? json['invite'] as Map<String, dynamic> : null;
  bool get invited => _flag(json['invite']);
  /// Связь с сервером группы-зеркала есть (для своих групп — всегда).
  bool get serverOnline => json['fed_online'] != false && json['fed_online'] != 0;
  List<Map<String, dynamic>> get members => (json['members'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

  /// Собеседник личного чата.
  Map<String, dynamic>? peer(int myId) {
    if (type != 'direct') return null;
    for (final m in members) {
      if ((m['id'] as num?)?.toInt() != myId) return m;
    }
    return null;
  }

  /// Служебный чат с системой: у него нет присутствия.
  bool get system => json['system_kind'] != null && json['system_kind'] != '';

  Chat withLast(Map<String, dynamic> message, {required bool countUnread, bool mentionsMe = false}) => Chat({
        ...json,
        'last_message': message,
        'unread': countUnread ? unread + 1 : unread,
        if (countUnread && mentionsMe) 'unread_mentions': unreadMentions + 1,
      });
}

/// Что сделать со списком чатов по пришедшему сообщению. Возвращает null, если чата в списке нет и список надо перечитать.
List<Chat>? applyMessage(List<Chat> chats, Map<String, dynamic> message, int myId) {
  // Сообщение в теме комнаты относится к строке самой комнаты
  final id = ((message['parent_id'] ?? message['chat_id']) as num?)?.toInt();
  final i = chats.indexWhere((c) => c.id == id);
  if (i < 0) return null;
  final mine = (message['sender_id'] as num?)?.toInt() == myId;
  final mentions = message['mentions'];
  final updated = chats[i].withLast(message, countUnread: !mine, mentionsMe: mentions is List && mentions.any((m) => (m as num?)?.toInt() == myId));
  return [updated, ...chats.take(i), ...chats.skip(i + 1)];
}
