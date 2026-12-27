// Проверка орфографии средствами системы: красное подчёркивание, как у Chromium в Electron.
// В самом Flutter для компьютеров её нет — спрашиваем систему (канал app/shell, метод spell).
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'app_shell.dart';

// Слово целиком: буквы, цифры и подчёркивание, внутри — апостроф или дефис
final _word = RegExp(r"[\p{L}\p{M}\p{N}_]+(?:['’\-][\p{L}\p{M}\p{N}_]+)*", unicode: true);
final _russian = RegExp(r"^[\u0400-\u04FF\p{M}'’\-]+$", unicode: true);
final _english = RegExp(r"^[\p{Script=Latin}\p{M}'’\-]+$", unicode: true);

/// Слова на проверку по словарям: кириллица — русским, латиница — английским. Слова с цифрами и смешанные
/// не проверяются (Chromium их тоже пропускает).
({List<String> ru, List<String> en}) spellWords(String text) {
  final ru = <String>{}, en = <String>{};
  for (final m in _word.allMatches(text)) {
    final word = m[0]!;
    if (_russian.hasMatch(word)) {
      ru.add(word);
    } else if (_english.hasMatch(word)) {
      en.add(word);
    }
  }
  return (ru: ru.toList(), en: en.toList());
}

/// Где в тексте стоят слова из [wrong]; отрезки в единицах UTF-16.
List<TextRange> wordRanges(String text, Set<String> wrong) =>
    [for (final m in _word.allMatches(text)) if (wrong.contains(m[0])) TextRange(start: m.start, end: m.end)];

/// Отрезки с ошибками; пусто там, где проверки нет (тесты, нет словарей).
Future<List<TextRange>> checkSpelling(String text) async {
  if (AppShell.current == null) return const [];
  final words = spellWords(text);
  if (words.ru.isEmpty && words.en.isEmpty) return const [];
  final wrong = await shellCall<List<Object?>>('spell', {'ru': words.ru, 'en': words.en}) ?? const [];
  return wordRanges(text, wrong.cast<String>().toSet());
}

/// Как выглядит слово с ошибкой: на macOS — красные точки, на Windows и Linux — волна.
TextStyle spellStyle() => TextStyle(
    decoration: TextDecoration.underline,
    decorationColor: const Color(0xFFE0383E),
    decorationStyle: Platform.isMacOS ? TextDecorationStyle.dotted : TextDecorationStyle.wavy,
    decorationThickness: Platform.isMacOS ? 2 : 1);

/// Следит за текстом поля: проверяет после паузы и передвигает найденное вместе с правками.
mixin SpellChecking on TextEditingController {
  /// Выключено у блоков кода.
  bool get spellEnabled => true;

  var _wrong = <TextRange>[];
  var _typed = false;
  Timer? _timer;

  @override
  set value(TextEditingValue next) {
    final old = super.value;
    if (next.text != old.text) {
      shiftSpelling(old.text, next.text);
      _typed = true;
      _schedule(next.text);
    } else if (next.selection != old.selection) {
      _typed = false;
    }
    super.value = next;
  }

  /// Текст подставлен целиком (черновик, правка сообщения): проверить заново.
  void respell() {
    _wrong = [];
    _typed = false;
    _schedule(super.value.text);
  }

  void _schedule(String text) {
    _timer?.cancel();
    if (!spellEnabled || AppShell.current == null) return;
    _timer = Timer(const Duration(milliseconds: 300), () async {
      final found = await checkSpelling(text);
      // Пока ждали ответа, текст могли изменить — тогда уже назначена новая проверка
      if (_timer == null || text != this.text) return;
      setSpelling(found);
    });
  }

  void setSpelling(List<TextRange> ranges) {
    _wrong = ranges;
    notifyListeners();
  }

  /// Что осталось слева и справа от правки, остаётся подчёркнутым до новой проверки.
  void shiftSpelling(String old, String text) {
    if (_wrong.isEmpty) return;
    var prefix = 0;
    final shortest = min(old.length, text.length);
    while (prefix < shortest && old[prefix] == text[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < shortest - prefix && old[old.length - 1 - suffix] == text[text.length - 1 - suffix]) {
      suffix++;
    }
    final delta = text.length - old.length;
    _wrong = [
      for (final r in _wrong)
        if (r.end < prefix)
          r
        else if (r.start > old.length - suffix)
          TextRange(start: r.start + delta, end: r.end + delta),
    ];
  }

  /// Что сейчас подчёркивать: без слова, которое ещё набирают, без ссылок и упоминаний.
  List<TextRange> get misspelled {
    final s = text, caret = selection.isValid && selection.isCollapsed ? selection.end : -1;
    bool space(int i) => s.codeUnitAt(i) == 32 || s.codeUnitAt(i) == 10;
    return [
      for (final r in _wrong)
        if (r.end <= s.length && !(_typed && caret == r.end))
          if (() {
            var from = r.start, to = r.end;
            while (from > 0 && !space(from - 1)) {
              from--;
            }
            while (to < s.length && !space(to)) {
              to++;
            }
            final token = s.substring(from, to);
            return !token.contains('://') && !token.startsWith('@') && !token.startsWith('www.');
          }())
            r,
    ];
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// Обычное поле с проверкой орфографии (текст объявления).
class SpellController extends TextEditingController with SpellChecking {
  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final wrong = misspelled;
    if (wrong.isEmpty || (withComposing && value.isComposingRangeValid)) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final spans = <TextSpan>[];
    var from = 0;
    for (final r in wrong) {
      if (r.start < from) continue;
      spans
        ..add(TextSpan(text: text.substring(from, r.start)))
        ..add(TextSpan(text: text.substring(r.start, r.end), style: spellStyle()));
      from = r.end;
    }
    spans.add(TextSpan(text: text.substring(from)));
    return TextSpan(style: style, children: spans);
  }
}
