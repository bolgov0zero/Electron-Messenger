// Правила списка чатов один в один с client/src/app.js и fmt.js: инициалы, цвет аватарки, время, подпись.
import 'flag.dart';

/// initials() из app.js.
String initials(String name) {
  final s = name.trim();
  final letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
  final out = s.split(RegExp(r'\s+')).map((w) => letter.firstMatch(w)?.group(0) ?? '').where((c) => c.isNotEmpty).take(2).join();
  if (out.isNotEmpty) return out.toUpperCase();
  return s.isEmpty ? '?' : String.fromCharCode(s.runes.first);
}

/// Цвет аватарки: 0…3 — av-blue, av-green, av-purple, av-orange; 'tag-N' — по тегу человека (senderNameClass).
String avatarColorName(int id, String? tag) {
  final t = (tag ?? '').trim().toLowerCase();
  if (t.isEmpty) return const ['blue', 'green', 'purple', 'orange'][id % 4];
  var h = 2166136261; // FNV-1a
  for (final c in t.runes) {
    h = ((h ^ c) * 16777619) & 0xffffffff;
  }
  return 'tag-${h % 14 + 1}';
}

/// fmtChatListTime().
String listTime(int seconds, {DateTime? now}) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  now ??= DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  if (d.year == now.year && d.month == now.month && d.day == now.day) return '${two(d.hour)}:${two(d.minute)}';
  if (now.difference(d).inDays < 7) return const ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'][d.weekday - 1];
  return '${two(d.day)}.${two(d.month)}.${two(d.year % 100)}';
}

final _fence = RegExp(r'(`{3,})\n?([\s\S]*?)\n?\1(?!`)');
final _bold = RegExp(r'\*\*([^*\n]+)\*\*');
final _italic = RegExp(r'(^|[^\p{L}\p{N}_])__([^_\n]+)__(?![\p{L}\p{N}_])', unicode: true);
final _secret = RegExp(r'\|\|(?! )([^|\n]*[^|\n ])\|\|');
const _dots = ['⠶', '⠖', '⠲', '⠦', '⠴', '⠢', '⠒', '⠔', '⠐', '⠠'];

/// Ряд брайлевских точек вместо секрета: тот же набор, что в fmt.js, для того же текста.
String maskSecret(String text) {
  var h = 7;
  for (final c in text.runes) {
    h = (h * 31 + c) & 0xffffffff;
  }
  final out = StringBuffer();
  for (var i = 0, n = 3 + text.length % 4; i < n; i++) {
    // В JavaScript умножение идёт в числах с плавающей точкой — повторяем с тем же округлением
    h = ((h * 1103515245.0 + 12345) % 4294967296).toInt();
    out.write(_dots[(h >> 16) % _dots.length]);
  }
  return out.toString();
}

/// Fmt.plain(): без блоков кода и знаков разметки, секрет — точками.
String plainText(String text) => text
    .replaceAll(_fence, '[код]')
    .replaceAllMapped(_secret, (m) => maskSecret(m[1]!))
    .replaceAllMapped(_bold, (m) => m[1]!)
    .replaceAllMapped(_italic, (m) => '${m[1]}${m[2]}')
    .replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) => m[1]!);

final _tags = RegExp(r'<[^>]*>');
const _entities = {'&amp;': '&', '&quot;': '"', '&#39;': "'", '&lt;': '<', '&gt;': '>'};

/// Текст там, где разметка не рисуется (строка списка, закреп, уведомление, плашка ответа): без знаков
/// разметки и тегов ботов. Знаки, которые сервер у ботов заменил на &lt; и подобные, возвращаются.
String bareText(String text) => plainText(text).replaceAll(_tags, '').replaceAllMapped(RegExp(r'&(?:amp|quot|#39|lt|gt);'), (m) => _entities[m[0]]!);

String _attachmentLabel(Map a, {bool voice = true}) {
  if (a['gif'] != null && a['gif'] != false) return '🖼 GIF';
  if (voice && a['voice'] != null && a['voice'] != false) return '🎤 Голосовое сообщение';
  final more = a['more'] as List?;
  if (more != null && more.isNotEmpty) return '🖼 Вложений: ${more.length + 1}';
  final mime = a['mime'] as String? ?? '';
  if (mime.startsWith('image/')) return '🖼 Изображение';
  if (mime.startsWith('video/')) return '🎬 Видео';
  return '📎 ${a['name'] ?? 'Файл'}';
}

