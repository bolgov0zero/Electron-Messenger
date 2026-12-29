import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'flag.dart';
import 'format.dart';
import 'models.dart';

// Звонки одной учётной записи — перенос client/src/calls.js: настройки с сервера, сигналы call_* по сокету,
// состояние идущего и входящего звонка. Сам разговор ведёт отдельное окно (lib/calls), сюда оно присылает состояние.

/// Окна звонка: их держит главный экземпляр приложения (lib/calls/host.dart).
abstract class CallSurface {
  /// Открыть окно разговора; false — оно уже занято другим звонком.
  Future<bool> open(Calls owner, Map<String, dynamic> init);
  void command(Map<String, dynamic> command);
  void close();
  void showIncoming(Calls owner, Map<String, dynamic> info);
  void hideIncoming(Calls owner);
}

/// Гудки: 'in' — входящий, 'out' — ждём ответа; beep — одиночный сигнал.
abstract class CallTones {
  void ring(String kind);
  void stop();
  void beep();
}

/// Личные настройки звонков на этом компьютере: выбранные устройства и «идти по UDP».
abstract class CallLocal {
  bool get udp;
  set udp(bool value);
  /// Эхоподавление микрофона в звонке.
  bool get echo;
  set echo(bool value);
  /// 'audioin' | 'audioout' | 'videoin' → {id, label}
  Map<String, Map<String, String>> get devices;
  void setDevice(String kind, String? id, String label);
}

class ActiveCall {
  ActiveCall({
    required this.id,
    required this.chatId,
    required this.peerId,
    required this.peerName,
    required this.video,
    required this.outgoing,
    this.group = false,
    this.conf = false,
    this.link = false,
    this.owner = false,
    this.linkId,
    this.phase = 'connecting',
    this.mic = true,
    bool? cam,
    this.since = 0,
  }) : cam = cam ?? video;

  final String id;
  final int chatId;
  int peerId;
  String peerName;
  final bool video, outgoing, link, owner;
  final int? linkId;
  bool group, conf;
  /// ringing | connecting | live | reconnecting
  String phase;
  bool mic, cam;
  bool screen = false;
  /// Когда начался разговор, мс; 0 — ещё не начался.
  int since;
  var waiting = 0;
  var pending = <Map<String, dynamic>>[];
  /// Собеседник до того, как звонок стал общим.
  (int, String)? first;
}

const _errors = {
  'disabled': 'Звонки не включены на сервере',
  'offline': 'Собеседник не в сети',
  'busy': 'Собеседник занят',
  'in_call': 'Вы уже в звонке',
};

class Calls extends ChangeNotifier {
  Calls({
    required this.request,
    required this.notice,
    required this.chatById,
    required this.people,
    required this.myId,
    this.soundOn,
    this.alert,
    this.avatarFile,
    this.avatarCached,
  });

  /// Файл с аватаркой для окон звонка (у них нет своей связи с сервером): скачать или взять готовый.
  final Future<String?> Function(String kind, int id)? avatarFile;

  /// То же без скачивания: null — ещё не скачана.
  final String? Function(String kind, int id)? avatarCached;

  final Future<ApiResult> Function(String method, String path, [Object? body]) request;
  final void Function(String text) notice;
  final Chat? Function(int chatId) chatById;
  final List<Map<String, dynamic>> Function() people;
  final int Function() myId;
  final bool Function()? soundOn;
  /// Уведомление о звонке, когда окно не в фокусе.
  final void Function(String title, String body, int? chatId)? alert;

  // Подставляются приложением: в тестах и без окон звонки только считаются
  static CallSurface? surface;
  static CallTones? tones;
  static CallLocal? local;
  /// Тема окна звонка: {dark, accent}.
  static Map<String, dynamic> Function() theme = () => {'dark': false, 'accent': ''};

