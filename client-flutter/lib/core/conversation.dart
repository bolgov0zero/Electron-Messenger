// Открытая переписка: история с догрузкой в обе стороны, живые изменения и отметки «прочитано».
// Поведение — openChat(), renderMessages() и sendRead() из client/src/app.js.
import 'package:flutter/foundation.dart';

import 'account_session.dart';
import 'flag.dart';
import 'outbox.dart';

/// Сообщения одного автора не дальше минуты друг от друга идут одной серией (GROUP_WINDOW_SEC).
const groupWindowSeconds = 60;

typedef Reaction = ({String emoji, int count, Set<int> users});

/// Пометка записи о звонке (server/src/callnote.js): result — ok, cancelled, declined или missed.
typedef CallInfo = ({bool video, bool group, String result, int duration});

/// Место в ленте: первое видимое сообщение и насколько его верх ниже верха ленты.
typedef FeedPlace = ({int id, double offset});

class Message {
  const Message(this.json);

  final Map<String, dynamic> json;

  int get id => (json['id'] as num).toInt();
  int get chatId => (json['chat_id'] as num?)?.toInt() ?? 0;
  int? get senderId => (json['sender_id'] as num?)?.toInt();
  String get senderName => json['sender_name'] as String? ?? 'Удалённый аккаунт';
  String? get senderTag => json['sender_tag'] as String?;
  int get sentAt => (json['sent_at'] as num?)?.toInt() ?? 0;
  String get text => json['text'] as String? ?? '';
  bool get deleted => flag(json['deleted']);
  bool get edited => !deleted && json['edited_at'] != null;
  /// Сервер собеседника не принял: причина отказа. Сообщение остаётся, его можно отправить снова или удалить.
  String? get undelivered => deleted ? null : json['undelivered'] as String?;
  bool get system => json['sender_username'] == '__system__' && !deleted;
  String? get systemKind => json['system_kind'] as String?;

  /// Это запись о звонке: рисуется блоком, а не пузырём. null — обычное сообщение.
  CallInfo? get call {
    final c = json['call'];
    if (deleted || c is! Map) return null;
    return (video: flag(c['video']), group: flag(c['group']), result: '${c['result']}', duration: (c['duration'] as num?)?.toInt() ?? 0);
  }
  int? get replyTo => (json['reply_to_id'] as num?)?.toInt();
  String? get clientId => json['client_id'] as String?;
  Map<String, dynamic>? get status => json['status'] as Map<String, dynamic>?;
  Map<String, dynamic>? get attachment => json['attachment'] as Map<String, dynamic>?;
  /// От кого переслано: {user_id, name, text, attachment, is_bot}.
  Map<String, dynamic>? get forward => deleted ? null : json['forward_data'] as Map<String, dynamic>?;

  /// Карточка ссылки: {url, title, site, image}.
  Map<String, dynamic>? get linkPreview => deleted || flag(json['sender_is_bot']) ? null : json['link_preview'] as Map<String, dynamic>?;

  /// Сколько раз сообщение переслали.
  int get forwardCount => deleted ? 0 : (json['forward_count'] as num?)?.toInt() ?? 0;

  List<Reaction> get reactions => deleted
      ? const []
      : [
          for (final r in (json['reactions'] as List? ?? const []).cast<Map<String, dynamic>>())
            (
              emoji: r['reaction'] as String,
              count: (r['count'] as num).toInt(),
              users: {for (final id in '${r['user_ids'] ?? ''}'.split(',')) int.tryParse(id) ?? 0},
            )
        ];

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(sentAt * 1000);

  Message merge(Map<String, dynamic> changes) => Message({...json, ...changes});

  bool sameDay(Message other) {
    final a = time, b = other.time;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Продолжает ли серию предыдущего сообщения.
  bool follows(Message? previous) =>
      previous != null && !system && !previous.system && call == null && previous.call == null && previous.senderId == senderId && sameDay(previous) && (sentAt - previous.sentAt).abs() < groupWindowSeconds;
}

class Conversation extends ChangeNotifier {
  Conversation(this.account, this.chatId, {this.restore}) {
    account.outbox.addListener(_changed);
    account.secrets.addListener(_secretsChanged);
  }

  final AccountSession account;
  final int chatId;

  /// Вернулись туда, откуда ушли: история берётся вокруг этого места; лента сбрасывает, когда встала.
  FeedPlace? restore;

