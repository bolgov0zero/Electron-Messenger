const http = require('http');
const express = require('express');
require('./asyncsafe');
// Задачи запуска, которые обращаются к базе: выполняются после dal.init(), до открытия порта
const boot = [];
const dal = require('./dal');
// На время перевода на асинхронный слой данных: забытый await или сбой запроса
// пишется в журнал, а не роняет весь сервер
process.on('unhandledRejection', e => console.error('[Необработанная ошибка]', e));
const path = require('path');
const fs = require('fs');

const DB_PATH = process.env.DB_PATH || path.join(__dirname, '..', '..', 'chat_db', 'chat.db');
const FILES_DIR = path.join(path.dirname(DB_PATH), 'files');

const app = express();
// Express 4 не ловит отказы async-обработчиков: при ошибке БД запрос висел без ответа. Ловим здесь и отвечаем 500
const ExpressLayer = require('express/lib/router/layer');
ExpressLayer.prototype.handle_request = function (req, res, next) {
  const fn = this.handle;
  if (fn.length > 3) return next();
  try {
    const r = fn(req, res, next);
    if (r && typeof r.catch === 'function') r.catch(e => {
      console.warn('[Express] необработанная ошибка', req.method, req.originalUrl, e && e.message);
      if (!res.headersSent) res.status(500).json({ error: 'Internal error' });
    });
  } catch (e) { next(e); }
};
// Доверяем первому прокси (nginx): req.ip берётся из X-Forwarded-For корректно,
// а не из самодельного разбора заголовка, который можно подделать
app.set('trust proxy', require('./netutil').trust);
app.use((req, _res, next) => { require('./netutil').proxyHint(req); next(); });
const server = http.createServer(app);

app.use((req, res, next) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET,POST,PUT,PATCH,DELETE,OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type,Authorization');
  if (req.method === 'OPTIONS') return res.sendStatus(204);
  next();
});

// Для всех ответов: не отдавать чужим сайтам полный адрес страницы и выключить возможности браузера, которыми клиенты не пользуются
app.use((req, res, next) => {
  res.setHeader('Referrer-Policy', 'strict-origin-when-cross-origin');
  // Микрофон, геолокация и платежи: только сам сайт, адрес указан явно (так проверяют сканеры); клиенты ими не пользуются
  const ph = String(req.headers.host || '').replace(/[^\w.:\-\[\]]/g, '');
  const own = ph ? `(self "${req.protocol}://${ph}")` : '(self)';
  res.setHeader('Permissions-Policy', `camera=${own}, microphone=${own}, geolocation=${own}, payment=${own}, usb=(), display-capture=${own}, serial=(), bluetooth=()`);
  next();
});
// Защитные заголовки страниц (админка, веб-клиент, мобильный клиент, страница гостя): их нельзя встроить в чужой сайт, а скрипты,
// внешние адреса и подключения ограничены. Политика мягкая: inline-скрипты и стили разрешены, потому что клиенты на них построены
const PAGE_PATH = /^\/(admin|chat|m|g|k|notify)(\/|$)/;
app.use(async (req, res, next) => {
  if (!PAGE_PATH.test(req.path)) return next();
  const host = String(req.headers.host || '').replace(/[^\w.:\-\[\]]/g, '');
  // Картинки и видео: в админке только свои файлы. В остальных страницах ещё GIF с Klipy: gif.js пропускает только *.klipy.com.
  // Превью ссылок (/lp), аватарки и вложения федерации сервер хранит у себя, поэтому внешних адресов больше не нужно
  const isAdmin = /^\/admin(\/|$)/.test(req.path);
  // Скрипты админки, веб-клиента, мобильной версии и страницы гостя без встроенного кода
  const noInlineScripts = isAdmin || /^\/(chat|g|k|m|notify)(\/|$)/.test(req.path);
  const imgSrc = isAdmin ? "img-src 'self' data: blob:" : "img-src 'self' data: blob: https://*.klipy.com";
  const mediaSrc = isAdmin ? "media-src 'self' blob:" : "media-src 'self' data: blob: https://*.klipy.com";
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Content-Security-Policy', [
    "default-src 'self'",
    noInlineScripts ? "script-src 'self' 'wasm-unsafe-eval' blob:" : "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' blob:",
    "style-src 'self' 'unsafe-inline'",
    "font-src 'self' data:",
    imgSrc,
    mediaSrc,
    `connect-src 'self' blob: data: ws://${host} wss://${host} https://api.klipy.com https://api.giphy.com${/^\/(chat|k|m)(\/|$)/.test(req.path) ? await require('./calls').cspSources().catch(() => '') : ''}`,
    "worker-src 'self' blob:",
    "frame-src 'self' blob:",
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
  ].join('; '));
  next();
});

