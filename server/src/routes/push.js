'use strict';

const router = require('express').Router();
const webpush = require('web-push');
const dal = require('../dal');
const { authMiddleware, mfaMissing } = require('../auth');
const crypto = require('crypto');
const devices = require('../devices');
const { logAudit } = require('../audit');
const { buildPayload, deepLink, appleEndpoint } = require('../pushpayload');

// Адрес подписки присылает клиент, а запрос по нему шлёт сервер: только https и только наружу
const https = require('https');
const net = require('net');
const { isPrivateIp, safeLookup } = require('../linkprev');
const pushAgent = new https.Agent({ lookup: safeLookup });   // имя проверяется при каждом соединении
function outsideEndpoint(endpoint) {
  try {
    const u = new URL(endpoint), host = u.hostname.replace(/^\[|\]$/g, '');
    return u.protocol === 'https:' && !u.username && !u.password && host !== 'localhost' && !(net.isIP(host) && isPrivateIp(host));
  } catch { return false; }
}
const push = (sub, payload) => (outsideEndpoint(sub.endpoint) ? webpush.sendNotification(sub, payload, { agent: pushAgent }) : Promise.reject(new Error('адрес подписки не подходит')));

// ── VAPID ключи: генерируем один раз, храним в settings ──
async function getOrCreateVapidKeys() {
  const pubRow  = await dal.get("SELECT value FROM settings WHERE key = 'vapid_public'");
  const privRow = await dal.get("SELECT value FROM settings WHERE key = 'vapid_private'");
  if (pubRow && privRow) {
    return { publicKey: pubRow.value, privateKey: privRow.value };
  }
  const keys = webpush.generateVAPIDKeys();
  const upsert = 'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)';
  await dal.run(upsert, 'vapid_public',  keys.publicKey);
  await dal.run(upsert, 'vapid_private', keys.privateKey);
  return keys;
}

const VAPID_CONTACT = 'mailto:bolgov@me.com';

// Ключи читаются из базы асинхронно; рассылка идёт уже после запуска сервера
let vapidKeys = null;
async function initVapid() {
  vapidKeys = await getOrCreateVapidKeys();

  // Если контакт сменился — все старые подписки невалидны, сбрасываем
  const savedContact = (await dal.get("SELECT value FROM settings WHERE key = 'vapid_contact'"))?.value;
  if (savedContact !== VAPID_CONTACT) {
    const wiped = (await dal.run('DELETE FROM push_subscriptions')).changes;
    await dal.run("INSERT OR REPLACE INTO settings (key, value) VALUES ('vapid_contact', ?)", VAPID_CONTACT);
    if (wiped) console.warn(`[Push] VAPID contact изменился (${savedContact} → ${VAPID_CONTACT}): удалено подписок: ${wiped}. Пользователи переподпишутся при следующем открытии PWA.`);
  }

  webpush.setVapidDetails(VAPID_CONTACT, vapidKeys.publicKey, vapidKeys.privateKey);
  initVapid.done();
}
// Ключи читаются из базы, поэтому запуск отдельным шагом (index.js, после dal.init)
const vapidReady = new Promise(res => { initVapid.done = res; });