  static const _page = 50;

  /// Загруженные сообщения как они пришли с сервера; в секретном чате текст в них зашифрован.
  List<Message> _loaded = [];
  List<Message>? _shown;
  List<Message> get _raw => _loaded;
  set _raw(List<Message> value) {
    _loaded = value;
    _shown = null;
  }

  /// Сообщения для показа: в секретном чате — расшифрованные.
  List<Message> get messages => secret ? _shown ??= [for (final m in _raw) shown(m)] : _raw;
  bool loading = true;
  bool hasMore = false;
  bool hasMoreAfter = false;
  int? firstUnreadId;

  /// Сообщение из уведомления: непрочитанное начинается не позже него.
  int? unreadHint;
  String? error;

  /// Закреплённые сообщения чата, свежие первыми.
  List<Map<String, dynamic>> _pins = [];

  /// Закреплённые. Сервер отдаёт текст секретного чата шифротекстом без вектора, поэтому
  /// показывается расшифрованное из уже загруженных сообщений, а не то, что пришло.
  List<Map<String, dynamic>> get pins => !secret
      ? _pins
      : [
          for (final p in _pins)
            () {
              final known = account.secrets.byId((p['message_id'] as num).toInt());
              final file = known?.file;
              return <String, dynamic>{
                ...p,
                'text': known?.text ?? 'Зашифровано',
                'attachment': file == null ? null : {'name': file['n'], 'mime': file['m']},
              };
            }(),
        ];

  // Что сейчас делает поле ввода: отвечает, правит или пересылает
  Message? replyTo;
  String? replyQuote;
  Message? editing;
  Map<String, dynamic>? forward;

  void setReply(Message message, {String? quote}) {
    replyTo = message;
    replyQuote = quote;
    editing = null;
    _changed();
  }

  void setEditing(Message message) {
    editing = message;
    replyTo = null;
    forward = null;
    _changed();
  }

  void setForward(Map<String, dynamic> data) {
    forward = data;
    editing = null;
    _changed();
  }

  void cancelReply() {
    replyTo = null;
    replyQuote = null;
    _changed();
  }

  void cancelEditing() {
    editing = null;
    _changed();
  }

  void cancelForward() {
    forward = null;
    _changed();
  }

  /// Куда лента должна перейти и подсветить; [jumpSerial] растёт с каждым запросом.
  int? jumpId;
  var jumpSerial = 0;

  /// Перейти к сообщению: если его нет в загруженном, берётся окно истории вокруг него.
  Future<void> jumpToMessage(int id) async {
    if (!messages.any((m) => m.id == id)) {
      final window = ++_window;
      final page = await _fetch('&around=$id');
      if (_disposed || window != _window) return;
      // Начальную загрузку этот переход отменил: «грузится» снимаем и при неудаче
      final waiting = loading;
      loading = false;
      if (page == null) {
        if (waiting) _changed();
        return;
      }
      _raw = page;
    }
    // Удалённое или скрытое: встаём на ближайшее после него
    final target = messages.where((m) => m.id >= id).firstOrNull ?? messages.lastOrNull;
    if (target == null) return;
    if (target.id != id) account.notice('Сообщение недоступно');
    jumpId = target.id;
    jumpSerial++;
    _changed();
  }

  /// Вернуться к последним сообщениям, если лента ушла в глубь истории.
  Future<void> loadLatest() async {
    final window = ++_window;
    loading = true;
    _raw = [];
    _changed();
    final page = await _fetch('');
    if (_disposed || window != _window) return;
    loading = false;
    if (page != null) _raw = page;
    firstUnreadId = null;
    _changed();
  }

  var _loadingOlder = false, _loadingNewer = false;
  /// Растёт, когда показанный кусок истории заменён или урезан: ответ на запрос, отправленный раньше, уже не о нём.
  var _window = 0;
  /// Идёт начальная загрузка, и пришло ли за это время изменение.
  var _loadingPage = false, _missed = false;
  var _readSent = 0;
  var _disposed = false;

  /// Отправляемые и неотправленные сообщения этого чата — в конце переписки.
  List<Pending> get pending => hasMoreAfter ? const [] : account.outbox.forChat(chatId);

