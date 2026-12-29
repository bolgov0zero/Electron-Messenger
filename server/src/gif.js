// GIF из Klipy (модуль «gif»). Файлов на нашем сервере нет: в сообщении хранится только ссылка на ролик у Klipy и его
// описание. Сервер хранит ключ API (его вводит администратор), отдаёт его клиентам включённого модуля и проверяет
// вложение: чужого в сообщение не положить, только адреса Klipy и только в обычных чатах.
//
// Обычно запросы и картинки идут с устройства прямо в Klipy. Администратор может включить «GIF через сервер» — для сетей,
// где Klipy закрыт (пересылка через свой сервер требует разрешения Klipy). Тогда сервер пересылает поиск и картинки,
// передаёт заголовки приложения как есть, адрес пользователя не сообщает и копий у себя не хранит.
const http = require('http');
const https = require('https');
const { pipeline, Transform } = require('stream');
const dal = require('./dal');
const { safeLookup } = require('./linkprev');

const KEY = 'gif_klipy_key';
const VIA = 'gif_via_server';
const getKey = async () => (await dal.get('SELECT value FROM settings WHERE key = ?', KEY))?.value || '';
async function setKey(v) {
  if (!v) await dal.run('DELETE FROM settings WHERE key = ?', KEY);
  else await dal.run('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', KEY, v);
}
const viaServer = async () => (await dal.get('SELECT value FROM settings WHERE key = ?', VIA))?.value === '1';
async function setViaServer(on) {
  if (!on) await dal.run('DELETE FROM settings WHERE key = ?', VIA);
  else await dal.run('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', VIA, '1');
}
const isOn = async () => !!(await dal.get("SELECT enabled FROM modules WHERE key = 'gif'"))?.enabled && !!(await getKey());

// Ссылка допустима, если это https-адрес на домене klipy.com (или его поддомене), без лишнего
function klipyUrl(u) {
  if (typeof u !== 'string' || u.length > 600) return null;
  try {
    const x = new URL(u);
    if (x.protocol !== 'https:' || x.username || x.password) return null;
    if (x.hostname !== 'klipy.com' && !x.hostname.endsWith('.klipy.com')) return null;
    return x.toString();
  } catch { return null; }
}
const str = (v, n) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n) : '');
const dim = v => { const n = Math.round(Number(v)); return n > 0 && n < 4000 ? n : 0; };

// Вложение-GIF из присланного клиентом. null, если это не GIF или он некорректен.
function sanitize(att) {
  const g = att && typeof att === 'object' ? att.gif : null;
  if (!g || typeof g !== 'object') return null;
  const mp4 = klipyUrl(g.mp4), webp = klipyUrl(g.webp), jpg = klipyUrl(g.jpg);
  const slug = str(g.slug, 120);
  if (!slug || (!mp4 && !webp)) return null;
  const title = str(g.title, 120);
  return {
    mime: 'image/gif', name: title || 'GIF',
    gif: { provider: 'klipy', slug, title, w: dim(g.w) || 320, h: dim(g.h) || 240, mp4, webp, jpg },
  };
}

/* ── пересылка ── */
const API = 'https://api.klipy.com/api/v1/';
// Только для тестов: вместо настоящих адресов Klipy ходить на подставной сервер
const testOrigin = () => process.env.KLIPY_TEST_ORIGIN || '';
// Что прислало приложение, то и уходит в Klipy. Cookie, вход на наш сервер, Referer и адрес пользователя — нет
const PASS_UP = ['user-agent', 'accept', 'accept-language', 'sec-ch-ua', 'sec-ch-ua-mobile', 'sec-ch-ua-platform'];
const PASS_DOWN = ['content-type', 'content-length', 'content-range', 'accept-ranges', 'last-modified', 'etag'];
const MAX_API = 5 * 1024 * 1024, MAX_MEDIA = 40 * 1024 * 1024;

// Запрос в Klipy. Перенаправления — только внутри klipy.com. Ответ отдаётся потоком
function request(url, { method, headers, body }, depth = 0) {
  return new Promise((resolve, reject) => {
    let u = new URL(url);
    if (testOrigin()) u = new URL(u.pathname + u.search, testOrigin());
    const req = (u.protocol === 'https:' ? https : http).request(u, { method, headers, timeout: 15000, ...(testOrigin() ? {} : { lookup: safeLookup }) }, res => {
      const to = res.statusCode >= 300 && res.statusCode < 400 && res.headers.location;
      if (!to) return resolve(res);
      res.resume();
      let next = null;
      try { next = mediaUrl(new URL(to, url).toString()); } catch {}
      if (!next || depth >= 2 || method !== 'GET') return reject(new Error('redirect'));
      request(next, { method, headers, body }, depth + 1).then(resolve, reject);
    });
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.on('error', reject);
    req.end(body);
  });
}

// Адрес картинки, который сервер согласен забрать: https на klipy.com, без своего порта
function mediaUrl(u) {
  const ok = klipyUrl(u);
  return ok && !new URL(ok).port ? ok : null;
}

async function forward(req, res, url, { media = false, body } = {}) {
  const headers = { 'accept-encoding': 'identity' };   // без сжатия: размер и куски файла должны совпадать с настоящими
  for (const h of PASS_UP) if (req.headers[h]) headers[h] = req.headers[h];
  if (media && req.headers.range) headers.range = req.headers.range;
  if (body) Object.assign(headers, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
  let up;
  try { up = await request(url, { method: req.method, headers, body }); }
  catch (e) {
    console.warn('[GIF] нет связи с Klipy:', e.message);
    return res.status(502).json({ error: 'Сервер не смог связаться с Klipy' });
  }
  const max = media ? MAX_MEDIA : MAX_API;
  if (media && ![200, 206].includes(up.statusCode)) { up.resume(); return res.status(up.statusCode === 404 ? 404 : 502).end(); }
  // Картинкой может быть только картинка или ролик: страницу с нашего адреса отдавать нельзя
  if (media && !/^(image|video)\/(?!svg)/i.test(up.headers['content-type'] || '')) { up.resume(); return res.status(502).end(); }
  if (Number(up.headers['content-length']) > max) { up.destroy(); return res.status(502).end(); }
  res.status(up.statusCode);
  for (const h of PASS_DOWN) if (up.headers[h]) res.setHeader(h, up.headers[h]);
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Content-Security-Policy', "default-src 'none'; sandbox");
  // Копии на сервере не храним; кэш у самого приложения — как при загрузке напрямую
  res.setHeader('Cache-Control', media ? 'private, max-age=604800' : 'no-store');
  if (req.method === 'HEAD') { up.destroy(); return res.end(); }
  let size = 0;
  const limit = new Transform({ transform(chunk, _, done) { size += chunk.length; done(size > max ? new Error('too large') : null, chunk); } });
  pipeline(up, limit, res, () => {});   // оборвалось или приложение ушло — pipeline сам закрывает оба конца
}

// Только код ответа — для проверки ключа из админки
async function probe(url) {
  const up = await request(url, { method: 'GET', headers: {} });
  up.resume();
  return up.statusCode;
}

module.exports = { getKey, setKey, isOn, viaServer, setViaServer, sanitize, API, mediaUrl, forward, probe };
