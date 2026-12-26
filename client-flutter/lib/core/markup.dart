// Разбор разметки сообщения — те же правила, что в client/src/fmt.js: ```блок кода```, `код`, **жирный**,
// __курсив__, ||секрет||, ссылки.

class Run {
  const Run(this.text, {this.bold = false, this.italic = false, this.code = false, this.secret = false, this.link});

  final String text;
  final bool bold, italic, code, secret;
  final String? link;

  @override
  String toString() =>
      'Run($text${bold ? ' b' : ''}${italic ? ' i' : ''}${code ? ' code' : ''}${secret ? ' secret' : ''}${link != null ? ' link' : ''})';
}

/// Часть сообщения: обычный текст (отрезки [runs]) или блок кода ([code]).
class Block {
  const Block.text(this.runs) : code = null;
  const Block.code(String this.code) : runs = const [];

  final List<Run> runs;
  final String? code;
}

final _fence = RegExp(r'(`{3,})\n?([\s\S]*?)\n?\1(?!`)');
final _inlineCode = RegExp(r'`([^`\n]+)`');
final _secret = RegExp(r'\|\|(?! )([^|\n]*[^|\n ])\|\|');
final _bold = RegExp(r'\*\*([^*\n]+)\*\*');
final _italic = RegExp(r'(?<![\p{L}\p{N}_])__([^_\n]+)__(?![\p{L}\p{N}_])', unicode: true);
final _url = RegExp(r'https?://[^\s<>"]+');

// Сообщение из одних невидимых знаков (нулевой пробел, брайлевский пробел, hangul filler) считается пустым
final _blank = RegExp(r'^[\s\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180f\u200b-\u200f\u202a-\u202e\u2060-\u206f\u2800\u3164\ufe00-\ufe0f\ufeff\uffa0]*$');

/// Пустые строки в начале и пробелы в конце сообщения не показываются (clean() в fmt.js).
String cleanText(String text) {
  final t = text.replaceFirst(RegExp(r'^(?:[^\S\n]*\n)+'), '').trimRight();
  return _blank.hasMatch(t) ? '' : t;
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

List<Block> parseMessage(String text) {
  final out = <Block>[];
  var last = 0;
  void addText(String part) {
    if (part.trim().isEmpty) return;
    out.add(Block.text(_runs(part.replaceAll(RegExp(r'^\n+|\n+$'), ''))));
  }

  for (final m in _fence.allMatches(text)) {
    if (m.start > last) addText(text.substring(last, m.start));
    out.add(Block.code(m[2]!));
    last = m.end;
  }
  if (last < text.length) addText(text.substring(last));
  return out;
}

typedef _Style = ({bool bold, bool italic, bool secret});

List<Run> _runs(String text) {
  final out = <Run>[];
  var last = 0;
  // Внутри `кода` разметка не действует
  for (final m in _inlineCode.allMatches(text)) {
    _marked(text.substring(last, m.start), (bold: false, italic: false, secret: false), out);
    out.add(Run(m[1]!, code: true));
    last = m.end;
  }
  _marked(text.substring(last), (bold: false, italic: false, secret: false), out);
  return out;
}

void _marked(String text, _Style style, List<Run> out) {
  if (text.isEmpty) return;
  for (final (pattern, next) in <(RegExp, _Style Function(_Style))>[
    (_secret, (s) => (bold: s.bold, italic: s.italic, secret: true)),
    (_bold, (s) => (bold: true, italic: s.italic, secret: s.secret)),
    (_italic, (s) => (bold: s.bold, italic: true, secret: s.secret)),
  ]) {
    final m = pattern.firstMatch(text);
    if (m == null) continue;
    _marked(text.substring(0, m.start), style, out);
    _marked(m[1]!, next(style), out);
    _marked(text.substring(m.end), style, out);
    return;
  }
  var last = 0;
  for (final m in _url.allMatches(text)) {
    final url = trimUrl(m[0]!);
    if (m.start > last) out.add(Run(text.substring(last, m.start), bold: style.bold, italic: style.italic, secret: style.secret));
    out.add(Run(url, bold: style.bold, italic: style.italic, secret: style.secret, link: url));
    last = m.start + url.length;
  }
  if (last < text.length) out.add(Run(text.substring(last), bold: style.bold, italic: style.italic, secret: style.secret));
}

/// Только эмодзи (до 12 знаков): такое сообщение крупно и без пузыря (isEmojiOnly).
bool isEmojiOnly(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 12) return false;
  // Анализатор не знает свойства Unicode в регулярных выражениях — они поддерживаются
  // ignore: valid_regexps
  return RegExp(r'^(?:\p{Extended_Pictographic}|\p{Emoji_Component}|\uFE0F|\u200D|\s)+$', unicode: true).hasMatch(t) &&
      // ignore: valid_regexps
      RegExp(r'\p{Extended_Pictographic}|\p{Regional_Indicator}|\u20E3', unicode: true).hasMatch(t);
}

