import 'dart:convert';

import 'package:electron_messenger/platform/diag.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const journal = '''
29.12, 10:00:00  Приложение запущено, версия 4.7.0, учётных записей: 2
29.12, 10:00:01  Запись «Анна» (chat.example.ru): соединение с сервером chat.example.ru установлено
29.12, 10:00:02  Запись «Анна Личная» (example.ru): соединение с сервером example.ru установлено
29.12, 10:00:03  Запись «Анна Личная» (example.ru): ОШИБКА: соединение разорвано
    #0 secret (dart:core)
29.12, 10:00:04  ОШИБКА image resource service: HttpException: uri = https://example.ru/files/1
    #0 load (image.dart:1)
29.12, 10:00:05  звонок: этап: live, чат на example.ru:8443 и sub.example.ru
29.12, 10:00:06  SocketException: Failed host lookup: 'example.ru'.
''';

  test('строки записей другого сервера выбрасываются вместе со стеком, его адрес — заменяется', () {
    final out = journalFor(journal, server: 'chat.example.ru', others: ['chat.example.ru', 'example.ru']);
    expect(out, contains('Запись «Анна» (chat.example.ru): соединение с сервером chat.example.ru установлено'));
    expect(out, isNot(contains('Анна Личная')));
    expect(out, isNot(contains('secret')));
    expect(out, contains('uri = https://другой сервер/files/1\n    #0 load (image.dart:1)'));
    expect(out, contains("Failed host lookup: 'другой сервер'."));
    // Другой порт и другое имя узла — не тот адрес
    expect(out, contains('example.ru:8443 и sub.example.ru'));
  });

  test('адрес с «https://» — тот же сервер', () {
    final out = journalFor(journal, server: 'https://chat.example.ru', others: ['example.ru']);
    expect(out, contains('Запись «Анна» (chat.example.ru)'));
  });

  test('не влезает в сообщение — остаются свежие записи целиком', () {
    final long = [for (var i = 0; i < 500; i++) '29.12, 10:00:00  строка $i "в кавычках" C:\\путь\n    стек $i'].join('\n');
    final out = journalFor(long, server: 'a', maxBytes: 2000);
    expect(utf8.encode(jsonEncode(out)).length, lessThanOrEqualTo(2000));
    expect(out, endsWith('    стек 499'));
    expect(out, startsWith('29.12, 10:00:00  строка '));
  });

  test('пустой журнал — пустой ответ', () => expect(journalFor('', server: 'a'), ''));
}
