// Объявления: право отправлять, всплывающее окно и полосы сверху (на время, заданное отправителем).
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';

class Announcements extends ChangeNotifier {
  Announcements(this._request);

  final Future<ApiResult> Function(String method, String path, [Object? body]) _request;

  /// Права с сервера: администратору и менеджеру можно всегда, остальным включает администратор.
  Map<String, dynamic> rights = const {};
  bool _flag(String key) => rights[key] != null && rights[key] != false && rights[key] != 0;
  bool get allowed => _flag('is_admin') || _flag('is_manager') || _flag('can_announce');
  /// Ссылки на видеозвонок: администратору всегда, остальным включает администратор.
  bool get callLinksAllowed => _flag('is_admin') || _flag('can_call_links');

  /// Текст всплывающего объявления, которое ещё не закрыли.
  String? popup;
  /// Полосы: [{id, text, expires_at}].
  var banners = <Map<String, dynamic>>[];
  final _timers = <int, Timer>{};
  var _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> sync() async {
    final me = await _request('GET', '/auth/me');
    if (me.ok && me.map['id'] != null) {
      rights = me.map;
      _changed();
    }
    final r = await _request('GET', '/announcements/active');
    final data = r.data;
    if (!r.ok || data is! List) return;
    // Снятые администратором или истёкшие, пока не было связи, убираются
    final alive = {for (final a in data) ((a as Map)['id'] as num).toInt()};
    for (final a in [...banners]) {
      if (!alive.contains((a['id'] as num).toInt())) hide((a['id'] as num).toInt());
    }
    for (final a in data) {
      show((a as Map).cast<String, dynamic>());
    }
  }

  /// true — событие разобрано.
  bool onEvent(Map<String, dynamic> event) {
    switch (event['type']) {
      case 'announcement':
        popup = event['text'] as String? ?? '';
        _changed();
      case 'banner':
        if (event['announcement'] case final Map a) show(a.cast<String, dynamic>());
      case 'banner_removed':
        hide((event['id'] as num?)?.toInt() ?? 0);
      case 'perms':
        rights = {...rights, for (final k in ['can_announce', 'can_call_links']) if (event.containsKey(k)) k: event[k]};
        _changed();
        return false; // список чатов после смены прав тоже перечитывается
      default:
        return false;
    }
    return true;
  }

  void show(Map<String, dynamic> a) {
    final id = (a['id'] as num?)?.toInt();
    if (id == null || banners.any((b) => b['id'] == a['id'])) return;
    final left = ((a['expires_at'] as num?)?.toInt() ?? 0) * 1000 - DateTime.now().millisecondsSinceEpoch;
    if (left <= 0) return;
    banners = [...banners, a];
    _timers[id] = Timer(Duration(milliseconds: left), () => hide(id));
    _changed();
  }

  void hide(int id) {
    _timers.remove(id)?.cancel();
    final before = banners.length;
    banners = [for (final b in banners) if ((b['id'] as num).toInt() != id) b];
    if (banners.length != before) _changed();
  }

  /// Крестик закрывает полосу насовсем: отметка хранится на сервере.
  void dismiss(int id) {
    hide(id);
    unawaited(_request('POST', '/announcements/$id/dismiss'));
  }

  void closePopup() {
    popup = null;
    _changed();
  }

  void clear() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    banners = [];
    popup = null;
    rights = const {};
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    super.dispose();
  }
}