const _months = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];

/// Подпись плашки даты (fmtDate).
String dayLabel(DateTime day, {DateTime? now}) {
  now ??= DateTime.now();
  bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  if (same(day, now)) return 'Сегодня';
  if (same(day, DateTime(now.year, now.month, now.day - 1))) return 'Вчера';
  return '${day.day} ${_months[day.month - 1]}';
}

/// «Был в сети …» (formatLastSeen).
String lastSeenText(int? seconds, {DateTime? now}) {
  if (seconds == null || seconds == 0) return 'Был в сети';
  now ??= DateTime.now();
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  final diff = now.difference(d);
  if (diff.inSeconds < 60) return 'Был в сети только что';
  if (diff.inMinutes < 60) return 'Был в сети ${diff.inMinutes} мин. назад';
  if (diff.inHours < 24) return 'Был в сети ${diff.inHours} ч. назад';
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(d.hour)}:${two(d.minute)}';
  final today = DateTime(now.year, now.month, now.day), day = DateTime(d.year, d.month, d.day);
  final days = today.difference(day).inDays;
  if (days == 0) return 'Был в сети сегодня в $time';
  if (days == 1) return 'Был в сети вчера в $time';
  if (days < 7) return 'Был в сети в ${const ['понедельник', 'вторник', 'среду', 'четверг', 'пятницу', 'субботу', 'воскресенье'][d.weekday - 1]} в $time';
  const short = ['янв.', 'февр.', 'мар.', 'апр.', 'мая', 'июн.', 'июл.', 'авг.', 'сент.', 'окт.', 'нояб.', 'дек.'];
  return 'Был в сети ${d.day} ${short[d.month - 1]} ${d.year} г.';
}

/// «печатает…» (typingLabel).
String typingLabel(List<String> names, {required bool withName}) {
  if (names.length == 1) return withName ? '${names.first} печатает…' : 'печатает…';
  if (names.length == 2) return '${names[0]} и ${names[1]} печатают…';
  return '${names.first} и ещё ${names.length - 1} печатают…';
}

String membersLabel(int n) {
  final a = n % 10, b = n % 100;
  return '$n ${a == 1 && b != 11 ? 'участник' : a >= 2 && a <= 4 && (b < 12 || b > 14) ? 'участника' : 'участников'}';
}

/// Разрезает текст по упоминаниям «@Имя» из [names]; у куска с упоминанием [name] — то самое имя.
List<({String text, String? name})> splitMentions(String text, Iterable<String> names) {
  if (!text.contains('@') || names.isEmpty) return [(text: text, name: null)];
  // Длинные имена раньше коротких: имя вставляется целиком, вместе с пробелами
  final sorted = names.where((n) => n.isNotEmpty).toList()..sort((a, b) => b.length.compareTo(a.length));
  final pattern = RegExp('@(${sorted.map(RegExp.escape).join('|')})(?![A-Za-z0-9_а-яёА-ЯЁ])');
  final out = <({String text, String? name})>[];
  var last = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > last) out.add((text: text.substring(last, m.start), name: null));
    out.add((text: m[0]!, name: m[1]));
    last = m.end;
  }
  if (last < text.length) out.add((text: text.substring(last), name: null));
  return out;
}

/// Слова поискового запроса, которые подсвечиваются (от двух букв).
List<String> searchTerms(String query) =>
    query.trim().length < 2 ? const [] : [for (final t in query.trim().toLowerCase().split(RegExp(r'\s+'))) if (t.length >= 2) t];

/// Разрезает текст на найденное и остальное.
List<({String text, bool found})> splitTerms(String text, List<String> terms) {
  if (terms.isEmpty) return [(text: text, found: false)];
  final pattern = RegExp(terms.map(RegExp.escape).join('|'), caseSensitive: false, unicode: true);
  final out = <({String text, bool found})>[];
  var last = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > last) out.add((text: text.substring(last, m.start), found: false));
    out.add((text: m[0]!, found: true));
    last = m.end;
  }
  if (last < text.length) out.add((text: text.substring(last), found: false));
  return out;
}

/// Первая ссылка в тексте, кроме тех, что внутри кода (firstUrl в fmt.js).
String? firstUrl(String text) {
  final m = _url.firstMatch(text.replaceAll(_fence, ' ').replaceAll(_inlineCode, ' '));
  return m == null ? null : trimUrl(m[0]!);
}