  var enabled = false;
  var guest = false;
  var prefs = <String, dynamic>{'enabled': true, 'audio': true, 'video': true, 'fed': true, 'audio_allowed': false};
  var quality = <String, dynamic>{};
  /// Идущие групповые звонки: чат → {call_id, participants, video, started_by}.
  final groups = <int, Map<String, dynamic>>{};
  ActiveCall? call;
  /// Кто звонит прямо сейчас (не принято и не отклонено).
  Map<String, dynamic>? incoming;
  Timer? _incomingTimer;
  var _disposed = false;
  /// Звонки, кончившиеся раньше, чем открылось их окно.
  final _ended = <String>{};

  /// Один звонок на приложение: занят ли он другой учётной записью.
  static final _all = <Calls>{};
  bool get _elsewhere => _all.any((c) => c != this && c.call != null);

  String _quality(bool group) => quality[group ? 'group' : 'direct'] as String? ?? 'high';

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() async {
    _all.add(this);
    final before = call?.id;
    final r = await request('GET', '/calls/config');
    if (!r.ok || _disposed) return;
    final m = r.map;
    if (m['prefs'] is Map) prefs = Map<String, dynamic>.from(m['prefs'] as Map);
    if (m['quality'] is Map) quality = Map<String, dynamic>.from(m['quality'] as Map);
    groups.clear();
    for (final g in (m['groups'] as List?) ?? const []) {
      if (g is Map && g['chat_id'] is num) groups[(g['chat_id'] as num).toInt()] = Map<String, dynamic>.from(g);
    }
    enabled = flag(m['enabled']);
    guest = flag(m['guest']);
    _changed();
    // Пока связи не было, звонок мог кончиться, а сообщение об этом пропасть: гудки без конца не оставляем.
    // Идущий разговор не трогаем: он идёт мимо этого сервера и кончается вместе с уходом собеседника
    final c = call;
    if (m.containsKey('in_call') && c != null && c.id == before && '${m['in_call']}' != before && (c.phase == 'ringing' || c.phase == 'connecting')) {
      _finish('Звонок завершён');
    }
    // Позвонили, пока приложения не было: показать входящий
    final current = m['current'];
    if (current is Map && flag(current['incoming']) && current['from'] is Map && call == null && incoming == null) {
      onEvent({...Map<String, dynamic>.from(current), 'type': 'call_incoming'});
    }
  }

  // ── Кнопки в шапке ──

  /// Как canCall() в calls.js. peer — собеседник личного чата.
  bool canCall(Chat chat) {
    if (!enabled || chat.secret) return false;
    if (prefs['enabled'] == false || (!flag(prefs['audio']) && !flag(prefs['video']))) return false;
    final type = chat.type;
    if (chat.system) return false;
    final group = type == 'group' || type == 'room';
    if (guest && group) return chat.mirror && !(type == 'room' && chat.hasTopics);
    if (type == 'group') return true;
    if (type == 'room') return !chat.hasTopics;
    if (type != 'direct') return false;
    final peer = chat.peer(myId())?['id'];
    final user = people().where((u) => u['id'] == peer).firstOrNull;
    if (user == null || _isBot(user)) return false;
    if (guest) return flag(user['federated']);
    return true;
  }

  static bool _isBot(Map<String, dynamic> u) => flag(u['is_bot']);

  // ── Действия ──

  Map<String, dynamic> _init(ApiResult r, {required bool video, required bool group, required String name, required int peerId, bool outgoing = false, Map<String, dynamic>? extra}) {
    final url = '${r.map['url']}';
    return {
      'quality': extra?['quality'] ?? _quality(group),
      'devices': local?.devices ?? const {},
      'echo': local?.echo ?? false,
      // Через TCP (TURN по TLS), если человек не выбрал UDP: как в нынешнем клиенте
      'tcp': local?.udp != true && url.toLowerCase().startsWith('wss:'),
      'url': url,
      'certFp': r.map['cert_fp'] ?? '',
      'token': r.map['token'],
      'video': video,
      'group': group,
      'outgoing': outgoing,
      'peer': {'id': peerId, 'name': name},
      'theme': theme(),
      ...?extra,
    };
  }