  Future<List<Message>?> _fetch(String query) async {
    final window = _window;
    final r = await account.request('GET', '/messages/chat/$chatId?limit=$_page$query');
    if (_disposed || window != _window) return null;
    if (!r.ok) {
      error = r.error ?? 'Нет соединения с сервером';
      return null;
    }
    error = null;
    if (r.map['pins'] is List) _pins = (r.map['pins'] as List).cast<Map<String, dynamic>>();
    if (query.contains('before=')) {
      hasMore = flag(r.map['hasMore']);
    } else if (query.contains('after=')) {
      hasMoreAfter = flag(r.map['hasMoreAfter']);
    } else {
      hasMore = flag(r.map['hasMore']);
      hasMoreAfter = flag(r.map['hasMoreAfter']);
      firstUnreadId = (r.map['first_unread_id'] as num?)?.toInt();
      final hint = unreadHint;
      if (hint != null && (firstUnreadId == null || firstUnreadId! > hint) && (r.map['messages'] as List).any((m) => (m['id'] as num).toInt() == hint)) {
        firstUnreadId = hint;
      }
    }
    return [for (final m in (r.map['messages'] as List).cast<Map<String, dynamic>>()) Message(m)];
  }

  /// Показан сохранённый хвост, а не ответ сервера.
  var stale = false;

  /// Показать сохранённые сообщения, пока грузится настоящая история (чат без непрочитанного).
  void showTail() {
    final s = account.session;
    if (s == null) return;
    final saved = account.cache.tail(chatId, server: s.server, userId: s.userId);
    if (saved == null || saved.isEmpty) return;
    _raw = [for (final m in saved) Message(m)];
    loading = false;
    stale = true;
    _changed();
  }

  void _saveTail() {
    final s = account.session;
    if (s == null || hasMoreAfter || stale || secret) return;
    account.cache.saveTail(chatId, [for (final m in _raw.skip(_raw.length > 40 ? _raw.length - 40 : 0)) m.json], server: s.server, userId: s.userId);
  }

  bool get secret => account.findChat(chatId)?.secret ?? false;

  /// Первая загрузка: на оставленном месте, иначе на первом непрочитанном, если оно есть.
  Future<void> load() async {
    final place = restore;
    final window = _window;
    _loadingPage = true;
    _missed = false;
    final page = await _fetch(place == null ? '&anchor=unread' : '&around=${place.id}');
    _loadingPage = false;
    if (_disposed || window != _window) return;
    loading = false;
    if (page != null) {
      // Сообщения, пришедшие по сокету, пока грузилась страница, не теряются
      final live = stale ? const <Message>[] : _raw.where((m) => page.isEmpty || m.id > page.last.id).toList();
      stale = false;
      _raw = [...page, if (!hasMoreAfter) ...live];
      _saveTail();
    }
    _changed();
    // Пока страница шла, что-то поменялось (прочитали, исправили, удалили): в ней это могло ещё не отразиться
    if (_missed && page != null && _raw.isNotEmpty) await _resync();
  }

  /// «Повторить» после неудачной загрузки.
  Future<void> retry() {
    error = null;
    loading = true;
    _changed();
    return load();
  }

  /// Лента выросла сверх меры — оставить [from]…[to]; выпавшее догрузится при прокрутке.
  void trim(int from, int to) {
    if (from <= 0 && to >= _raw.length) return;
    if (from > 0) hasMore = true;
    if (to < _raw.length) hasMoreAfter = true;
    _window++;
    _raw = _raw.sublist(from < 0 ? 0 : from, to > _raw.length ? _raw.length : to);
    _changed();
  }

  Future<void> loadOlder() async {
    if (_loadingOlder || !hasMore || _raw.isEmpty) return;
    _loadingOlder = true;
    final page = await _fetch('&before=${_raw.first.id}');
    _loadingOlder = false;
    if (page == null) return;
    _raw = [...page.where((m) => m.id < _raw.first.id), ..._raw];
    _changed();
  }

  Future<void> loadNewer() async {
    if (_loadingNewer || !hasMoreAfter || _raw.isEmpty) return;
    _loadingNewer = true;
    final page = await _fetch('&after=${_raw.last.id}');
    _loadingNewer = false;
    if (page == null) return;
    _raw = [..._raw, ...page.where((m) => m.id > _raw.last.id)];
    _changed();
  }

