// Правило записей журнала (platform/diag.dart): «[ОШИБКА · ]Раздел: Что произошло», после раздела — с заглавной.
// Проверяются все строки в исходниках, чтобы новые записи не расходились с правилом.
import 'dart:io';

import 'package:electron_messenger/platform/diag.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sources = [
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart') && !file.path.endsWith('diag.dart')) file,
  ];
  // Первая строковая часть вызова: log('…'), log?.call('…'), diag.call('…'), _log('…'), в том числе через условие
  final call = RegExp(r"""(?<![A-Za-z])(log\?\.call|log|diag\.call|_log)\(\s*(?:[^'()\n]*?\?\s*)?'((?:\$\{(?:[^{}]|\{[^{}]*\})*\}|[^'\\\n]|\\.)*)'""");
  final section = journalSections.join('|');
  final full = RegExp('^(ОШИБКА · )?($section): [А-ЯЁA-Z0-9\$]');

  test('каждая запись журнала начинается с раздела, а после него — с заглавной', () {
    final wrong = <String>[];
    var seen = 0;
    for (final file in sources) {
      for (final m in call.allMatches(file.readAsStringSync())) {
        final method = m[1]!, text = m[2]!;
        // Имя записи и отметку ошибки перед разделом добавляют main.dart и calls/host.dart
        if (text.startsWith(r'$label: ') || text.startsWith(r'${')) continue;
        // Окно звонка пишет только текст: раздел «Звонок» ставит главное окно
        final ok = method == '_log'
            ? RegExp('^[А-ЯЁ]').hasMatch(text)
            : full.hasMatch(text) || text.startsWith('ВЫЛЕТ ');
        seen++;
        if (!ok) wrong.add('${file.path}: $text');
      }
    }
    expect(seen, greaterThan(80), reason: 'поиск вызовов перестал их находить');
    expect(wrong, isEmpty);
  });

  test('ошибка пишется с разделом, место — с заглавной', () {
    final dir = Directory.systemTemp.createTempSync('diag');
    addTearDown(() => dir.deleteSync(recursive: true));
    final diag = Diag(dir);
    diag.error('необработанная ошибка', 'x');
    diag.error('Окно звонка, интерфейс', 'y', null, 'Звонок');
    expect(diag.read(), contains('ОШИБКА · Приложение: Необработанная ошибка: x'));
    expect(diag.read(), contains('ОШИБКА · Звонок: Окно звонка, интерфейс: y'));
    Diag.current = null;
  });
}
