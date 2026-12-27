// Разбор разметки сообщения — те же правила, что в client/src/fmt.js: ```блок кода```, `код`, **жирный**,
// __курсив__, ||секрет||, ссылки.
import 'rich_text.dart';

export 'rich_text.dart' show trimUrl;

class Run {
  const Run(this.text, {this.bold = false, this.italic = false, this.code = false, this.secret = false, this.link, this.underline = false});

  final String text;
  final bool bold, italic, code, secret, underline;
  final String? link;

  @override
  String toString() =>
      'Run($text${bold ? ' b' : ''}${italic ? ' i' : ''}${code ? ' code' : ''}${secret ? ' secret' : ''}${link != null ? ' link' : ''})';
}

/// Часть сообщения: обычный текст (отрезки [runs]) или блок кода ([code]).
class Block {
  const Block.text(this.runs, {this.quote = false}) : code = null;
  const Block.code(String this.code)
      : runs = const [],
        quote = false;

  /// Цитата из разметки бота.
  final bool quote;

  final List<Run> runs;
  final String? code;
}

// Сообщение из одних невидимых знаков (нулевой пробел, брайлевский пробел, hangul filler) считается пустым
final _blank = RegExp(r'^[\s\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180f\u200b-\u200f\u202a-\u202e\u2060-\u206f\u2800\u3164\ufe00-\ufe0f\ufeff\uffa0]*$');

/// Пустые строки в начале и пробелы в конце сообщения не показываются (clean() в fmt.js).
String cleanText(String text) {
  final t = text.replaceFirst(RegExp(r'^(?:[^\S\n]*\n)+'), '').trimRight();
  return _blank.hasMatch(t) ? '' : t;
}

List<Block> parseMessage(String text) {
  final out = <Block>[];
  var last = 0;
  void addText(String part) {
    if (part.trim().isEmpty) return;
    out.add(Block.text(_runs(part.replaceAll(RegExp(r'^\n+|\n+$'), ''))));
  }

  for (final m in fencePattern.allMatches(text)) {
    if (m.start > last) addText(text.substring(last, m.start));
    out.add(Block.code(m[2]!));
    last = m.end;
  }
  if (last < text.length) addText(text.substring(last));
  return out;
}

// Отрезки с одинаковыми признаками
List<Run> _runs(String text) {
  final parsed = parseInline(text);
  final out = <Run>[];
  var from = 0;
  String? linkAt(int i) => parsed.links.where((l) => i >= l.start && i < l.end).firstOrNull?.url;
  for (var i = 1; i <= parsed.text.length; i++) {
    final marks = parsed.marks[from], link = linkAt(from);
    if (i < parsed.text.length && parsed.marks[i] == marks && linkAt(i) == link) continue;
    out.add(Run(parsed.text.substring(from, i),
        bold: marks & Mark.bold != 0, italic: marks & Mark.italic != 0, code: marks & Mark.code != 0, secret: marks & Mark.secret != 0, link: link));
    from = i;
  }
  return out;
}

const _entities = {'&amp;': '&', '&quot;': '"', '&#39;': "'", '&lt;': '<', '&gt;': '>'};
final _entity = RegExp(r'&(?:amp|quot|#39|lt|gt);');
final _tag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)\b([^>]*)>');
final _href = RegExp(r'''\shref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''', caseSensitive: false);

/// Разметка сообщений ботов и вебхуков (botHtml в fmt.js): белый список тегов без атрибутов — b, i, u, code,
/// blockquote, br — и ссылка с адресом http(s). Остальные теги выбрасываются, текст остаётся.
List<Block> parseBot(String html) {
  String decode(String s) => s.replaceAllMapped(_entity, (m) => _entities[m[0]]!);
  final blocks = <Block>[];
  var runs = <Run>[];
  var bold = 0, italic = 0, under = 0, code = 0, quote = 0;
  String? link;
  void flush() {
    // Пустые строки на стыке с цитатой не нужны
    if (runs.any((r) => r.text.trim().isNotEmpty)) blocks.add(Block.text(runs, quote: quote > 0));
    runs = <Run>[];
  }

  void text(String s) {
    if (s.isEmpty) return;
    runs.add(Run(decode(s), bold: bold > 0, italic: italic > 0, underline: under > 0, code: code > 0, link: link));
  }

  var last = 0;
  for (final m in _tag.allMatches(html)) {
    text(html.substring(last, m.start));
    last = m.end;
    final close = m[1] == '/';
    int step(int n) => close ? (n > 0 ? n - 1 : 0) : n + 1;
    switch (m[2]!.toLowerCase()) {
      case 'b':
        bold = step(bold);
      case 'i':
        italic = step(italic);
      case 'u':
        under = step(under);
      case 'code':
        code = step(code);
      case 'br':
        if (!close) text('\n');
      case 'blockquote':
        flush();
        quote = step(quote);
      case 'a':
        if (close) {
          link = null;
        } else {
          final found = _href.firstMatch(m[3]!);
          final url = decode(found?[1] ?? found?[2] ?? found?[3] ?? '').trim();
          if (link == null && RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) link = url;
        }
    }
  }
  text(html.substring(last));
  flush();
  return blocks;
}

/// Разметка бота одним потоком отрезков: для пересылки и цитаты ответа, где блоки не рисуются.
List<Run> botRuns(String html) => [
      for (final (i, block) in parseBot(html).indexed) ...[if (i > 0) const Run('\n'), ...block.runs],
    ];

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
String typingLabel(List<String> names, {required bool withName, Set<String> voice = const {}}) {
  if (names.every(voice.contains)) {
    if (names.length == 1) return withName ? '${names.first} записывает голосовое…' : 'записывает голосовое…';
    return names.length == 2 ? '${names[0]} и ${names[1]} записывают голосовые…' : '${names.first} и ещё ${names.length - 1} записывают голосовые…';
  }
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
  final m = urlPattern.firstMatch(text.replaceAll(fencePattern, ' ').replaceAll(inlineCodePattern, ' '));
  return m == null ? null : trimUrl(m[0]!);
}