  /// После переподключения: привести показанное к тому, что на сервере, и дочитать пришедшее без нас.
  Future<void> catchUp() async {
    if (loading) return;
    // Лента из сохранённого хвоста или не загрузилась — загружаем заново
    if (stale || _raw.isEmpty) return load();
    final window = _window;
    await _resync();
    if (_disposed || window != _window || hasMoreAfter || _raw.isEmpty) return;
    final r = await account.request('GET', '/messages/chat/$chatId?limit=200&after=${_raw.last.id}');
    if (_disposed || window != _window || !r.ok) return;
    final fresh = [for (final m in (r.map['messages'] as List).cast<Map<String, dynamic>>()) Message(m)];
    _raw = [..._raw, ...fresh.where((m) => m.id > _raw.last.id)];
    hasMoreAfter = flag(r.map['hasMoreAfter']);
    _changed();
  }

  // Правки, удаления, реакции и отметки, прошедшие мимо, пока связи не было (resyncOpenChat)
  Future<void> _resync() async {
    final first = _raw.first.id, last = _raw.last.id;
    var after = first - 1;
    final window = _window;
    for (var page = 0; page < 3; page++) {
      final r = await account.request('GET', '/messages/chat/$chatId?limit=200&after=$after');
      if (_disposed || window != _window || !r.ok) return;
      if (r.map['pins'] is List) _pins = (r.map['pins'] as List).cast<Map<String, dynamic>>();
      final fresh = [for (final m in (r.map['messages'] as List? ?? const []).cast<Map<String, dynamic>>()) Message(m)];
      if (fresh.isEmpty) return;
      final byId = {for (final m in fresh) m.id: m};
      _raw = [for (final m in _raw) byId[m.id] ?? m];
      _changed();
      after = fresh.last.id;
      if (after >= last || !flag(r.map['hasMoreAfter'])) return;
    }
  }

  static const _changes = {'message_edited', 'message_deleted', 'forward_count', 'reaction_update', 'pins_updated', 'status_update', 'status_range', 'user_updated'};

  void apply(Map<String, dynamic> event) {
    if (_loadingPage && _changes.contains(event['type'])) _missed = true;
    switch (event['type']) {
      case 'message':
        final m = Message(event['message'] as Map<String, dynamic>);
        // Ответил сам — значит, прочитал: плашка «Непрочитанные» больше не нужна
        if (m.chatId == chatId && m.senderId == account.userId) firstUnreadId = null;
        if (m.chatId != chatId || hasMoreAfter) return;
        final i = _raw.indexWhere((x) => x.id == m.id);
        _raw = i < 0 ? [..._raw, m] : ([..._raw]..[i] = m);
      case 'message_edited':
        final m = Message(event['message'] as Map<String, dynamic>);
        if (m.chatId != chatId) return;
        // Вместе с сообщением меняется и цитата в ответах на него (выбранный фрагмент остаётся как был)
        _raw = [
          for (final x in _raw)
            x.id == m.id ? x.merge(m.json) : (x.replyTo == m.id ? x.merge({'reply_text': m.text}) : x)
        ];
      case 'message_deleted':
        final id = (event['message_id'] as num?)?.toInt();
        _raw = [
          for (final x in _raw)
            x.id == id ? x.merge({'deleted': 1, 'text': '', 'attachment': null}) : (id != null && x.replyTo == id ? x.merge({'reply_deleted': 1}) : x)
        ];
      // Переименовали человека или сменили тег: подписи в открытой переписке
      case 'user_updated':
        final user = (event['user_id'] as num?)?.toInt(), name = event['display_name'] as String?;
        if (user == null) return;
        _raw = [
          for (final x in _raw)
            x.senderId != user && (x.json['reply_sender_id'] as num?)?.toInt() != user
                ? x
                : x.merge({
                    if (x.senderId == user && name != null) 'sender_name': name,
                    if (x.senderId == user && event.containsKey('tag')) 'sender_tag': event['tag'],
                    if ((x.json['reply_sender_id'] as num?)?.toInt() == user && name != null) 'reply_sender_name': name,
                  })
        ];
      // Администратор стёр историю чата
      case 'chat_cleared':
        if ((event['chat_id'] as num?)?.toInt() != chatId) return;
        _window++;
        _raw = [];
        _pins = [];
        loading = stale = hasMore = hasMoreAfter = false;
        firstUnreadId = null;
        restore = null;
        replyTo = null;
        replyQuote = null;
        editing = null;
      case 'forward_count':
        final id = (event['message_id'] as num?)?.toInt();
        _raw = [for (final x in _raw) x.id == id ? x.merge({'forward_count': event['count']}) : x];
      case 'reaction_update':
        final id = (event['message_id'] as num?)?.toInt();
        _raw = [for (final x in _raw) x.id == id ? x.merge({'reactions': event['counts']}) : x];
      case 'pins_updated':
        if ((event['chat_id'] as num?)?.toInt() != chatId) return;
        _pins = (event['pins'] as List? ?? const []).cast<Map<String, dynamic>>();
      case 'status_update':
        final m = event['message'] as Map<String, dynamic>;
        final id = (m['id'] as num?)?.toInt();
        if (m['status'] == null) return;
        _raw = [for (final x in _raw) x.id == id ? x.merge({'status': m['status']}) : x];
      case 'status_range':
        if ((event['chat_id'] as num?)?.toInt() != chatId) return;
        _applyRange(event);
      default:
        return;
    }
    _saveTail();
    _changed();
  }