  Future<void> start(int chatId, bool video) async {
    final chat = chatById(chatId);
    if (chat != null && (chat.type == 'group' || chat.type == 'room')) return joinGroup(chatId, video, chat.title(myId()));
    if (!enabled) return notice(_errors['disabled']!);
    if (call != null || incoming != null || _elsewhere) return notice(_errors['in_call']!);
    final r = await request('POST', '/calls/start', {'chat_id': chatId, 'video': video});
    if (!r.ok) return notice(_errors[r.code] ?? r.error ?? 'Не удалось начать звонок');
    final peer = r.map['peer'] as Map? ?? const {};
    final id = '${r.map['call_id']}', peerId = (peer['id'] as num?)?.toInt() ?? 0, name = '${peer['name'] ?? ''}';
    final opened = await surface?.open(this, _init(r, video: video, group: false, name: name, peerId: peerId, outgoing: true, extra: {'canAdd': true})) ?? false;
    if (!opened) {
      unawaited(request('POST', '/calls/$id/end'));
      return notice(_errors['in_call']!);
    }
    if (_ended.remove(id)) {
      surface?.close();
      return notice('Звонок отклонён');
    }
    call = ActiveCall(id: id, chatId: chatId, peerId: peerId, peerName: name, video: video, outgoing: true, phase: 'ringing');
    _ring('out');
    _changed();
  }

  Future<void> joinGroup(int chatId, bool video, String name) async {
    if (!enabled) return notice(_errors['disabled']!);
    if (call != null || _elsewhere) return notice(_errors['in_call']!);
    final r = await request('POST', '/calls/group/join', {'chat_id': chatId, 'video': video});
    if (!r.ok) return notice(r.code == 'full' ? 'В звонке уже много людей' : r.error ?? 'Не удалось присоединиться');
    final id = '${r.map['call_id']}', title = name.isEmpty ? 'Группа' : name;
    final opened = await surface?.open(this, _init(r, video: video, group: true, name: title, peerId: 0)) ?? false;
    if (!opened) {
      unawaited(request('POST', '/calls/group/$id/leave'));
      return notice(_errors['in_call']!);
    }
    call = ActiveCall(id: id, chatId: chatId, peerId: 0, peerName: title, video: video, outgoing: false, group: true);
    _dismiss();
    _changed();
  }

  /// Звонок по ссылке (/k/<токен>): сотрудник входит сразу.
  Future<void> joinLink(String token) async {
    if (!enabled) return notice(_errors['disabled']!);
    if (call != null || _elsewhere) return notice(_errors['in_call']!);
    final r = await request('POST', '/calllinks/join', {'token': token});
    if (!r.ok) return notice(r.error ?? 'Не удалось войти в звонок');
    final title = r.map['title'] as String? ?? '';
    final name = title.isEmpty ? 'Видеозвонок по ссылке' : title;
    final video = !flag(r.map['mic_only']);
    final waiting = (r.map['waiting'] as List?) ?? const [];
    final opened = await surface?.open(
            this,
            _init(r, video: video, group: true, name: name, peerId: 0, extra: {
              'quality': r.map['quality'] as String? ?? _quality(true),
              'link': true,
              'owner': flag(r.map['owner']),
              'waiting': waiting,
            })) ??
        false;
    if (!opened) {
      unawaited(request('POST', '/calllinks/leave', const <String, dynamic>{}));
      return notice(_errors['in_call']!);
    }
    call = ActiveCall(
      id: '${r.map['call_id']}',
      linkId: (r.map['link_id'] as num?)?.toInt(),
      link: true,
      owner: flag(r.map['owner']),
      chatId: 0,
      peerId: 0,
      peerName: name,
      video: video,
      outgoing: false,
      group: true,
    )..waiting = waiting.length;
    _dismiss();
    _changed();
  }

