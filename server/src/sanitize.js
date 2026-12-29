// Сообщения ботов — единственные, что клиенты вставляют в страницу как разметку (без экранирования).
// Поэтому всё, что объявлено «ботовым», проходит белый список тегов здесь: при приёме (вебхук) и при каждой
// выдаче (история, рассылка, поиск) — так прикрыты и старые записи в базе, и клиенты, которые ещё не обновились.

// b, i, u, blockquote, br, code (без атрибутов) и a (только href http/https)
//
// Разрешённые теги прячем за маркер, ВСЁ остальное экранируем целиком.
// Раньше вырезались только полные теги, а незакрытый (`<img src=x onerror=...`
// без `>`) проходил насквозь: браузер достраивал его закрывающей разметкой
// страницы, обработчик попадал в атрибуты и срабатывал.
const SAFE_HREF = /^https?:\/\//i;
const ENTITIES = { '&amp;': '&', '&quot;': '"', '&#39;': "'", '&lt;': '<', '&gt;': '>' };
const escapeAttr = v => v.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/'/g, '&#39;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

function sanitizeHtml(input, max = 4096) {
  const allowed = new Set(['b', 'i', 'u', 'blockquote', 'br', 'code']);
  const kept = [];
  let openLinks = 0;
  const hold = s => { kept.push(s); return `\x00${kept.length - 1}\x00`; };
  // \x00 — служебный маркер, во входных данных его быть не должно
  const marked = String(input || '').replace(/\x00/g, '').slice(0, max)
    .replace(/<(\/?)([a-zA-Z][a-zA-Z0-9]*)\b([^>]*)>/g, (_, slash, tag, attrs) => {
      const t = tag.toLowerCase();
      if (t === 'a') {
        if (slash) {
          if (!openLinks) return '';
          openLinks--;
          return hold('</a>');
        }
        const m = attrs.match(/\shref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i);
        // Уже очищенная ссылка приходит с &amp; — разворачиваем, иначе повторная очистка испортит адрес
        const href = (m ? (m[1] ?? m[2] ?? m[3] ?? '') : '').replace(/&(?:amp|quot|#39|lt|gt);/g, e => ENTITIES[e]).trim();
        // вложенные ссылки не открываем: закроется первая, и её </a> окажется парным
        if (openLinks || !SAFE_HREF.test(href)) return '';
        openLinks++;
        return hold(`<a href="${escapeAttr(href)}" target="_blank" rel="noopener noreferrer">`);
      }
      if (!allowed.has(t)) return '';
      return hold(slash ? `</${t}>` : (t === 'br' ? '<br>' : `<${t}>`));
    });
  // Уцелевшие «<» и «>» — это обрывки тегов, они должны стать текстом
  const out = marked
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/\x00(\d+)\x00/g, (_, i) => kept[Number(i)] ?? '')
    // Пробелы у переноса и блочных тегов не выводятся, как в HTML
    .replace(/ ?(<br>) ?/g, '$1')
    // Одна перенос строки у границы цитаты уходит в блочную границу, как в Telegram
    .replace(/\n(<blockquote>)/g, '$1')
    .replace(/(<\/blockquote>)\n/g, '$1')
    .trim();
  // Незакрытая ссылка не должна растягиваться на весь остаток сообщения
  return out + '</a>'.repeat(openLinks);
}

// Приводит готовое к выдаче сообщение к безопасному виду. Системные сообщения клиенты экранируют сами
// в пузыре, но в цитате ответа на них текст вставляется как ботовый — поэтому цитату чистим и для них.
const LIMIT = 65536;   // уже очищенный текст длиннее исходного (экранирование), обрезать его нельзя
function safeMessage(m) {
  // Пометка записи о звонке уходит приложениям разобранной: call: { video, group, result, duration }
  if (m.call_info !== undefined) { if (!m.deleted && m.call_info) m.call = require('./callnote').parse(m.call_info) || undefined; delete m.call_info; }
  // У удалённых прежними версиями в базе остались пересылка и превью: наружу их не отдаём
  if (m.deleted) { m.forward_data = null; m.link_preview = null; m.reply_quote = null; }
  if (m.sender_is_bot && m.sender_username !== '__system__' && m.text) m.text = sanitizeHtml(m.text, LIMIT);
  if (m.reply_sender_is_bot && m.reply_text) m.reply_text = sanitizeHtml(m.reply_text, LIMIT);
  safeForward(m.forward_data);
  const attach = require('./attach');
  if (m.attachment) m.attachment = attach.safe(m.attachment);
  if (m.reply_attachment) m.reply_attachment = attach.safe(m.reply_attachment);
  return m;
}

// Пересылка: «ботовый» признак мог прислать кто угодно (раньше сервер брал его из запроса клиента)
function safeForward(fd) {
  if (fd && fd.is_bot && fd.text) fd.text = sanitizeHtml(fd.text, LIMIT);
  if (fd && fd.attachment) fd.attachment = require('./attach').safe(fd.attachment);
  return fd;
}

module.exports = { sanitizeHtml, safeMessage, safeForward };