// Пока идёт перенос базы, изменяющие запросы не принимаются (запись всё равно запрещена в dal)
app.use((req, res, next) => {
  if (!require('./maintenance').isOn() || req.method === 'GET' || req.method === 'HEAD' || req.method === 'OPTIONS') return next();
  if (req.path.startsWith('/api/admin/database')) return next();
  res.status(503).json({ error: 'Идёт перенос базы данных, попробуйте через несколько минут', code: 'maintenance' });
});

app.use(express.json({ limit: '10mb' }));
// Страницы со скриптами по относительным адресам (admin, m) должны открываться со слэшем на конце: иначе браузер
// ищет act.js и app.js в корне сайта и получает 404. Без слэша отправляем на адрес со слэшем (как /chat)
const withSlash = base => (req, res, next) => {
  if (req.originalUrl.split('?')[0] !== base) return next();   // маршрут без слэша совпадает и с «/admin/»
  const q = req.originalUrl.indexOf('?');
  res.redirect(301, base + '/' + (q >= 0 ? req.originalUrl.slice(q) : ''));
};
// index.html админки — всегда свежий: HTTP-кэш уже приводил к устаревшей админке после обновления
app.get('/admin', withSlash('/admin'));
app.get(['/admin', '/admin/', '/admin/index.html'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate');
  res.sendFile(path.join(__dirname, 'public/admin/index.html'));
});
app.use('/admin', express.static(path.join(__dirname, 'public/admin'), { setHeaders: (res, f) => { if (f.endsWith('.js')) res.setHeader('Cache-Control', 'no-cache'); } }));
app.get('/chat/manifest.json', (req, res) => {
  res.setHeader('Content-Type', 'application/manifest+json');
  res.sendFile(path.join(__dirname, 'public/chat/manifest.json'));
});
// index.html — всегда свежий (без HTTP-кэша), иначе PWA рендерит старую вёрстку.
// Версию в ?v= подставляем на лету: в файле она была захардкожена и отставала на
// десятки релизов, из-за чего браузер мог держать в кэше старые style.css и app.js.
const CHAT_INDEX = path.join(__dirname, 'public/chat/index.html');
function serverVersion() {
  try { return JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'version.json'), 'utf8')).version; }
  catch { return '0'; }
}
// Страница ссылается на style.css, app.js и остальное относительными адресами, поэтому без завершающего слэша («/chat»)
// браузер искал бы их в корне сайта и показывал страницу без стилей и скриптов: ведём на «/chat/»
// Главная страница сайта: с телефона ведёт в мобильную версию, с остальных устройств в веб-версию. Редирект временный (302) и без кэша:
// решение зависит от устройства. Планшеты (iPad, Android без слова Mobile) считаются компьютером. Клиент сюда не заходит: ему нужны только /api и /ws
const PHONE_UA = /iPhone|iPod|Android.+Mobile|Mobile.+Android|Windows Phone|IEMobile|BlackBerry|Opera Mini|Mobile.+Firefox|Firefox.+Mobile/i;
app.get('/', (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Vary', 'User-Agent');
  const q = req.originalUrl.includes('?') ? req.originalUrl.slice(req.originalUrl.indexOf('?')) : '';
  res.redirect(302, (PHONE_UA.test(req.headers['user-agent'] || '') ? '/m/' : '/chat/') + q);
});
app.get('/chat', (req, res, next) => {
  if (req.originalUrl.split('?')[0] !== '/chat') return next();   // маршрут без слэша совпадает и с «/chat/»
  res.redirect(301, '/chat/' + (req.originalUrl.includes('?') ? req.originalUrl.slice(req.originalUrl.indexOf('?')) : ''));
});
app.get(['/chat/', '/chat/index.html'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate');
  try {
    const html = fs.readFileSync(CHAT_INDEX, 'utf8').replace(/\?v=[\w.\-]+/g, '?v=' + serverVersion());
    res.type('html').send(html);
  } catch {
    res.sendFile(CHAT_INDEX);
  }
});
app.use('/chat', express.static(path.join(__dirname, 'public/chat')));
// Страница гостя по ссылке: /g/<токен>. Это тот же веб-клиент (/chat), запущенный в гостевом режиме: страница собирается из
// chat/index.html на лету, поэтому внешний вид и поведение всегда совпадают с веб-версией. Ни кэша, ни индексации,
// ссылка не уходит в Referer. Хранилище браузера у гостя отдельное (см. SHIM), чтобы не задеть сессию того же браузера в /chat
const GUEST_SHIM = `<script src="/g/shim.js?v=1"></script>`;
function guestPageHtml() {
  let html = fs.readFileSync(CHAT_INDEX, 'utf8').replace(/\?v=[\w.\-]+/g, '?v=' + serverVersion());
  html = html.replace('<html lang="ru">', '<html lang="ru" class="guest">')
    .replace('<head>', '<head>\n<base href="/chat/">\n<meta name="robots" content="noindex, nofollow">\n<meta name="referrer" content="no-referrer">\n' + GUEST_SHIM)
    .replace(/\(function\(\)\{\s*var mq = matchMedia[\s\S]*?\}\)\(\);/, '')           // заглушка «для телефона есть /m»: гость открывает ссылку с любого устройства
    .replace(/<link rel="manifest"[^>]*>\s*/, '')
    .replace('<title>Electron</title>', '<title>Электрон · гостевой вход</title>\n<link rel="stylesheet" href="/g/g.css?v=' + serverVersion() + '">')
    .replace('</body>', '<script src="/g/g.js?v=' + serverVersion() + '"></script>\n</body>');   // с номером версии: браузер или прокси не отдадут старые файлы гостя
  return html;
}
app.use('/g', (req, res, next) => { res.setHeader('Referrer-Policy', 'no-referrer'); res.setHeader('X-Robots-Tag', 'noindex, nofollow'); next(); });
app.use('/g', express.static(path.join(__dirname, 'public/g'), { index: false, maxAge: 0 }));
app.get('/g/:token', (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  try { res.type('html').send(guestPageHtml()); } catch { res.status(500).send('Страница недоступна'); }
});
// Страница гостя на видеозвонок: /k/<ссылка>. Лёгкая страница с окном звонка из shared/calls.js (чата на ней нет); ни кэша, ни индексации,
// ссылка не уходит в Referer. Устройство гостя запоминается ключом в браузере (см. calllinks.js)
app.use('/k', (req, res, next) => { res.setHeader('Referrer-Policy', 'no-referrer'); res.setHeader('X-Robots-Tag', 'noindex, nofollow'); next(); });
app.use('/k', express.static(path.join(__dirname, 'public/k'), { index: false, maxAge: 0 }));
app.get('/k/:token', (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(__dirname, 'public/k/index.html'));
});
app.use('/shared', express.static(path.join(__dirname, 'public/shared')));

