import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show FlutterError;

/// Журнал работы (diag.log в папке данных): записи и соединения, обновления, звонки, ошибки и вылеты.
/// Пароли, токены и тексты сообщений сюда не попадают. Дорос до 200 КБ — остаются свежие 150.
///
/// Строка пишется по одному правилу (проверяет test/journal_standard_test.dart):
/// `[Запись «Имя» (сервер): ][ОШИБКА · ]Раздел: Что произошло[: подробности]`.
/// Разделы: [journalSections]. Текст после раздела — с заглавной буквы. Вылеты начинаются словом «ВЫЛЕТ».
/// Админка (public/admin/journal.js) раскладывает записи по этим же разделам.
const journalSections = ['Приложение', 'Вход', 'Соединение', 'Обновление', 'Звонок', 'Уведомления', 'Секретные чаты', 'Данные', 'Диск', 'Перенос'];

class Diag {
  Diag(Directory dir) : _file = File('${dir.path}${Platform.pathSeparator}diag.log') {
    current = this;
    // У приложения без консоли (Windows после обновления) стандартный вывод негоден, и ошибка записи в него приходит
    // сюда; без слушателя она всплывала бы как необработанная
    unawaited(stdout.done.then((_) {}, onError: (Object _) {}));
  }

  /// Журнал этого запуска; null — в тестах.
  static Diag? current;

  static const _max = 200 * 1024, _keep = 150 * 1024;
  final File _file;
  var _lastError = '';
  DateTime _lastErrorAt = DateTime(0);

  void call(String message) => _write(message, 400);

  /// Ошибка с местом в коде: первые строки стека; одна и та же подряд — не чаще раза в минуту.
  void error(String where, Object error, [Object? stack, String section = 'Приложение']) {
    final place = where.isEmpty ? where : where[0].toUpperCase() + where.substring(1);
    final head = '$section: $place: $error';
    final now = DateTime.now();
    if (head == _lastError && now.difference(_lastErrorAt) < const Duration(minutes: 1)) return;
    _lastError = head;
    _lastErrorAt = now;
    final frames = '${stack ?? ''}'.split('\n').where((l) => l.trim().isNotEmpty).take(12).map((l) => '    ${l.trim()}');
    _write(['ОШИБКА · $head', ...frames].join('\n'), 2400);
  }

  /// Отчёт о вылете прошлого запуска — целиком, со стеком.
  void crash(String summary) => _write(summary, 2400);

  // Адрес в тексте ошибки может нести токен
  static final _secret = RegExp(r'(token=|Bearer )[A-Za-z0-9._\-]+');

  void _write(String message, int limit) {
    final now = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    final clean = message.replaceAllMapped(_secret, (m) => '${m[1]}…');
    final line = '${two(now.day)}.${two(now.month)}, ${two(now.hour)}:${two(now.minute)}:${two(now.second)}  ${clean.length > limit ? clean.substring(0, limit) : clean}';
    stdout.writeln(line);
    try {
      if (_file.existsSync() && _file.lengthSync() + line.length > _max) {
        final bytes = _file.readAsBytesSync();
        var tail = bytes.sublist(bytes.length > _keep ? bytes.length - _keep : 0);
        final newline = tail.indexOf(10);
        if (newline >= 0) tail = tail.sublist(newline + 1);
        _file.writeAsBytesSync(tail);
      }
      _file.writeAsStringSync('$line\n', mode: FileMode.append);
    } on FileSystemException {
      // журнал не должен мешать работе
    }
  }

  String read() {
    try {
      return utf8.decode(_file.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return '';
    }
  }
}

/// Журнал для админа сервера [server]: общие строки и строки его учётных записей. Строки записей других серверов
/// выбрасываются вместе со стеком, их адреса в остальных строках заменяются. Не влезает в сообщение — уходят старые.
String journalFor(String journal, {required String server, Iterable<String> others = const [], int maxBytes = 240 * 1024}) {
  String host(String address) => address.replaceFirst(RegExp(r'^https?://'), '');
  final own = host(server);
  // Адрес целиком: «example.ru» не должен задеть «chat.example.ru» и «example.ru:8443»
  final hidden = [
    for (final other in {for (final o in others) host(o)})
      if (other.isNotEmpty && other != own)
        RegExp('(?<![A-Za-z0-9.\\-])${RegExp.escape(other)}(?![A-Za-z0-9\\-]|\\.[A-Za-z0-9]|:\\d)', caseSensitive: false),
  ];
  const stamp = r'^\d\d\.\d\d, \d\d:\d\d:\d\d  ';
  final header = RegExp(stamp);
  final account = RegExp('$stampЗапись «.*?» \\(([^()]*)\\): ');
  final entries = <StringBuffer>[];
  var keep = true;
  for (var line in journal.split('\n')) {
    if (line.isEmpty) continue;
    final starts = header.hasMatch(line);
    if (starts) {
      final named = account.firstMatch(line);
      keep = named == null || host(named[1]!) == own;
    }
    if (!keep) continue;
    for (final address in hidden) {
      line = line.replaceAll(address, 'другой сервер');
    }
    if (starts || entries.isEmpty) {
      entries.add(StringBuffer(line));
    } else {
      entries.last.write('\n$line');
    }
  }
  // Размер считается так, как строка уйдёт по сети: с экранированием
  var size = 0, from = entries.length;
  while (from > 0) {
    final bytes = utf8.encode(jsonEncode(entries[from - 1].toString())).length;
    if (size + bytes > maxBytes) break;
    size += bytes;
    from--;
  }
  return entries.skip(from).join('\n');
}

/// Всё, что приложение не поймало само, уходит в [report]: в главном окне — в журнал, из окон звонка — главному.
void catchErrors(void Function(String where, Object error, Object? stack) report) {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.silent) report(details.library ?? 'интерфейс', details.exception, details.stack);
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    report('необработанная ошибка', error, stack);
    return true;
  };
}
