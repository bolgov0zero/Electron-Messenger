import 'package:electron_messenger/platform/spell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  SpellController field(String text, List<TextRange> wrong) {
    final c = SpellController()..text = text;
    c.setSpelling(wrong);
    return c;
  }

  test('подчёркивание передвигается вместе с правкой', () {
    final c = field('раз ошипка два', const [TextRange(start: 4, end: 10)]);
    c.text = 'и раз ошипка два';
    expect(c.misspelled, const [TextRange(start: 6, end: 12)]);
    c.text = 'и раз ошипка два три';
    expect(c.misspelled, const [TextRange(start: 6, end: 12)]);
    // Правка внутри слова снимает подчёркивание до новой проверки
    c.text = 'и раз ошибка два три';
    expect(c.misspelled, isEmpty);
  });

  test('слова раскладываются по словарям своего алфавита', () {
    final words = spellWords('Слово, что-то, helo don\'t h264 v2 mixедa 👍 слово');
    expect(words.ru, ['Слово', 'что-то', 'слово']);
    expect(words.en, ['helo', "don't"]);
    expect(wordRanges('👍 helo, hello', {'helo'}), const [TextRange(start: 3, end: 7)]);
  });

  test('ссылки и упоминания не подчёркиваются', () {
    final c = field('@vasya см. https://example.com/abc и слво', const [
      TextRange(start: 1, end: 6),
      TextRange(start: 30, end: 33),
      TextRange(start: 37, end: 41),
    ]);
    expect(c.misspelled, const [TextRange(start: 37, end: 41)]);
  });
}