  // Один читатель отметил диапазон своих сообщений: счётчики растут на единицу, но не больше числа получателей
  final _applied = <String>{};

  void _applyRange(Map<String, dynamic> e) {
    final from = (e['min_id'] as num).toInt(), to = (e['max_id'] as num).toInt();
    final kind = e['kind'], reader = e['reader_id'];
    _raw = [
      for (final m in _raw)
        if (m.id >= from && m.id <= to && m.senderId == account.userId && m.status != null && _applied.add('$kind:$reader:${m.id}'))
          m.merge({'status': bumpedStatus(m.status!, kind == 'read')})
        else
          m,
    ];
  }

  /// Один читатель или получатель отметил сообщение: счётчики растут, но не больше числа получателей.
  static Map<String, dynamic> bumpedStatus(Map<String, dynamic> status, bool read) {
    int n(String k) => (status[k] as num?)?.toInt() ?? 0;
    final total = n('total');
    final readCount = read ? (n('read') + 1).clamp(0, total) : n('read');
    final delivered = read ? (n('delivered') < readCount ? readCount : n('delivered')) : (n('delivered') + 1).clamp(0, total);
    return {...status, 'read': readCount, 'delivered': delivered};
  }

  /// Человек вернулся в окно: пришедшее без него уже нарисовано, и лента сама не перерисуется — отмечаем заново.
  void looked() => _changed();

  /// Ушёл из окна, прочитав: вернувшись, плашку «Непрочитанные» уже не увидит.
  void left() {
    final first = firstUnreadId;
    if (first == null || _readSent < first) return;
    firstUnreadId = null;
    _changed();
  }

  /// «Прочитано до сообщения [id]»: уходит по мере показа, пока человек смотрит в окно.
  void markRead(int id) {
    if (!account.viewing || id <= _readSent) return;
    if (account.send({'type': 'read', 'chat_id': chatId, 'up_to': id})) {
      _readSent = id;
      account.clearUnread(chatId);
    }
  }

  void _secretsChanged() {
    if (!secret) return;
    _shown = null;
    _changed();
  }

  /// Сообщение, каким его видит лента. В секретном чате: расшифрованный текст и файл, а пока ключа нет —
  /// пустое, с пометкой `sc_locked` (длина шифротекста, по ней рисуются серые полоски).
  Message shown(Message m) {
    if (!secret || m.deleted || m.system) return m;
    final secrets = account.secrets;
    final payload = secrets.peek(chatId, cipher: m.text, iv: m.json['iv'] as String?, id: m.id);
    final a = m.attachment, file = payload?.file;
    return Message({
      ...m.json,
      'text': payload?.text ?? '',
      if (payload == null) 'sc_locked': m.text.length,
      'link_preview': null,
      if (a != null)
        'attachment': {
          'url': a['url'],
          'enc': 1,
          'chat': chatId,
          'fiv': a['fiv'],
          'expired': a['expired'],
          'size': file?['s'] ?? a['size'],
          if (file != null) ...{'name': file['n'], 'mime': file['m']},
        },
      if (m.replyTo != null && !flag(m.json['reply_deleted'])) ...{
        'reply_text': secrets.byId(m.replyTo!)?.text ?? 'Зашифровано',
        'reply_quote': null,
        'reply_attachment': null,
      },
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    account.outbox.removeListener(_changed);
    account.secrets.removeListener(_secretsChanged);
    super.dispose();
  }
}