// /m — мобильный клиент (PWA для iOS), отдельный от /chat; тот же принцип
// подмены версии в index.html, чтобы не залипал в HTTP-кэше между релизами
const M_INDEX = path.join(__dirname, 'public/m/index.html');
app.get('/m', withSlash('/m'));
app.get(['/m', '/m/', '/m/index.html'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate');
  try {
    const html = fs.readFileSync(M_INDEX, 'utf8').replace(/\?v=[\w.\-]+/g, '?v=' + serverVersion());
    res.type('html').send(html);
  } catch {
    res.sendFile(M_INDEX);
  }
});
app.use('/m', express.static(path.join(__dirname, 'public/m')));
// /notify — мост для приложения на iPhone: уведомления принимает страница с экрана «Домой», нажатие открывает приложение
app.get('/notify', withSlash('/notify'));
app.get(['/notify/', '/notify/index.html'], (req, res) => {
  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate');
  res.setHeader('Referrer-Policy', 'no-referrer');
  try {
    const html = fs.readFileSync(path.join(__dirname, 'public/notify/index.html'), 'utf8').replace(/\?v=[\w.\-]+/g, '?v=' + serverVersion());
    res.type('html').send(html);
  } catch {
    res.status(404).end();
  }
});
app.use('/notify', express.static(path.join(__dirname, 'public/notify')));
// /beta убрана (клиент перенесён в /m): адреса и копии на экране «Домой» ведут на /m/
app.get(['/beta', '/beta/*'], (req, res) => res.redirect(301, '/m/' + (req.originalUrl.includes('?') ? req.originalUrl.slice(req.originalUrl.indexOf('?')) : '')));
// Файлы модулей (наборы, которые клиенты скачивают). Клиенты добавляют ?v=<версия набора>, поэтому кэшировать можно надолго
app.use('/modules', express.static(path.join(__dirname, 'public/modules'), { maxAge: '30d' }));
// Имя файла — timestamp+случайная строка, при новой загрузке никогда не переиспользуется,
// поэтому старое имя гарантированно не сменит содержимое: можно кэшировать надолго
// Файлы пользователей лежат на том же домене, что и клиенты: страница, открытая по прямой ссылке, получила бы доступ
// к сессии. Поэтому в браузере открываются только картинки, звук, видео, PDF и текст, остальное отдаётся на скачивание,
// а всё кроме PDF — ещё и в «песочнице» без скриптов (PDF в ней Chrome не показывает)
const INLINE_EXT = /\.(jpe?g|png|gif|webp|avif|bmp|heic|mp4|m4v|mov|webm|ogg|oga|mp3|m4a|wav|pdf|txt)$/i;
const safeFileHeaders = (res, filePath) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  if (!/\.pdf$/i.test(filePath)) res.setHeader('Content-Security-Policy', "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'; sandbox");
  if (!INLINE_EXT.test(filePath)) res.setHeader('Content-Disposition', 'attachment');
};
// Зашифрованные файлы секретных чатов — только для участников чата, без публичного доступа
app.get('/files/enc_:name', require('./auth').authMiddleware, async (req, res) => {
  if (!/^[\w.\-]+$/.test(req.params.name)) return res.status(404).end();
  const url = `/files/enc_${req.params.name}`;
  const row = await dal.get(`
    SELECT m.chat_id FROM messages m WHERE m.attachment LIKE ? LIMIT 1
  `, `%"url":"${url}"%`);
  if (!row || !(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', row.chat_id, req.user.id)))
    return res.status(404).end();
  res.setHeader('Cache-Control', 'private, max-age=31536000, immutable');
  const file = path.join(FILES_DIR, `enc_${req.params.name}`);
  safeFileHeaders(res, file);
  res.sendFile(file, err => { if (err) res.status(404).end(); });
});
// Превью картинки для ленты мобильного клиента: 720 px по ширине, webp. Делается при первом запросе и лежит рядом с файлом
// (имя_p.webp), поэтому и старые вложения получают превью без переделки. Оригинал остаётся для просмотра на весь экран
let _sharp = null; try { _sharp = require('sharp'); } catch {}
const _pvBusy = new Map();
app.get('/fp/:name', async (req, res) => {
  const name = path.basename(String(req.params.name || ''));
  if (!/^[\w.\-]+$/.test(name) || name.startsWith('enc_') || !/\.(jpe?g|png|webp)$/i.test(name)) return res.status(404).end();
  const src = path.join(FILES_DIR, name), out = path.join(FILES_DIR, name.replace(/\.[^.]*$/, '') + '_p.webp');
  const fallback = () => res.redirect(302, '/files/' + encodeURIComponent(name));
  if (!fs.existsSync(src)) return res.status(404).end();
  if (!_sharp) return fallback();
  try {
    if (!fs.existsSync(out)) {
      let job = _pvBusy.get(out);
      if (!job) {
        job = _sharp(src, { limitInputPixels: 80e6 }).rotate().resize({ width: 720, withoutEnlargement: true }).webp({ quality: 78 }).toFile(out + '.tmp')
          .then(() => fs.renameSync(out + '.tmp', out)).finally(() => _pvBusy.delete(out));
        _pvBusy.set(out, job);
      }
      await job;
    }
    res.set('Cache-Control', 'public, max-age=31536000, immutable').type('image/webp');
    res.sendFile(out, err => { if (err && !res.headersSent) fallback(); });
  } catch { try { fs.unlinkSync(out + '.tmp'); } catch {} if (!res.headersSent) fallback(); }
});
// Файлы лежат на том же домене, что и клиенты: страница, открытая прямо по ссылке, получила бы доступ к токену пользователя.
// nosniff запрещает браузеру считать файл страницей по содержимому, а типы, которые браузер исполняет (html, svg, xml, js), отдаются только на скачивание
// Зашифрованные файлы отдаёт только маршрут выше, с проверкой участника. Статика раскодирует адрес сама
// (/files/%65nc_…) и обходила бы проверку, поэтому смотрим на уже раскодированное имя
app.use('/files', (req, res, next) => {
  let name;
  try { name = path.posix.basename(path.posix.normalize(decodeURIComponent(req.path))); } catch { return res.status(400).end(); }
  if (/^enc_/i.test(name)) return res.status(404).end();
  next();
});
app.use('/files', express.static(FILES_DIR, { maxAge: '1y', immutable: true, setHeaders: safeFileHeaders }));
app.use('/lp', express.static(require('./linkprev').DIR, { maxAge: '1y', immutable: true, setHeaders: safeFileHeaders }));

app.use('/api/auth', require('./routes/auth'));
app.use('/api/users', require('./routes/users'));
app.use('/api/chats', require('./routes/chats'));
app.use('/api/messages', require('./routes/messages'));
const uploadRouter = require('./routes/upload');
app.use('/api/upload', uploadRouter);
boot.push(() => uploadRouter.startCleanupJob());
// Прокси, добавленные в админке
boot.push(async () => {
  const added = require('./netutil').setTrusted((await require('./dal').get("SELECT value FROM settings WHERE key = 'trusted_proxies'"))?.value);
  if (added.length) console.log(`[Прокси] доверенные прокси из админки: ${added.join(', ')}`);
});
const adminRouter = require('./routes/admin');
app.use('/api/admin', adminRouter);
adminRouter.startBackupSchedule();
const modulesRouter = require('./routes/modules');
boot.push(() => modulesRouter.init());
app.use('/api/modules', modulesRouter.user);
const callsRouter = require('./routes/calls');
app.use('/api/calls', callsRouter.user);
boot.push(() => require('./calls').init());   // чистит журнал в базе — после её подключения
app.use('/api/admin/calls', callsRouter.admin);
const callLinksRouter = require('./routes/calllinks');
app.use('/api/calllinks', callLinksRouter.user);
app.use('/api/calllink-guest', callLinksRouter.guest);
app.use('/api/admin/modules', modulesRouter.admin);
const spacesRouter = require('./routes/spaces');
app.use('/api/contacts', spacesRouter.contacts);
app.use('/api/blocks', spacesRouter.blocks);
app.use('/api/admin/workspaces', spacesRouter.admin);
app.use('/api/folders', require('./routes/folders'));
app.use('/api/guest', require('./routes/guest'));
app.use('/api/preview', require('./routes/preview'));
app.use('/api/gif', require('./routes/gif'));
const pushRouter = require('./routes/push');
boot.push(() => pushRouter.init());
app.use('/api/push', pushRouter);
app.use('/api/webhooks', require('./routes/webhooks'));
app.use('/api/announcements', require('./routes/announcements'));
app.use('/api/secret', require('./routes/secret'));
const federationRouter = require('./routes/federation');
const updatesRouter = require('./routes/updates');
app.use('/api/client-update', updatesRouter.client);
app.use('/api/admin/client-versions', updatesRouter.admin);
boot.push(() => require('./updates').startScheduler());
app.use('/api/admin/federation', federationRouter.admin);
app.use('/fed/v1', federationRouter.pub);

app.get('/api/release-notes', (req, res) => {
  const notesPath = path.join(__dirname, '../../RELEASE_NOTES.md');
  try { res.type('text/plain').send(require('fs').readFileSync(notesPath, 'utf8')); }
  catch { res.status(404).end(); }
});

require('./ws').setup(server);
// Переход на другой протокол: Node перестаёт следить за таким соединением, и его обрыв без слушателя ронял бы сервер.
// Адреса, которых никто не обслуживает, закрываются, а не висят
server.on('upgrade', (req, socket) => {
  socket.on('error', () => {});
  let p = ''; try { p = new URL(req.url, 'http://localhost').pathname; } catch {}
  if (p !== '/ws' && p !== '/fed') socket.destroy();
});
// Межсерверные соединения (федерация) приходят на /fed того же порта
boot.push(() => require('./federation').mount(server));
// Отложенные объявления живут в базе; планировщик поднимает наступившие,
// в том числе те, чьё время пришло, пока сервер был выключен.
boot.push(() => require('./announcements').startScheduler());
// Гостевые ссылки: загрузка действующих гостей и закрытие тех, у кого срок вышел, пока сервер не работал
boot.push(() => require('./guest').startScheduler());
// Ссылки на видеозвонок: впущенные гости после перезапуска просят заново; уборка просроченных ссылок и ушедших гостей
boot.push(() => require('./calllinks').startScheduler());
// Журнал времени доставки и прочтения: раз в сутки убираются записи старше окна
boot.push(() => require('./statusmarks').start());
// Нагрузка сервера для живых графиков на главной админки; история переживает перезапуск
const monitor = require('./monitor');
monitor.setOnlineProvider(require('./ws').onlineUserCount);
monitor.start();
if (require('./dal').pg) boot.push(() => { require('./pgmon').start(); });

require('./installlog').clean();
const PORT = process.env.PORT || 3000;
dal.init().then(() => require('./auth').init()).then(async () => { for (const task of boot) await task(); }).then(() => server.listen(PORT, () => {
  console.log(`Electron server running on http://0.0.0.0:${PORT}`);
  console.log(`Admin panel: http://localhost:${PORT}/admin`);
})).catch(e => { console.error('[Старт] не удалось запустить сервер:', e); process.exit(1); });