// Настройки уведомлений человека: показывать ли текст и тихие часы
async function getPrefs(userId) {
  const r = await dal.get('SELECT show_text, quiet_from, quiet_to, tz FROM push_prefs WHERE user_id = ?', userId);
  return { show_text: r ? !!r.show_text : true, quiet_from: r?.quiet_from ?? null, quiet_to: r?.quiet_to ?? null, tz: r?.tz || null };
}
function inQuietHours(p, now = new Date()) {
  if (p.quiet_from == null || p.quiet_to == null || p.quiet_from === p.quiet_to) return false;
  let mins;
  try {
    const parts = new Intl.DateTimeFormat('en-GB', { timeZone: p.tz || 'UTC', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(now);
    mins = Number(parts.find(x => x.type === 'hour').value) * 60 + Number(parts.find(x => x.type === 'minute').value);
  } catch { return false; }
  return p.quiet_from < p.quiet_to ? (mins >= p.quiet_from && mins < p.quiet_to) : (mins >= p.quiet_from || mins < p.quiet_to);
}

// Экспортируем для использования в ws.js
// Службы уведомлений принимают около 4 КБ, а заголовок и текст кладутся в посылку дважды (см. buildPayload):
// о длинном сообщении уведомление не приходило вовсе. Всё равно телефон показывает только начало
const cut = (s, n) => { const a = Array.from(String(s || '')); return a.length > n ? a.slice(0, n).join('') + '…' : a.join(''); };

// ── Страница /notify ──
// Мост для приложения на iPhone: принимает уведомления и по нажатию открывает приложение. Её ключ умеет только
// подписать и отписать саму себя — ни списка чатов, ни переписки он не открывает.
const now = () => Math.floor(Date.now() / 1000);
const sha = s => crypto.createHash('sha256').update(String(s)).digest('hex');
const CODE_TTL = 600;

// Привязка действует, пока действует устройство приложения, выдавшее код
async function linkAlive(link) {
  const user = await dal.get('SELECT banned, is_bot, sessions_valid_from FROM users WHERE id = ?', link.user_id);
  if (!user || user.banned || user.is_bot) return false;
  if (user.sessions_valid_from && link.created_at <= user.sessions_valid_from) return false;
  return devices.alive(link.dk);
}
async function dropLink(id) {
  await dal.run('DELETE FROM push_subscriptions WHERE notify_id = ?', id);
  await dal.run('DELETE FROM notify_links WHERE id = ?', id);
}

// Подписки человека, которым уведомление действительно нужно. Погасшие привязки убираются; если страница /notify
// заменяет веб-версию, её подписки на устройствах Apple молчат (иначе на iPhone пришло бы два уведомления).
// Они не удаляются: веб-версия подписалась бы снова при следующем открытии, а после отвязки должна заработать
async function liveSubscriptions(userId) {
  const subs = await dal.all('SELECT endpoint, keys, app_url, notify_id FROM push_subscriptions WHERE user_id = ?', userId);
  const out = [];
  let replaceWeb = false;
  for (const row of subs) {
    if (!row.notify_id) continue;
    const link = await dal.get('SELECT * FROM notify_links WHERE id = ?', row.notify_id);
    if (!link || !(await linkAlive(link))) { await dropLink(row.notify_id); continue; }
    if (link.replace_web) replaceWeb = true;
    out.push(row);
  }
  for (const row of subs) {
    if (!row.notify_id && !(replaceWeb && appleEndpoint(row.endpoint))) out.push(row);
  }
  return out;
}

async function sendPushToUser(userId, payload) {
  // Приложение на телефоне открыто и в фокусе: системное уведомление было бы дублем (сообщения, звонок, его завершение)
  try { if (require('../ws').hasFocusedMobile(userId)) return; } catch {}
  const prefs = await getPrefs(userId);
  if (inQuietHours(prefs)) return;                       // тихие часы: уведомлений нет вообще
  payload = { ...payload, title: cut(payload.title, 100), body: prefs.show_text ? cut(payload.body, 300) : 'Новое сообщение' };
  const subs = await liveSubscriptions(userId);
  subs.forEach(row => {
    const sub = { endpoint: row.endpoint, keys: JSON.parse(row.keys) };
    push(sub, JSON.stringify(buildPayload(row.app_url, payload))).catch(async err => {
      if (err.statusCode === 410 || err.statusCode === 404) {
        // Подписка истекла на стороне браузера — удаляем
        await dal.run('DELETE FROM push_subscriptions WHERE endpoint = ?', row.endpoint);
      } else {
        console.error('[Push] sendNotification failed:', err.statusCode, err.message, row.endpoint.slice(0, 60));
      }
    });
  });
}

// ── ROUTES ──

// Публичный VAPID-ключ (без авторизации — нужен до входа для SW)
router.get('/vapid-public-key', async (req, res) => {
  await vapidReady;
  res.json({ key: vapidKeys.publicKey });
});

// Перебор кода: не больше 10 попыток с адреса и 100 неудачных на весь сервер за 10 минут
const tries = new Map();
let failures = { n: 0, until: 0 };
setInterval(() => { const t = Date.now(); for (const [k, v] of tries) if (t > v.until) tries.delete(k); }, 5 * 60_000).unref();
function tooMany(req) {
  const t = Date.now(), key = req.ip || 'unknown';
  let v = tries.get(key);
  if (!v || t > v.until) tries.set(key, v = { n: 0, until: t + 600_000 });
  if (t > failures.until) failures = { n: 0, until: t + 600_000 };
  return ++v.n > 10 || failures.n >= 100;
}

// Привязка по коду из приложения: входа по паролю у страницы нет
router.post('/link', async (req, res) => {
  if (tooMany(req)) return res.status(429).json({ error: 'Слишком много попыток. Подождите десять минут' });
  const code = String(req.body?.code || '').replace(/\D/g, '');
  const row = code.length === 6 ? await dal.get('SELECT user_id, dk, expires_at FROM notify_codes WHERE code_hash = ?', sha(code)) : null;
  const fail = () => { failures.n++; res.status(400).json({ error: 'Код не подошёл или устарел. Возьмите новый в приложении' }); };
  if (!row || row.expires_at < now()) return fail();
  await dal.run('DELETE FROM notify_codes WHERE user_id = ?', row.user_id);   // код одноразовый
  const user = await dal.get('SELECT id, display_name FROM users WHERE id = ?', row.user_id);
  const link = { user_id: row.user_id, dk: row.dk, created_at: now() };
  if (!user || !(await linkAlive({ ...link, created_at: Number.MAX_SAFE_INTEGER }))) return fail();
  // На одно устройство приложения — одна страница: прежняя отключается
  for (const old of await dal.all('SELECT id FROM notify_links WHERE user_id = ? AND dk = ?', row.user_id, row.dk)) await dropLink(old.id);
  const key = 'nl_' + crypto.randomBytes(32).toString('base64url');
  await dal.run('INSERT INTO notify_links (user_id, dk, key_hash, replace_web, created_at) VALUES (?, ?, ?, ?, ?)',
    link.user_id, link.dk, sha(key), req.body.replace_web === false ? 0 : 1, link.created_at);
  logAudit({ user: { id: user.id }, ip: req.ip }, 'security', 'Привязана страница уведомлений /notify', user.display_name);
  res.json({ key, display_name: user.display_name });
});

async function linkAuth(req, res, next) {
  const key = String(req.headers['x-notify-key'] || '');
  const link = key.startsWith('nl_') ? await dal.get('SELECT * FROM notify_links WHERE key_hash = ?', sha(key)) : null;
  if (link && !(await linkAlive(link))) await dropLink(link.id);
  else if (link) { req.link = link; return next(); }
  res.status(401).json({ error: 'Страница отвязана. Привяжите её заново кодом из приложения', code: 'unlinked' });
}

router.get('/link', linkAuth, async (req, res) => {
  const user = await dal.get('SELECT display_name FROM users WHERE id = ?', req.link.user_id);
  const sub = await dal.get('SELECT endpoint FROM push_subscriptions WHERE notify_id = ?', req.link.id);
  res.json({ display_name: user.display_name, subscribed: !!sub });
});

router.put('/link/subscription', linkAuth, async (req, res) => {
  const { endpoint, keys } = req.body || {};
  if (!endpoint || !keys?.p256dh || !keys?.auth || !outsideEndpoint(String(endpoint))) return res.status(400).json({ error: 'Invalid subscription' });
  let appUrl;
  try {
    const u = new URL(String(req.body.app_url || ''));
    if ((u.protocol === 'https:' || u.protocol === 'http:') && u.pathname === '/notify/' && !u.search && !u.hash) appUrl = u.toString();
  } catch {}
  if (!appUrl) return res.status(400).json({ error: 'Invalid subscription' });
  await dal.run('DELETE FROM push_subscriptions WHERE notify_id = ? AND endpoint != ?', req.link.id, endpoint);
  await dal.run(`
    INSERT INTO push_subscriptions (user_id, endpoint, keys, app_url, notify_id)
    VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(endpoint) DO UPDATE SET user_id = excluded.user_id, keys = excluded.keys, app_url = excluded.app_url, notify_id = excluded.notify_id
  `, req.link.user_id, endpoint, JSON.stringify(keys), appUrl, req.link.id);
  res.json({ ok: true });
});

// Проверочное уведомление на эту страницу. direct — опыт: открыть приложение прямо из уведомления
router.post('/link/test', linkAuth, async (req, res) => {
  const row = await dal.get('SELECT endpoint, keys, app_url FROM push_subscriptions WHERE notify_id = ?', req.link.id);
  if (!row) return res.status(404).json({ error: 'Уведомления на этой странице не включены' });
  const payload = { title: 'Проверка уведомлений', body: 'Уведомления работают. Нажмите — откроется приложение.', chatId: null };
  if (req.body?.direct) {
    const chat = await dal.get('SELECT chat_id FROM chat_members WHERE user_id = ? ORDER BY chat_id LIMIT 1', req.link.user_id);
    if (!chat) return res.status(400).json({ error: 'Для этой проверки нужен хотя бы один чат' });
    Object.assign(payload, { body: 'Опыт: нажатие должно открыть приложение сразу.', direct: deepLink(chat.chat_id, new URL(row.app_url).host) });
  }
  try {
    await push({ endpoint: row.endpoint, keys: JSON.parse(row.keys) }, JSON.stringify(buildPayload(row.app_url, payload)));
    res.json({ ok: true });
  } catch (err) {
    console.error('[Push] test /notify failed:', err.statusCode || err.code, err.message);
    res.status(502).json({ error: `Служба уведомлений отказала (${err.statusCode || err.code || 'нет связи'})` });
  }
});

router.delete('/link', linkAuth, async (req, res) => {
  await dropLink(req.link.id);
  const user = await dal.get('SELECT id, display_name FROM users WHERE id = ?', req.link.user_id);
  logAudit({ user: { id: user.id }, ip: req.ip }, 'security', 'Отвязана страница уведомлений /notify', user.display_name);
  res.json({ ok: true });
});

router.use(authMiddleware);

// ── Приложение на iPhone: код привязки и состояние ──
router.post('/link/code', async (req, res) => {
  if (!req.user.dk) return res.status(400).json({ error: 'Выйдите из приложения и войдите заново' });
  let code, hash;
  do {
    code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
    hash = sha(code);
  } while (await dal.get('SELECT 1 FROM notify_codes WHERE code_hash = ? AND expires_at >= ?', hash, now()));
  await dal.run(`INSERT INTO notify_codes (user_id, dk, code_hash, expires_at) VALUES (?, ?, ?, ?)
    ON CONFLICT(user_id) DO UPDATE SET dk = excluded.dk, code_hash = excluded.code_hash, expires_at = excluded.expires_at`, req.user.id, req.user.dk, hash, now() + CODE_TTL);
  res.json({ code, expires_in: CODE_TTL });
});

router.get('/link/mine', async (req, res) => {
  const row = await dal.get('SELECT 1 FROM notify_links l JOIN push_subscriptions s ON s.notify_id = l.id WHERE l.user_id = ? AND l.dk = ?', req.user.id, req.user.dk || 0);
  res.json({ linked: !!row });
});

router.delete('/link/mine', async (req, res) => {
  for (const l of await dal.all('SELECT id FROM notify_links WHERE user_id = ? AND dk = ?', req.user.id, req.user.dk || 0)) await dropLink(l.id);
  res.json({ ok: true });
});

// Сохранить подписку
router.post('/subscribe', async (req, res) => {
  const { endpoint, keys } = req.body;
  if (!endpoint || !keys?.p256dh || !keys?.auth || !outsideEndpoint(String(endpoint))) {
    return res.status(400).json({ error: 'Invalid subscription' });
  }
  // Адрес приложения (мобильная версия /m/): по нему строится адрес для открытия чата в декларативном пуше
  let appUrl = null;
  try {
    const u = new URL(String(req.body.app_url || ''));
    if (u.pathname === '/beta/') u.pathname = '/m/';
    if ((u.protocol === 'https:' || u.protocol === 'http:') && u.pathname === '/m/' && !u.search && !u.hash) appUrl = u.toString();
  } catch {}
  await dal.run(`
    INSERT INTO push_subscriptions (user_id, endpoint, keys, app_url)
    VALUES (?, ?, ?, ?)
    ON CONFLICT(endpoint) DO UPDATE SET user_id = excluded.user_id, keys = excluded.keys, app_url = excluded.app_url
  `, req.user.id, endpoint, JSON.stringify(keys), appUrl);
  res.json({ ok: true });
});

// Настройки уведомлений: показ текста и тихие часы
router.get('/prefs', async (req, res) => res.json((await getPrefs(req.user.id))));
router.put('/prefs', async (req, res) => {
  const b = req.body || {}, cur = await getPrefs(req.user.id);
  const min = v => (v === null ? null : Number.isInteger(v) && v >= 0 && v < 1440 ? v : undefined);
  const qf = b.quiet_from === undefined ? cur.quiet_from : min(b.quiet_from), qt = b.quiet_to === undefined ? cur.quiet_to : min(b.quiet_to);
  if (qf === undefined || qt === undefined) return res.status(400).json({ error: 'Некорректное время' });
  let tz = b.tz === undefined ? cur.tz : (typeof b.tz === 'string' ? b.tz.slice(0, 64) : null);
  if (tz) { try { new Intl.DateTimeFormat('en-GB', { timeZone: tz }); } catch { tz = cur.tz; } }
  const show = b.show_text === undefined ? cur.show_text : !!b.show_text;
  await dal.run(`INSERT INTO push_prefs (user_id, show_text, quiet_from, quiet_to, tz) VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(user_id) DO UPDATE SET show_text = excluded.show_text, quiet_from = excluded.quiet_from, quiet_to = excluded.quiet_to, tz = excluded.tz`, req.user.id, show ? 1 : 0, qf, qt, tz);
  res.json((await getPrefs(req.user.id)));
});

// Удалить подписку
router.delete('/subscribe', async (req, res) => {
  const { endpoint } = req.body;
  if (endpoint) {
    await dal.run('DELETE FROM push_subscriptions WHERE endpoint = ? AND user_id = ?', endpoint, req.user.id);
  }
  res.json({ ok: true });
});

// Список всех подписок (только для администраторов)
router.get('/subscriptions', async (req, res) => {
  if (!req.user.is_admin) return res.status(403).json({ error: 'Forbidden' });
  if (mfaMissing(req, res)) return;
  const rows = await dal.all(`
    SELECT ps.id, ps.user_id, ps.endpoint, ps.created_at, ps.notify_id,
      u.username, u.display_name, nl.replace_web
    FROM push_subscriptions ps
    JOIN users u ON u.id = ps.user_id
    LEFT JOIN notify_links nl ON nl.id = ps.notify_id
    ORDER BY ps.created_at DESC
  `);
  // Откуда подписка: страница /notify (приложение на iPhone) или веб-версия /m/; замолчавшие из-за /notify помечены
  const replaced = new Set(rows.filter(r => r.notify_id && r.replace_web).map(r => r.user_id));
  res.json(rows.map(({ notify_id, replace_web, ...r }) => ({ ...r, kind: notify_id ? 'notify' : 'm', muted: !notify_id && replaced.has(r.user_id) && appleEndpoint(r.endpoint) })));
});

// Удаление подписки администратором по id
router.delete('/subscriptions/:id', async (req, res) => {
  if (!req.user.is_admin) return res.status(403).json({ error: 'Forbidden' });
  if (mfaMissing(req, res)) return;
  const row = await dal.get('SELECT notify_id FROM push_subscriptions WHERE id = ?', req.params.id);
  // Подписку /notify убирают вместе с привязкой: иначе страница подписалась бы снова при следующем открытии
  if (row?.notify_id) await dropLink(row.notify_id);
  else await dal.run('DELETE FROM push_subscriptions WHERE id = ?', req.params.id);
  res.json({ ok: true });
});

// Диагностика: тестовый push конкретному пользователю (только для администраторов)
router.post('/test/:userId', async (req, res) => {
  if (!req.user.is_admin) return res.status(403).json({ error: 'Forbidden' });
  if (mfaMissing(req, res)) return;
  const targetId = Number(req.params.userId);
  const subs = await liveSubscriptions(targetId);
  if (!subs.length) return res.status(404).json({ error: 'Нет подписок для этого пользователя' });

  const results = await Promise.all(subs.map(async row => {
    const sub = { endpoint: row.endpoint, keys: JSON.parse(row.keys) };
    const service = (() => { try { return new URL(row.endpoint).hostname; } catch { return row.endpoint.slice(0,40); } })();
    try {
      await push(sub, JSON.stringify(buildPayload(row.app_url, {
        title: 'Тест уведомлений',
        body: 'Push-уведомления работают корректно.',
        chatId: null,
      })));
      return { service, ok: true };
    } catch (err) {
      const code = err.statusCode || err.code || '?';
      const msg  = err.body || err.message || String(err);
      console.error('[Push] test failed:', code, msg, row.endpoint.slice(0, 60));
      // 410/404 — подписка устарела, чистим
      if (err.statusCode === 410 || err.statusCode === 404) {
        await dal.run('DELETE FROM push_subscriptions WHERE endpoint = ?', row.endpoint);
      }
      return { service, ok: false, code, error: msg.slice(0, 200) };
    }
  }));

  const allOk = results.every(r => r.ok);
  res.status(allOk ? 200 : 207).json({ results });
});


// Есть ли у человека подписка на уведомления. Нужна до того, как считать данные
// для уведомления: подписки нет — считать нечего, а подсчёты недешёвые.
const stmtHasSub = 'SELECT 1 FROM push_subscriptions WHERE user_id = ? LIMIT 1';
async function hasPushSubscription(userId) {
  return !!(await dal.get(stmtHasSub, userId));
}

module.exports = router;
module.exports.sendPushToUser = sendPushToUser;
module.exports.buildPayload = buildPayload;
module.exports.hasPushSubscription = hasPushSubscription;
module.exports.init = initVapid;