  Future<void> accept(bool withVideo) async {
    final inc = incoming;
    if (inc == null) return;
    final chatId = (inc['chat_id'] as num?)?.toInt() ?? 0;
    if (flag(inc['group'])) return joinGroup(chatId, withVideo, inc['name'] as String? ?? '');
    if (_elsewhere) return notice(_errors['in_call']!);
    tones?.stop();
    final id = '${inc['call_id']}';
    final r = await request('POST', '/calls/$id/accept');
    _dismiss();
    _changed();
    if (!r.ok) return notice('Звонок уже завершён');
    final conf = flag(r.map['group']) && flag(r.map['conf']);
    final from = inc['from'] as Map? ?? const {};
    final peerId = conf ? 0 : (from['id'] as num?)?.toInt() ?? 0;
    final name = conf ? 'Групповой звонок' : '${from['name'] ?? ''}';
    final opened = await surface?.open(this, _init(r, video: withVideo, group: conf, name: name, peerId: peerId, extra: {'canAdd': true})) ?? false;
    if (!opened) {
      unawaited(request('POST', '/calls/$id/end'));
      return notice(_errors['in_call']!);
    }
    if (_ended.remove(id)) {
      surface?.close();
      return notice('Звонок уже завершён');
    }
    call = ActiveCall(id: id, chatId: chatId, peerId: peerId, peerName: name, video: withVideo, outgoing: false, group: conf, conf: conf);
    _changed();
  }

  void decline() {
    final inc = incoming;
    if (inc == null) return;
    if (!flag(inc['group'])) unawaited(request('POST', '/calls/${inc['call_id']}/decline'));
    _dismiss();
    _changed();
  }

  void hangup() {
    final c = call;
    if (c == null) return;
    _leave(c);
    _finish();
  }

  Future<ApiResult> _leave(ActiveCall c) => c.link
      ? request('POST', '/calllinks/leave', const <String, dynamic>{})
      : request('POST', c.group ? '/calls/group/${c.id}/leave' : '/calls/${c.id}/end');

  /// Микрофон ('mic') или камера ('cam'): состояние вернётся от окна звонка.
  void toggle(String what) {
    if (call != null) surface?.command({'cmd': what});
  }

  void showWindow() {
    if (call != null) surface?.command({'cmd': 'show'});
  }

  void _finish([String? message]) {
    if (call == null) return;
    call = null;
    tones?.stop();
    surface?.close();
    if (message != null && message.isNotEmpty) notice(message);
    _changed();
  }

  // ── Входящий ──

  void _ring(String kind) {
    if (soundOn?.call() == false) return;
    tones?.ring(kind);
  }

  void _showIncoming() {
    final inc = incoming!;
    final from = inc['from'] as Map? ?? const {};
    final group = flag(inc['group']);
    final count = inc['participants'] is List ? (inc['participants'] as List).length : (inc['participants'] as num?)?.toInt() ?? 0;
    final seconds = (inc['timeout'] as num?)?.toInt() ?? 45;
    surface?.showIncoming(this, {
      'video': flag(inc['video']),
      'name': group ? inc['name'] : from['name'],
      'group': group,
      'conf': flag(inc['conf']),
      'by': from['name'],
      'count': count,
      'color': avatarColorName((from['id'] as num?)?.toInt() ?? 0, people().where((u) => u['id'] == from['id']).firstOrNull?['tag'] as String?),
      'avatar': group
          ? avatarCached?.call('chats', (inc['chat_id'] as num?)?.toInt() ?? 0)
          : avatarCached?.call('users', (from['id'] as num?)?.toInt() ?? 0),
      'theme': theme(),
    });
    _incomingTimer?.cancel();
    _incomingTimer = Timer(Duration(seconds: seconds + 2), () {
      _dismiss();
      _changed();
    });
  }

  void _dismiss() {
    if (incoming == null) return;
    incoming = null;
    _incomingTimer?.cancel();
    tones?.stop();
    surface?.hideIncoming(this);
  }

  // ── События сервера ──

