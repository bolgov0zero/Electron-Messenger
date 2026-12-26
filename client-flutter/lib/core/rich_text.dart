// Оформление набираемого текста: буквы и их признаки вместо знаков разметки. Разметка сообщения —
// **жирный**, __курсив__, `код`, ||секрет||, блок кода в ```; правила toEditor() и serialize() из client/src/fmt.js.

/// Признаки буквы.
abstract final class Mark {
  static const bold = 1, italic = 2, code = 4, secret = 8;
}

/// Часть набранного: строки с оформлением ([marks] — по признаку на каждый знак [text]) или блок кода.
class Piece {
  const Piece(this.text, this.marks) : code = false;
  Piece.code(this.text)
      : marks = const [],
        code = true;

  final String text;
  final List<int> marks;
  final bool code;

  @override
  String toString() => code ? 'code($text)' : 'text($text, $marks)';
}

/// Конец ссылки: знаки препинания, скобка без пары и маркеры разметки в адрес не входят (splitUrl).
String trimUrl(String url) {
  var u = url;
  while (u.isNotEmpty) {
    final m = RegExp(r'''(?:_{2,}|[.,;:!?»”'*|])$''').firstMatch(u);
    if (m != null) {
      u = u.substring(0, m.start);
      continue;
    }
    final c = u[u.length - 1];
    final open = c == ')' ? '(' : c == ']' ? '[' : null;
    if (open != null && c.allMatches(u).length > open.allMatches(u).length) {
      u = u.substring(0, u.length - 1);
      continue;
    }
    break;
  }
  return u;
}

final fencePattern = RegExp(r'(`{3,})\n?([\s\S]*?)\n?\1(?!`)');
final inlineCodePattern = RegExp(r'`([^`\n]+)`');
final urlPattern = RegExp(r'https?://[^\s<>"]+');
final _secret = RegExp(r'\|\|(?! )([^|\n]*[^|\n ])\|\|');
final _bold = RegExp(r'\*\*([^*\n]+)\*\*');
final _italic = RegExp(r'(?<![\p{L}\p{N}_])__([^_\n]+)__(?![\p{L}\p{N}_])', unicode: true);

// Место, где лежит вынесенный код или адрес
const _held = '\uE000';

/// Строки без блоков кода → знаки, их признаки и ссылки (отрезки в получившемся тексте). Код и адреса
/// выносятся до разбора, поэтому разметка не лезет внутрь них, а жирный, курсив и секрет могут их охватывать.
({String text, List<int> marks, List<({int start, int end, String url})> links}) parseInline(String source) {
  final held = <({String text, int mark, bool link})>[];
  var s = source.replaceAll(_held, '');
  s = s.replaceAllMapped(inlineCodePattern, (m) {
    held.add((text: m[1]!, mark: Mark.code, link: false));
    return '$_held${held.length - 1}$_held';
  });
  s = s.replaceAllMapped(urlPattern, (m) {
    final url = trimUrl(m[0]!);
    held.add((text: url, mark: 0, link: true));
    return '$_held${held.length - 1}$_held${m[0]!.substring(url.length)}';
  });

  var marks = List<int>.filled(s.length, 0, growable: true);
  for (final (pattern, bit, width) in [(_bold, Mark.bold, 2), (_italic, Mark.italic, 2), (_secret, Mark.secret, 2)]) {
    final out = StringBuffer();
    final next = <int>[];
    var last = 0;
    for (final m in pattern.allMatches(s)) {
      out.write(s.substring(last, m.start));
      next.addAll(marks.getRange(last, m.start));
      out.write(m[1]);
      next.addAll([for (final k in marks.getRange(m.start + width, m.end - width)) k | bit]);
      last = m.end;
    }
    out.write(s.substring(last));
    next.addAll(marks.getRange(last, s.length));
    s = out.toString();
    marks = next;
  }

  // Вынесенное — на место
  final out = StringBuffer();
  final result = <int>[];
  final links = <({int start, int end, String url})>[];
  final holder = RegExp('$_held(\\d+)$_held');
  var last = 0;
  for (final m in holder.allMatches(s)) {
    out.write(s.substring(last, m.start));
    result.addAll(marks.getRange(last, m.start));
    final item = held[int.parse(m[1]!)];
    if (item.link) links.add((start: out.length, end: out.length + item.text.length, url: item.text));
    out.write(item.text);
    result.addAll(List.filled(item.text.length, marks[m.start] | item.mark));
    last = m.end;
  }
  out.write(s.substring(last));
  result.addAll(marks.getRange(last, s.length));
  return (text: out.toString(), marks: result, links: links);
}

