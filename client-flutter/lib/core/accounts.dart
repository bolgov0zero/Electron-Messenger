// Несколько учётных записей: у каждой свой вход, соединение, ключи и кэш, все работают одновременно
// (в нынешнем клиенте — отдельное представление на запись, client/main.js).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'account_session.dart';
import 'secret_store.dart';

/// Ключ системы один на все записи: без этого две записи на первом запуске создали бы два разных ключа.
class SharedVault implements KeyVault {
  SharedVault(this.inner);

  final KeyVault inner;
  Future<Uint8List>? _key;

  @override
  Future<Uint8List> key() => _key ??= inner.key().catchError((Object e) {
        _key = null;
        throw e;
      });
}

class AccountEntry {
  AccountEntry(this.id, this.session, {this.meta, this.pending = false});

  final String id;
  final AccountSession session;
  /// Что показать на полосе записей: server, userId, name, tag, serverName.
  Map<String, dynamic>? meta;
  /// Запись добавляется: вход ещё не выполнен, её можно отменить.
  bool pending;
}

class Accounts extends ChangeNotifier {
  Accounts({required this.dir, required this.create, this.log, this.single = false});

  /// Режим «Высокая доступность»: в клиенте одна учётная запись.
  final bool single;

  /// Папка данных клиента: в ней же лежит первая запись, чтобы уже сделанный вход не пропал.
  final Directory dir;
  final AccountSession Function(Directory dir) create;
  final void Function(String message)? log;

  final entries = <AccountEntry>[];
  late AccountEntry current;
  String? _previous;
  var _focused = true;
  var _signature = '';
  final _listeners = <String, VoidCallback>{};

  /// Записи, в которые вход выполнен: только они на полосе.
  List<AccountEntry> get listed => [for (final e in entries) if (!e.pending) e];

  Directory _dirOf(String id) => id == 'main' ? dir : Directory('${dir.path}${Platform.pathSeparator}acc-$id');
  File get _file => File('${dir.path}${Platform.pathSeparator}accounts.json');

  Future<void> load() async {
    var saved = <Map<String, dynamic>>[];
    String? active;
    try {
      final json = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      saved = [for (final a in (json['accounts'] as List).cast<Map<String, dynamic>>()) if (a['id'] is String) a];
      active = json['active'] as String?;
    } on FileSystemException {
      // файла ещё нет: одна запись
    } catch (e) {
      log?.call('ОШИБКА · Данные: Список учётных записей не прочитан: $e');
    }
    if (single) saved = [for (final a in saved) if (a['id'] == 'main') a];
    if (saved.isEmpty) saved = [{'id': 'main'}];
    for (final a in saved) {
      _attach(AccountEntry(a['id'] as String, create(_dirOf(a['id'] as String)), meta: a['meta'] as Map<String, dynamic>?));
    }
    current = entries.firstWhere((e) => e.id == active, orElse: () => entries.first);
    _applyViewing();
    for (final e in entries) {
      unawaited(e.session.start());
    }
  }

  void _attach(AccountEntry entry) {
    entries.add(entry);
    void changed() => _changed(entry);
    _listeners[entry.id] = changed;
    entry.session.addListener(changed);
    entry.session.onLeft = () => _left(entry);
  }

  void _changed(AccountEntry entry) {
    final s = entry.session, session = s.session;
    if (s.phase == Phase.signedIn && session != null) {
      final meta = {
        'server': session.server,
        'userId': session.userId,
        'name': session.user['display_name'],
        'tag': session.user['tag'],
        'serverName': session.user['server_name'] ?? '',
      };
      if (entry.pending || jsonEncode(meta) != jsonEncode(entry.meta)) {
        entry.pending = false;
        entry.meta = meta;
        _save();
      }
    }
    // Записи сообщают о себе часто (печатает, в сети): полосу перерисовываем, только когда меняется то, что на ней
    final signature = [
      for (final e in entries) '${e.id}|${e.pending}|${jsonEncode(e.meta)}|${e.session.unreadTotal}|${e.session.ownStatus}|${e.session.phase.name}|${e.session.avatarVersion}'
    ].join(';');
    if (signature == _signature) return;
    _signature = signature;
    notifyListeners();
  }

  /// Выход по кнопке, когда есть другая запись: эта убирается, сразу открывается оставшаяся.
  void _left(AccountEntry entry) {
    final rest = [for (final e in listed) if (!identical(e, entry)) e];
    if (rest.isEmpty) return;
    final next = rest.firstWhere((e) => e.id == _previous, orElse: () => rest.first);
    _drop(entry, next);
  }

  void _drop(AccountEntry entry, AccountEntry next) {
    entry.session.removeListener(_listeners.remove(entry.id)!);
    entry.session.onLeft = null;
    entries.remove(entry);
    if (identical(current, entry)) current = next;
    _applyViewing();
    _save();
    _signature = '';
    notifyListeners();
    // Запись ещё договаривает с сервером о выходе и может быть на экране до следующего кадра
    Timer(const Duration(seconds: 2), () {
      entry.session.dispose();
      final folder = _dirOf(entry.id);
      try {
        if (entry.id != 'main' && folder.existsSync()) folder.deleteSync(recursive: true);
      } on FileSystemException catch (e) {
        log?.call('ОШИБКА · Данные: Папка записи не удалена: $e');
      }
    });
  }

  void select(String id) {
    final next = entries.where((e) => e.id == id).firstOrNull;
    if (next == null || identical(next, current)) return;
    if (!current.pending) _previous = current.id;
    current = next;
    _applyViewing();
    _save();
    notifyListeners();
  }

  /// Новая запись: окно входа; закрыть его можно и вернуться к прежней.
  void add() {
    if (single) return;
    final waiting = entries.where((e) => e.pending).firstOrNull;
    if (waiting != null) return select(waiting.id);
    final id = 'a${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    final entry = AccountEntry(id, create(_dirOf(id)), pending: true);
    _attach(entry);
    select(id);
    unawaited(entry.session.start());
  }

  void cancelAdd() {
    final entry = entries.where((e) => e.pending).firstOrNull;
    if (entry == null) return;
    final back = listed.firstWhere((e) => e.id == _previous, orElse: () => listed.first);
    _drop(entry, back);
  }

  /// Окно в фокусе. «Смотрит» только открытая запись: остальные не помечают прочитанным и уходят в «отошёл».
  bool get focused => _focused;

  set focused(bool value) {
    _focused = value;
    _applyViewing();
  }

  var _idle = false;

  /// Человек отошёл от компьютера (давно не трогал мышь и клавиатуру).
  bool get idle => _idle;

  set idle(bool value) {
    _idle = value;
    for (final e in entries) {
      e.session.idle = value;
    }
  }

  void _applyViewing() {
    for (final e in entries) {
      e.session.idle = _idle;
      e.session.viewing = _focused && identical(e, current);
    }
  }

  void _save() {
    // Остальные записи не теряются: после выключения режима они вернутся
    if (single) return;
    final keep = listed;
    if (keep.isEmpty) return;
    final active = current.pending ? _previous : current.id;
    try {
      dir.createSync(recursive: true);
      final temp = File('${_file.path}.tmp')
        ..writeAsStringSync(jsonEncode({
          'accounts': [for (final e in keep) {'id': e.id, 'meta': e.meta}],
          'active': active,
        }), flush: true);
      temp.renameSync(_file.path);
    } on FileSystemException catch (e) {
      log?.call('ОШИБКА · Данные: Список учётных записей не сохранён: $e');
    }
  }
}