/// Текст сообщения для уведомления: без разметки, у пустого — подпись вложения.
String alertText(Map<String, dynamic> message) {
  final text = bareText(message['text'] as String? ?? '');
  if (text.isNotEmpty) return text;
  final attachment = message['attachment'];
  return attachment is Map ? _attachmentLabel(attachment) : '';
}

/// Текст последнего сообщения для строки списка (не длиннее 40 знаков, как в renderChatRow).
String previewText(Map<String, dynamic>? message) {
  if (message == null) return 'Нет сообщений';
  if (flag(message['deleted'])) return 'Сообщение удалено';
  var text = bareText(message['text'] as String? ?? '');
  if (text.isEmpty) {
    final forward = message['forward_data'], attachment = message['attachment'];
    if (forward is Map) {
      final t = bareText(forward['text'] as String? ?? '');
      final a = forward['attachment'];
      text = 'Переслано: ${t.isNotEmpty ? t : a is Map ? _attachmentLabel(a, voice: false) : 'сообщение'}';
    } else if (attachment is Map) {
      text = _attachmentLabel(attachment);
    }
  }
  // Переносы строк в одной строке списка выглядят пробелами
  text = text.replaceAll(RegExp(r'\s*\n\s*'), ' ');
  return text.length > 40 ? '${text.substring(0, 40)}…' : text;
}

/// Токен из ссылки на звонок этого сервера (/k/…): такая ссылка открывается звонком, а не браузером.
String? callLinkToken(String url, String siteUrl) {
  final uri = Uri.tryParse(url), site = Uri.tryParse(siteUrl);
  if (uri == null || site == null || !uri.hasScheme || uri.scheme != site.scheme || uri.host != site.host || uri.port != site.port) return null;
  return RegExp(r'^/k/([\w-]{16,100})/?$').firstMatch(uri.path)?.group(1);
}

/// Адрес из «Открыть в приложении» на странице звонка: electron-messenger://call?u=<адрес страницы>.
String? deepLinkTarget(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'electron-messenger' || uri.host != 'call') return null;
  final target = uri.queryParameters['u'];
  return target == null || target.isEmpty ? null : target;
}

/// Ссылка на переписку: electron-messenger://chat/<номер чата>?server=<адрес сервера>&msg=<номер сообщения>.
/// Адрес и сообщение не обязательны: без адреса открывается чат текущей учётной записи.
({int chat, String? server, int? message})? chatLinkTarget(String link) {
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'electron-messenger' || uri.host != 'chat' || uri.pathSegments.isEmpty) return null;
  final chat = int.tryParse(uri.pathSegments.first);
  if (chat == null || chat <= 0) return null;
  final server = uri.queryParameters['server'];
  return (chat: chat, server: server == null || server.isEmpty ? null : server, message: int.tryParse(uri.queryParameters['msg'] ?? ''));
}

/// Тот ли это сервер: [wanted] — адрес целиком или только «узел[:порт]».
bool sameServer(String siteUrl, String wanted) {
  final site = Uri.tryParse(siteUrl), other = Uri.tryParse(wanted.contains('://') ? wanted : 'https://$wanted');
  if (site == null || other == null || site.host.isEmpty) return false;
  final port = other.hasPort ? other.port : null;
  return site.host.toLowerCase() == other.host.toLowerCase() && (port == null || site.port == port);
}

/// Содержимое server.cfg: порт в имени файла отделяется дефисом, потому что двоеточие там недопустимо.
String? presetServerAddress(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final m = RegExp(r'^(.+)-(\d{2,5})$').firstMatch(text);
  return m == null ? text : '${m[1]}:${m[2]}';
}

const _mediaMonths = ['Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'];
const _ofMonth = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];

/// Заголовок месяца во вкладках «Медиа», «Файлы», «Ссылки».
String mediaMonth(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${_mediaMonths[d.month - 1]} ${d.year}';
}

/// «сегодня, 14:05», «3 марта, 14:05», для прошлых лет — с годом (cmWhen).
String mediaWhen(int seconds, {DateTime? now}) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000), today = now ?? DateTime.now();
  final time = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == today.year && d.month == today.month && d.day == today.day) return 'сегодня, $time';
  return '${d.day} ${_ofMonth[d.month - 1]}${d.year == today.year ? '' : ' ${d.year} г.'}, $time';
}

/// Размер файла в тех же вкладках (cmSize).
String mediaSize(int bytes) => bytes <= 0
    ? ''
    : bytes < 1024
        ? '$bytes Б'
        : bytes < 1048576
            ? '${(bytes / 1024).round()} КБ'
            : '${(bytes / 1048576).toStringAsFixed(1)} МБ';