/// Разметка сообщения → части поля ввода (toEditor).
List<Piece> fromMarkup(String markup) {
  final out = <Piece>[];
  var last = 0;
  void text(String part) {
    final trimmed = part.replaceAll(RegExp(r'^\n+|\n+$'), '');
    if (trimmed.isEmpty) return;
    final parsed = parseInline(trimmed);
    out.add(Piece(parsed.text, parsed.marks));
  }

  for (final m in fencePattern.allMatches(markup)) {
    if (m.start > last) text(markup.substring(last, m.start));
    out.add(Piece.code(m[2]!));
    last = m.end;
  }
  if (last < markup.length) text(markup.substring(last));
  // После блока должна остаться строка, куда можно встать
  if (out.isEmpty || out.last.code) out.add(const Piece('', []));
  return out;
}

// Порядок вложенности знаков разметки: снаружи внутрь
const _wrapping = [(Mark.secret, '||'), (Mark.bold, '**'), (Mark.italic, '__'), (Mark.code, '`')];

// Одна строка: маркеры ставятся на каждую отдельно — через перенос они не действуют
String _line(String text, List<int> marks, int from, int to, int level) {
  if (level == _wrapping.length) return text.substring(from, to);
  final (bit, sign) = _wrapping[level];
  final out = StringBuffer();
  var start = from;
  while (start < to) {
    final on = marks[start] & bit;
    var end = start + 1;
    while (end < to && marks[end] & bit == on) {
      end++;
    }
    final inner = _line(text, marks, start, end, level + 1);
    final core = inner.trim();
    if (on == 0 || core.isEmpty) {
      out.write(inner);
    } else if (bit == Mark.secret) {
      // Пробелы по краям выносятся за маркеры: «|| текст||» секретом не считается
      final lead = inner.length - inner.trimLeft().length;
      out.write('${inner.substring(0, lead)}$sign$core$sign${inner.substring(lead + core.length)}');
    } else {
      out.write('$sign$inner$sign');
    }
    start = end;
  }
  return out.toString();
}

/// Части поля ввода → разметка сообщения (serialize).
String toMarkup(List<Piece> pieces) {
  // Блоки кода ждут в стороне, пока сжимаются пустые строки: внутри кода они принадлежат коду
  final blocks = <String>[];
  final out = StringBuffer();
  for (final (i, piece) in pieces.indexed) {
    if (i > 0) out.write('\n');
    if (piece.code) {
      final body = piece.text.replaceAll('\u200b', '').replaceFirst(RegExp(r'\n$'), '');
      // Ограда длиннее самого длинного ряда обратных кавычек в коде
      final run = RegExp(r'`+').allMatches(body).fold(0, (n, m) => m[0]!.length > n ? m[0]!.length : n);
      final fence = '`' * (run + 1 > 3 ? run + 1 : 3);
      blocks.add('$fence\n$body\n$fence');
      out.write('\uE010${blocks.length - 1}\uE011');
      continue;
    }
    var from = 0;
    for (final (n, line) in piece.text.split('\n').indexed) {
      if (n > 0) out.write('\n');
      out.write(_line(piece.text, piece.marks, from, from + line.length, 0));
      from += line.length + 1;
    }
  }
  return out
      .toString()
      .replaceAll(RegExp(r'[\u200b\uE000]'), '')
      .replaceAll(RegExp(r'\r\n?|[\u2028\u2029]'), '\n')
      .replaceAll(RegExp(r'\n(?:[^\S\n]*\n){2,}'), '\n\n')
      .replaceFirst(RegExp(r'^(?:[^\S\n]*\n)+'), '')
      .trimRight()
      .replaceAllMapped(RegExp('\uE010(\\d+)\uE011'), (m) => blocks[int.parse(m[1]!)]);
}