  void onEvent(Map<String, dynamic> d) {
    final type = d['type'];
    final chatId = (d['chat_id'] as num?)?.toInt() ?? 0;
    switch (type) {
      case 'call_incoming':
        if (call != null || incoming != null || _elsewhere) return;
        incoming = d;
        _showIncoming();
        _ring('in');
        alert?.call('Входящий ${flag(d['video']) ? 'видеозвонок' : 'аудиозвонок'}', '${(d['from'] as Map?)?['name'] ?? ''}', (d['chat_id'] as num?)?.toInt());
      case 'call_config':
        enabled = flag(d['enabled']);
        if (!enabled) {
          _dismiss();
          if (call != null) _finish('Звонки отключены на сервере');
          groups.clear();
        } else {
          unawaited(load());
        }
      case 'call_link':
        final c = call;
        if (d['event'] == 'waiting') {
          if (c?.link != true) notice('Гость «${(d['guest'] as Map?)?['name'] ?? ''}» ждёт входа в звонок по ссылке');
        } else if (c != null && c.link && c.linkId == (d['link_id'] as num?)?.toInt() && d['waiting'] is List) {
          final waiting = d['waiting'] as List;
          if (waiting.length > c.waiting) tones?.beep();
          c.waiting = waiting.length;
          surface?.command({'cmd': 'linkadm', 'waiting': waiting});
        }
      case 'call_quality':
        if (d['quality'] is Map) quality = Map<String, dynamic>.from(d['quality'] as Map); // для новых звонков
      case 'call_prefs':
        if (d['prefs'] is Map) prefs = Map<String, dynamic>.from(d['prefs'] as Map);
      case 'call_audio':
        unawaited(load());
      case 'call_group':
        if (d['event'] == 'ended') {
          groups.remove(chatId);
          if (flag(incoming?['group']) && incoming?['chat_id'] == d['chat_id']) _dismiss();
        } else {
          groups[chatId] = {'call_id': d['call_id'], 'participants': d['participants'], 'video': d['video'], 'started_by': d['started_by']};
          if (flag(incoming?['group']) && incoming?['chat_id'] == d['chat_id']) incoming!['participants'] = d['participants'];
          if (d['event'] == 'started' && call == null && incoming == null && !_elsewhere) {
            incoming = {...d, 'group': true, 'name': chatById(chatId)?.title(myId()) ?? 'Группа', 'timeout': 60};
            _showIncoming();
            if (soundOn?.call() != false) tones?.beep();
            alert?.call('Групповой звонок', '${(d['from'] as Map?)?['name'] ?? ''} · ${incoming!['name']}', chatId);
          }
        }
      case 'call_conf':
        _onConference(d);
      case 'call_accepted':
        if (call?.id == '${d['call_id']}') {
          tones?.stop();
          call!.phase = 'connecting';
        }
      case 'call_answered':
        if ('${incoming?['call_id']}' == '${d['call_id']}') _dismiss();
      case 'call_ended':
        final id = '${d['call_id']}';
        if (call == null) _ended.add(id);
        final reason = d['reason'];
        if ('${incoming?['call_id']}' == id) {
          final name = (incoming!['from'] as Map?)?['name'] ?? '';
          _dismiss();
          if (reason == 'missed' || reason == 'cancelled') notice('Пропущенный звонок: $name');
        }
        final c = call;
        if (c != null && c.id == id) {
          final why = const {'declined': 'Звонок отклонён', 'missed': 'Нет ответа', 'dropped': 'Связь прервана', 'disabled': 'Звонки отключены на сервере'}[reason];
          _finish(reason == 'admin'
              ? 'Звонок завершён администратором'
              : reason == 'kicked'
                  ? 'Вас исключили из звонка'
                  : c.outgoing
                      ? why
                      : (reason == 'dropped' ? why : null));
        }
      default:
        return;
    }
    _changed();
  }

  void _onConference(Map<String, dynamic> d) {
    final c = call;
    if (c == null || c.id != '${d['call_id']}') return;
    if (d['pending'] is List) {
      c.pending = [for (final p in d['pending'] as List) Map<String, dynamic>.from(p as Map)];
      surface?.command({'cmd': 'pending', 'list': c.pending});
    }
    final event = d['event'];
    if (event == 'downgraded') {
      if (c.conf && c.first != null) {
        c.group = false;
        c.conf = false;
        c.pending = [];
        c.peerId = c.first!.$1;
        c.peerName = c.first!.$2;
        surface?.command({'cmd': 'ungroup', 'name': c.peerName, 'id': c.peerId});
      }
      return;
    }
    if (event == 'upgraded' || (event == 'update' && !c.group)) {
      c.first = (c.peerId, c.peerName);
      c.group = true;
      c.conf = true;
      c.peerId = 0;
      c.peerName = 'Групповой звонок';
      surface?.command({'cmd': 'group', 'name': c.peerName});
    } else if (event == 'declined' || event == 'missed') {
      final user = d['user'] as Map? ?? const {};
      c.pending = [for (final p in c.pending) if (p['id'] != user['id']) p];
      surface?.command({'cmd': 'pending', 'list': c.pending});
      surface?.command({'cmd': 'note', 'text': '${user['name'] ?? 'Человек'}${event == 'declined' ? ' отклонил(а) приглашение' : ' не ответил(а)'}'});
    } else if (event == 'ended') {
      _finish(d['reason'] == 'admin' ? 'Звонок завершён администратором' : null);
    }
  }

