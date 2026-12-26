'use strict';
// Несколько вложений в одном сообщении. Первое лежит в самом attachment, остальные — в attachment.more (массив до 9).
// Так старые клиенты и все места сервера, читающие attachment.url, видят первое вложение и не ломаются.
const fs = require('fs');
const path = require('path');
const dal = require('./dal');

const DB_PATH = process.env.DB_PATH || path.join(__dirname, '..', '..', 'chat_db', 'chat.db');
const FILES_DIR = path.join(path.dirname(DB_PATH), 'files');
const MAX_MORE = 9;
const URL_RE = /^\/files\/[\w.\-]+$/;
const str = (v, n) => (typeof v === 'string' ? v.slice(0, n) : '');

function cleanItem(a) {
  if (!a || typeof a !== 'object' || typeof a.url !== 'string' || !URL_RE.test(a.url) || a.gif !== undefined || a.enc) return null;
  const o = { url: a.url, name: str(a.name, 200) || 'file', mime: str(a.mime, 100), size: Math.max(0, Math.floor(Number(a.size)) || 0) };
  if (typeof a.thumb === 'string' && URL_RE.test(a.thumb)) o.thumb = a.thumb;
  if (Number(a.width) > 0 && Number(a.height) > 0) { o.width = Math.floor(Number(a.width)); o.height = Math.floor(Number(a.height)); }
  return o;
}
// Голосовое сообщение: аудиофайл с длительностью и огибающей громкости (до 64 столбиков 0..31) для волны в пузыре
const VOICE_MAX_SEC = 600;
const VOICE_MIME_RE = /^audio\/(webm|ogg|mp4)$/;
function cleanVoice(att) {
  const v = att && att.voice;
  if (!v || typeof v !== 'object' || typeof att.url !== 'string' || !URL_RE.test(att.url) || att.enc || att.gif !== undefined) return null;
  const mime = typeof att.mime === 'string' ? att.mime.split(';')[0].trim().toLowerCase() : '';
  if (!VOICE_MIME_RE.test(mime)) return null;
  const dur = Math.min(VOICE_MAX_SEC, Math.max(1, Math.round(Number(v.dur)) || 1));
  const wave = (Array.isArray(v.wave) ? v.wave : []).slice(0, 64).map(n => Math.min(31, Math.max(0, Math.round(Number(n)) || 0)));
  return { url: att.url, name: 'voice', mime, size: Math.max(0, Math.floor(Number(att.size)) || 0), voice: { dur, wave } };
}
// Поля вложения, которые клиенты вставляют в разметку. Адрес — только свой файл без знаков, которыми можно
// выйти из атрибута; остальное — ожидаемых типов. Применяется при приёме и при каждой выдаче (и к старым записям).
const SAFE_URL = /^\/files\/(?!.*\.\.)[^"'<>`\\\s?#\/]+$/;
function safe(att) {
  if (!att || typeof att !== 'object' || Array.isArray(att)) return null;
  const o = { ...att };
  for (const k of ['url', 'thumb']) if (o[k] != null && !(typeof o[k] === 'string' && SAFE_URL.test(o[k]))) delete o[k];
  for (const k of ['size', 'width', 'height']) if (o[k] != null && !Number.isFinite(o[k])) { if (Number.isFinite(Number(o[k]))) o[k] = Number(o[k]); else delete o[k]; }
  for (const k of ['name', 'fiv']) if (o[k] != null && typeof o[k] !== 'string') delete o[k];
  if (o.mime != null && !(typeof o.mime === 'string' && /^[\w.+\/;=\- ]*$/.test(o.mime))) o.mime = '';
  if (o.voice != null) o.voice = { dur: Number(o.voice.dur) || 1, wave: (Array.isArray(o.voice.wave) ? o.voice.wave : []).slice(0, 64).map(n => Number(n) || 0) };
  if (o.gif != null && Object.values(o.gif).some(v => typeof v === 'string' && v !== o.gif.title && /["'<>`\\\s]/.test(v))) delete o.gif;
  if (o.more != null) o.more = (Array.isArray(o.more) ? o.more : []).map(safe).filter(x => x && (x.url || x.expired || x.unavailable));
  return o;
}

// Вложение от клиента: лишнее в more отбрасываем
function sanitize(att) {
  if (att && typeof att === 'object' && att.voice === undefined && att.gif === undefined && !att.enc) {
    // Файл без допустимого адреса — не вложение (пересылка стёртого файла адреса не несёт и проходит)
    if (att.url != null && !(typeof att.url === 'string' && SAFE_URL.test(att.url))) return null;
    att = safe(att);
  }
  if (att && typeof att === 'object' && att.voice !== undefined) return cleanVoice(att);
  if (!att || typeof att !== 'object' || !('more' in att)) return att;
  const { more, ...rest } = att;
  if (att.gif !== undefined || att.enc) return rest;
  const clean = (Array.isArray(more) ? more : []).slice(0, MAX_MORE).map(cleanItem).filter(Boolean);
  return clean.length ? { ...rest, more: clean } : rest;
}
// Все вложения сообщения по порядку (первое без more)
function list(att) {
  if (!att || typeof att !== 'object') return [];
  const { more, ...first } = att;
  return [first, ...(Array.isArray(more) ? more : [])];
}
// Превью ленты (имя_p.webp) делается при первом просмотре и удаляется вместе с файлом
const previewOf = u => (typeof u === 'string' && /\.(jpe?g|png|webp)$/i.test(u)) ? u.replace(/\.[^.\/]*$/, '') + '_p.webp' : null;
const urls = att => list(att).flatMap(a => [a.url, a.thumb, previewOf(a.url)]).filter(u => typeof u === 'string' && u);
// Помечает недоступные (стёртые с диска) файлы
function markExpired(att) {
  if (!att) return att;
  att = safe(att);
  if (!att) return att;
  const gone = a => a.url && !fs.existsSync(path.join(FILES_DIR, path.basename(a.url)));
  const out = gone(att) ? { ...att, expired: true } : { ...att };
  if (Array.isArray(att.more)) out.more = att.more.map(a => (gone(a) ? { ...a, expired: true } : a));
  return out;
}
// Удаляет файлы сообщения, на которые больше никто не ссылается (другие сообщения, пересылки)
async function release(att, exceptMsgId) {
  for (const a of list(att)) {
    if (!a.url) continue;
    const fname = path.basename(a.url);
    const refs = (await dal.get("SELECT COUNT(*) c FROM messages WHERE id != ? AND deleted = 0 AND (attachment LIKE ? OR forward_data LIKE ?)", exceptMsgId || 0, `%${fname}%`, `%${fname}%`)).c;
    if (refs) continue;
    [a.url, a.thumb, previewOf(a.url)].forEach(u => { if (u) { try { fs.unlinkSync(path.join(FILES_DIR, path.basename(u))); } catch {} } });
  } ;
}
// Удаляет все файлы без проверки ссылок (чат удалён целиком)
function purge(att) {
  urls(att).forEach(u => { const p = path.join(FILES_DIR, path.basename(u)); try { if (fs.existsSync(p)) fs.unlinkSync(p); } catch {} });
}
module.exports = { MAX_MORE, safe, sanitize, list, urls, markExpired, release, purge };
