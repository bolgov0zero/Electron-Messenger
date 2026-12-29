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

/* ── статистика пересылки ── */
const day = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
function count(bytes) {
  return dal.run('INSERT INTO gif_stats (day, requests, bytes) VALUES (?, 1, ?) ON CONFLICT (day) DO UPDATE SET requests = gif_stats.requests + 1, bytes = gif_stats.bytes + excluded.bytes',
    day(), bytes).catch(e => console.warn('[GIF] счётчик:', e.message));
}
// Для админки: сегодня, за 30 дней (считая сегодня) и всего
async function stats() {
  const now = new Date(), today = day(now), from = day(new Date(now.getFullYear(), now.getMonth(), now.getDate() - 29));
  const out = { today: { requests: 0, bytes: 0 }, month: { requests: 0, bytes: 0 }, all: { requests: 0, bytes: 0 } };
  for (const row of await dal.all('SELECT day, requests, bytes FROM gif_stats')) {
    for (const [sum, fits] of [[out.today, row.day === today], [out.month, row.day >= from], [out.all, true]]) {
      if (fits) { sum.requests += Number(row.requests); sum.bytes += Number(row.bytes); }
    }
  }
  return out;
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
  if (req.method === 'HEAD') { up.destroy(); count(0); return res.end(); }
  let size = 0;
  const limit = new Transform({ transform(chunk, _, done) { size += chunk.length; done(size > max ? new Error('too large') : null, chunk); } });
  // Оборвалось или приложение ушло — pipeline сам закрывает оба конца; в счётчик идёт то, что успели отдать
  pipeline(up, limit, res, () => count(size));
}

// Только код ответа — для проверки ключа из админки
async function probe(url) {
  const up = await request(url, { method: 'GET', headers: {} });
  up.resume();
  return up.statusCode;
}

/* ── доступен ли Klipy с самого сервера ── */
// Корень каждого адреса: содержимого там нет, поэтому любой ответ значит, что сервис открывается. Ключ не нужен
const HOSTS = { api: 'https://api.klipy.com/', media: 'https://static.klipy.com/' };
function why(e) {
  const code = e.code || e.message;
  if (code === 'ENOTFOUND' || code === 'EAI_AGAIN') return 'адрес не находится (DNS)';
  if (code === 'private address') return 'адрес ведёт во внутреннюю сеть — похоже на блокировку по DNS';
  if (code === 'ECONNREFUSED') return 'соединение отклонено';
  if (code === 'ECONNRESET' || code === 'EPIPE') return 'соединение обрывается';
  if (code === 'timeout' || code === 'ETIMEDOUT' || code === 'ENETUNREACH' || code === 'EHOSTUNREACH') return 'не отвечает';
  if (code === 'redirect') return 'перенаправляет на чужой адрес — похоже на блокировку';
  if (/CERT|SSL|TLS/i.test(code)) return 'подменённый или неверный сертификат';
  return 'нет связи';
}
async function reachOne(url) {
  const from = Date.now();
  let timer;
  try {
    const status = await Promise.race([probe(url), new Promise((_, no) => { timer = setTimeout(() => no(new Error('timeout')), 8000); })]);
    return { ok: status < 500, status, ms: Date.now() - from };
  } catch (e) {
    return { ok: false, error: why(e) };
  } finally { clearTimeout(timer); }
}
async function reach() {
  const [api, media] = await Promise.all([reachOne(HOSTS.api), reachOne(HOSTS.media)]);
  return { api, media };
}

module.exports = { getKey, setKey, isOn, viaServer, setViaServer, sanitize, API, mediaUrl, forward, probe, reach, stats };