  // ── Состояние от окна звонка ──

  void onWindowState(Map<String, dynamic> s) {
    final c = call;
    if (c == null) return;
    // Показ экрана начался или закончился: отмечаем в журнале звонков
    if (s['screen'] is bool && s['screen'] != c.screen) {
      c.screen = s['screen'] as bool;
      unawaited(request('POST', '/calls/${c.id}/event', {'k': 'screen', 'on': c.screen}));
    }
    final phase = s['phase'];
    if (phase == 'link_act') {
      if (c.link && c.owner && const ['kick', 'admit', 'reject'].contains(s['path'])) {
        unawaited(request('POST', '/calllinks/${c.linkId}/${s['path']}', s['body'] ?? const <String, dynamic>{}).then((r) {
          if (!r.ok) notice(r.error ?? 'Не удалось выполнить действие');
        }));
      }
      return;
    }
    if (phase == 'end_request' || phase == 'peer_left') return hangup();
    if (phase == 'closed') {
      _leave(c);
      call = null;
      tones?.stop();
      _changed();
      return;
    }
    if (phase == 'error' || phase == 'dropped') {
      _leave(c);
      return _finish('${s['error'] ?? 'Связь прервана'}');
    }
    if (phase == 'add_request') {
      final list = [
        for (final u in people())
          if (u['id'] != myId() && !_isBot(u) && !flag(u['banned']) && u['banned'] != 1 && u['rel'] != 'chat')
            {
              'id': u['id'],
              'name': '${u['display_name'] ?? u['username']}${flag(u['federated']) ? ' · ${u['server_name'] ?? u['server_id'] ?? 'другой сервер'}' : ''}',
            },
      ];
      surface?.command({'cmd': 'pick', 'list': list});
      return;
    }
    if (phase == 'add_pick') {
      unawaited(request('POST', '/calls/${c.id}/add', {'user_id': s['id']}).then((r) {
        surface?.command({'cmd': 'note', 'text': r.ok ? 'Звоним: ${s['name'] ?? ''}' : r.error ?? 'Не удалось позвать'});
      }));
      return;
    }
    if (phase == 'warn' && s['error'] is String) notice(s['error'] as String);
    if (s['mic'] is bool) c.mic = s['mic'] as bool;
    if (s['cam'] is bool) c.cam = s['cam'] as bool;
    if (phase == 'live' && c.phase != 'live') {
      tones?.stop();
      c.phase = 'live';
      c.since = (s['since'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    } else if (phase == 'reconnecting') {
      c.phase = 'reconnecting';
    } else if (phase == 'waiting' && c.phase == 'connecting') {
      c.phase = c.outgoing ? 'ringing' : 'connecting';
    }
    _changed();
  }

  // ── Настройки ──

  Future<void> setPref(String key, bool value) async {
    final r = await request('PUT', '/calls/prefs', {key: value});
    if (r.ok && !_disposed) {
      prefs = Map<String, dynamic>.from(r.map);
      _changed();
    }
  }

  /// Вышли из учётной записи: звонок и входящий закрываются.
  void reset() {
    if (call != null) _leave(call!);
    _finish();
    _dismiss();
    groups.clear();
    enabled = false;
    _all.remove(this);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _incomingTimer?.cancel();
    _all.remove(this);
    super.dispose();
  }
}
