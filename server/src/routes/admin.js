const router = require('express').Router();
const { filterAsync } = require('../aiter.js');
const dal = require('../dal');
// Файл SQLite, копии и восстановление из файла есть только у этого движка
const db = dal.pg ? null : require('../db');
const path = require('path');
const fs = require('fs');
const https = require('https');
const crypto = require('crypto');
const { authMiddleware, staffMiddleware } = require('../auth');
const { nameError } = require('../limits');
const announcements = require('../announcements');
const { sendTo, broadcast, broadcastAll, getStatus, isConnected, getClients, sendToConn, getConnCount, getConnMeta, requestLog, initUpdateProgress, getUpdateProgress, getMessageWithStatus } = require('../ws');
const monitor = require('../monitor');
const restore = dal.pg ? require('../restorepg') : require('../restore');

const DB_PATH = process.env.DB_PATH || path.join(__dirname, '..', '..', '..', 'chat_db', 'chat.db');
const FILES_DIR = path.join(path.dirname(DB_PATH), 'files');
const { logAudit, describe } = require('../audit');

const breathe = () => new Promise(setImmediate);   // пропустить вперёд ждущие запросы
async function getDirSize(dir) {
  let total = 0, n = 0;
  try {
    for (const f of fs.readdirSync(dir)) {
      try { total += fs.statSync(path.join(dir, f)).size; } catch {}
      if (++n % 500 === 0) await breathe();
    }
  } catch {}
  return total;
}

// Главная и значки меню спрашивают это каждые несколько секунд, а полный пересчёт перебирает все сообщения с вложениями
// и все файлы. Считаем не чаще раза в минуту; пока идёт пересчёт, отдаём прежнее
let _files = null, _filesAt = 0, _filesJob = null;
function filesSummary() {
  if (_files && Date.now() - _filesAt < 60_000) return _files;
  _filesJob ||= (async () => ({ count: (await collectFiles()).length, bytes: await getDirSize(FILES_DIR) }))()
    .then(v => { _files = v; _filesAt = Date.now(); return v; })
    .catch(e => { console.warn('[Файлы] пересчёт:', e.message); return _files || { count: 0, bytes: 0 }; })
    .finally(() => { _filesJob = null; });
  return _files || _filesJob;
}
const forgetFiles = () => { _files = null; };

async function deleteChatFiles(chatId) {
  const rows = await dal.all('SELECT attachment FROM messages WHERE chat_id = ? AND attachment IS NOT NULL', chatId);
  rows.forEach(r => { try { require('../attach').purge(JSON.parse(r.attachment)); } catch {} });
}

// ── Версия сервера ──
const VERSION_FILE = path.join(__dirname, '..', '..', 'version.json');
// Шаги обновления: update.sh дописывает сюда строки, админка читает их через /server/update-status
const UPDATE_STATUS_FILE = path.join(path.dirname(DB_PATH), 'update-status.log');
function getLocalVersion() {
  try { return JSON.parse(fs.readFileSync(VERSION_FILE, 'utf8')).version; } catch { return '0.0.0'; }
}
// Версия, с которой запущен этот процесс. getLocalVersion читает файл, а update.sh меняет
// его ещё до перезапуска — по файлу старый процесс рапортовал бы уже новую версию
const RUNNING_VERSION = getLocalVersion();

// Учёт обращений к GitHub: сколько ответов получено за последний час и что GitHub сообщил
// об остатке лимита в заголовках самих ответов (так цифра свежее, чем у отдельного запроса)
const _ghCalls = [];
let _ghSeen = null;
function ghNote(res) {
  const now = Date.now();
  _ghCalls.push(now);
  while (_ghCalls.length && now - _ghCalls[0] > 3600_000) _ghCalls.shift();
  const h = res.headers || {}, n = k => Number(h['x-ratelimit-' + k]);
  if (Number.isFinite(n('remaining')) && Number.isFinite(n('reset'))) _ghSeen = { limit: n('limit'), remaining: n('remaining'), reset: n('reset') };
}

// Файл из репозитория на GitHub: версия сервера и описание релиза
function fetchRepoFile(repoPath) {
  return new Promise(async (resolve) => {
    try {
      const token = (await dal.get("SELECT value FROM settings WHERE key = 'github_token'"))?.value;
      const headers = { 'User-Agent': 'Electron-Server', 'Accept': 'application/vnd.github.v3+json' };
      if (token) headers['Authorization'] = `Bearer ${token}`;
      // Используем GitHub API — не кешируется CDN, в отличие от raw.githubusercontent.com
      const req = https.request({
        hostname: 'api.github.com',
        path: '/repos/bolgov0zero/Electron-Messenger/contents/' + repoPath,
        headers,
      }, res => {
        ghNote(res);
        let data = '';
        res.on('data', c => data += c);
        res.on('end', () => {
          clearTimeout(timer);
          // Контент закодирован в base64
          try { resolve(Buffer.from(JSON.parse(data).content, 'base64').toString('utf8')); }
          catch { resolve(null); }
        });
      });
      // Общий срок на весь запрос. req.setTimeout не годится: он считает простой уже
      // открытого соединения, а зависнуть можно раньше — на поиске адреса или подключении,
      // и тогда кнопка «Проверить» крутилась бы бесконечно
      const timer = setTimeout(() => { req.destroy(); resolve(null); }, 8000);
      req.on('error', () => { clearTimeout(timer); resolve(null); });
      req.end();
    } catch { resolve(null); }
  });
}

async function fetchRemoteVersion() {
  const content = await fetchRepoFile('server/version.json');
  try { return JSON.parse(content).version; } catch { return null; }
}

router.use(authMiddleware, staffMiddleware);

// Менеджер (урезанный админ): разрешено только то, что перечислено здесь, всё остальное — 403.
// Список белый, чтобы новый маршрут по умолчанию оставался закрытым для менеджера.
// Настройки, вебхуки, федерация, клиенты, аудит-лог, релизы, модули, резервные копии, база,
// перезапуски, обновления и мониторинг сервера сюда намеренно не входят.
const SEG = '[^/]+';
const MANAGER_ROUTES = [
  ['GET', /^\/(stats|activity|heatmap|overview|users|chats|files|announcements)$/],
  ['POST', /^\/(rooms|topics|topics\/reorder|announcement)$/],
  ['PATCH', new RegExp(`^/(rooms|topics)/${SEG}$`)],
  ['DELETE', new RegExp(`^/(topics|announcements|files)/${SEG}$`)],
  ['POST', new RegExp(`^/(chats/${SEG}/(members|avatar)|topics/${SEG}/avatar|announcements/${SEG}/stop)$`)],
  ['GET', new RegExp(`^/(chats/${SEG}/(pending|members)|topics/${SEG})$`)],
  ['DELETE', new RegExp(`^/chats/${SEG}/members/${SEG}$`)],
  // Действия над пользователем (цель дополнительно проверяет managerTarget)
  ['GET', new RegExp(`^/users/${SEG}/devices$`)],
  ['POST', new RegExp(`^/users/${SEG}/(logout|ban|unban|totp/reset|devices/revoke-all|devices/${SEG}/(revoke|allow|delete))$`)],
  ['PATCH', new RegExp(`^/users/${SEG}/(totp|announce|call-links)$`)],
];
router.use(async (req, res, next) => {
  if (!req.user.is_manager) return next();
  // Разделы с собственными роутерами (звонки, пространства, федерация, модули) проверяют менеджера сами
  if (/^\/(calls|workspaces|federation|modules)(\/|$)/.test(req.path)) return next();
  if (!MANAGER_ROUTES.some(([m, re]) => m === req.method && re.test(req.path))) return res.status(403).json({ error: 'Недоступно менеджеру' });
  // Менеджер действует только над обычными пользователями: админа он не видит вовсе, другого менеджера видит, но не трогает
  const t = req.path.match(/^\/users\/([^/]+)\//);
  if (t) {
    const u = await dal.get('SELECT is_admin, is_manager, is_bot FROM users WHERE id = ?', Number(t[1]));
    if (!u || u.is_admin || u.is_bot) return res.status(404).json({ error: 'Not found' });
    if (u.is_manager) return res.status(403).json({ error: 'Недоступно менеджеру' });
  }
  // Приглашать людей с других серверов менеджеру нельзя
  if (req.method === 'POST' && /^\/chats\/[^/]+\/members$/.test(req.path) && (await require('../spaces').isFed(Number(req.body?.user_id)))) {
    return res.status(403).json({ error: 'Недоступно менеджеру' });
  }
  next();
});
router.use('/database', require('./dbadmin'));

router.get('/stats', async (req, res) => {
  if (req.user.is_manager) {
    // Менеджеру — только счётчики; нагрузка, диск, версия и подписки сервера ему не показываются
    return res.json({
      users:    (await dal.get('SELECT COUNT(*) as c FROM users WHERE (is_bot IS NULL OR is_bot = 0) AND is_admin = 0')).c,
      chats:    (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='direct' AND system_kind IS NULL")).c,
      groups:   (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='group'")).c,
      rooms:    (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='room' AND parent_id IS NULL")).c,
      messages: (await dal.get('SELECT COUNT(*) as c FROM messages WHERE deleted = 0')).c,
      filesCount: (await filesSummary()).count,
    });
  }
  const dbBytes = dal.pg ? (await dal.get('SELECT pg_database_size(current_database()) AS b')).b
    : (await dal.get('PRAGMA page_count')).page_count * (await dal.get('PRAGMA page_size')).page_size;
  res.json({
    // Считаем ровно то, что видно в списках: без ботов (вебхуки, __system__)
    // и без тем — иначе бейджи и плитки показывают больше, чем есть на вкладках
    users:    (await dal.get('SELECT COUNT(*) as c FROM users WHERE is_bot IS NULL OR is_bot IN (0, 4)')).c,
    chats:    (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='direct' AND system_kind IS NULL")).c,
    groups:   (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='group'")).c,
    rooms:    (await dal.get("SELECT COUNT(*) as c FROM chats WHERE type='room' AND parent_id IS NULL")).c,
    messages: (await dal.get('SELECT COUNT(*) as c FROM messages WHERE deleted = 0')).c,
    uptimeSeconds: Math.floor(process.uptime()),
    dbBytes,
    filesBytes: (await filesSummary()).bytes,
    // тот же счёт, что и во вкладке «Файлы»: без миниатюр и без дублей
    filesCount: (await filesSummary()).count,
    wsConnections: getConnCount(),
    serverVersion: getLocalVersion(),
    pushSubscriptions: await (async () => { try { return (await dal.get('SELECT COUNT(*) as c FROM push_subscriptions')).c; } catch { return 0; } })(),
  });
});

// Сообщения за период для графика на главной: 24 часа по часам, неделя и месяц по дням,
// год по месяцам. Границы — по часовому поясу администратора (tz — смещение в минутах):
// сервер часто живёт в UTC, и сутки по его часам начинались бы не в полночь.
// Подсчёт кэшируем: за год это перебор большой части истории, а главная опрашивает
// каждые 10 секунд — без кэша это было бы видно на графике отклика сервера.
const ACTIVITY = {
  '1h': { unit: 'min5', count: 12, ttl: 5e3 },        // для плитки «События за час»: по пять минут
  '24h': { unit: 'hour', count: 24, ttl: 10e3 },
  '7d': { unit: 'day', count: 7, ttl: 60e3 },
  '30d': { unit: 'day', count: 30, ttl: 5 * 60e3 },
  '1y': { unit: 'month', count: 12, ttl: 5 * 60e3 },
};
const activityCache = new Map();

router.get('/activity', async (req, res) => {
  const range = ACTIVITY[req.query.range] ? req.query.range : '24h';
  const { unit, count, ttl } = ACTIVITY[range];
  const tz = Math.max(-840, Math.min(840, Math.round(Number(req.query.tz) || 0)));
  const cacheKey = `${range}:${tz}`;
  const hit = activityCache.get(cacheKey);
  if (hit && Date.now() - hit.at < ttl) return res.json(hit.data);

  // Считаем в сдвинутом времени: к UTC прибавляем смещение, и UTC-методы Date дают
  // местные часы и даты. Date.UTC сам переносит отрицательные часы, дни и месяцы.
  if (unit === 'min5') {
    // пятиминутки не зависят от часового пояса: границы одни и те же по всему миру
    const endB = Math.floor(Date.now() / 300000) * 300000, startMs = endB - (count - 1) * 300000;
    const rows5 = await dal.all('SELECT (sent_at / 300) AS k, COUNT(*) AS n FROM messages WHERE deleted = 0 AND sent_at >= ? GROUP BY k', Math.floor(startMs / 1000));
    const by5 = new Map(rows5.map(r => [r.k, r.n]));
    const data5 = { range, unit, buckets: Array.from({ length: count }, (_, i) => { const t = startMs + i * 300000; return { t, n: by5.get(Math.floor(t / 300000)) || 0 }; }) };
    activityCache.set(cacheKey, { at: Date.now(), data: data5 });
    return res.json(data5);
  }
  const off = tz * 60;
  const local = new Date(Date.now() + off * 1000);
  const [Y, M, D, h] = [local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate(), local.getUTCHours()];
  const starts = [];
  for (let i = count - 1; i >= 0; i--) {
    starts.push(unit === 'hour' ? Date.UTC(Y, M, D, h - i)
      : unit === 'day' ? Date.UTC(Y, M, D - i)
      : Date.UTC(Y, M - i, 1));
  }
  const format = { hour: '%Y-%m-%d %H', day: '%Y-%m-%d', month: '%Y-%m' }[unit];
  const rows = await dal.all(`
    SELECT strftime('${format}', sent_at + ?, 'unixepoch') AS k, COUNT(*) AS n
    FROM messages WHERE deleted = 0 AND sent_at >= ? GROUP BY k
  `, off, Math.floor(starts[0] / 1000) - off);
  const byKey = new Map(rows.map(r => [r.k, r.n]));
  const p2 = n => String(n).padStart(2, '0');
  const keyOf = ms => {
    const d = new Date(ms);
    const ym = `${d.getUTCFullYear()}-${p2(d.getUTCMonth() + 1)}`;
    return unit === 'month' ? ym : unit === 'day' ? `${ym}-${p2(d.getUTCDate())}` : `${ym}-${p2(d.getUTCDate())} ${p2(d.getUTCHours())}`;
  };
  const data = { range, unit, buckets: starts.map(ms => ({ t: ms - off * 1000, n: byKey.get(keyOf(ms)) || 0 })) };
  activityCache.set(cacheKey, { at: Date.now(), data });
  res.json(data);
});

// Create room (admin only) — notifies members via WS
router.post('/rooms', async (req, res) => {
  const { name, member_ids, read_only } = req.body;
  if (!name?.trim()) return res.status(400).json({ error: 'Missing name' });
  if (nameError(name)) return res.status(400).json({ error: nameError(name) });
  for (const uid of Array.isArray(member_ids) ? member_ids : []) {
    if (!(await dal.get('SELECT 1 FROM users WHERE id = ?', Number(uid) || 0))) return res.status(400).json({ error: 'Среди участников есть несуществующий пользователь' });
  }
  const result = await dal.run("INSERT INTO chats (type, name, created_by, read_only) VALUES ('room', ?, ?, ?)", name.trim(), req.user.id, read_only ? 1 : 0);
  const chatId = result.lastInsertRowid;
  if (Array.isArray(member_ids) && member_ids.length) {
    const ins = 'INSERT OR IGNORE INTO chat_members (chat_id, user_id) VALUES (?, ?)';
    // Людей с других серверов (федерация) и служебных администраторов в комнаты не добавляем
    const { isFed, isService } = require('../spaces');
    for (const uid of (await filterAsync(member_ids, async uid => !(await isFed(Number(uid))) && !(await isService(Number(uid)))))) { await dal.run(ins, chatId, uid); sendTo(uid, { type: 'reload_chats' }); } ;
  }
  logAudit(req, 'rooms', 'Создание комнаты', `«${name.trim()}», участников: ${Array.isArray(member_ids) ? member_ids.length : 0}`);
  res.json({ id: chatId });
});

// Админ меняет состав не из самого чата — участники могут не знать, кто это
// сделал, поэтому формулировка безличная, без указания автора. Только для
// group/room (в личных сообщениях состава как такового нет) и только для
// самого чата, без дублей в подкомнатах при каскаде.
function memberEventLabel(chatType, action) {
  const place = chatType === 'room' ? 'комнат' : 'групп';
  return action === 'add' ? `в ${place}у` : `из ${place}ы`;
}

// Пригласить человека с другого сервера по адресу @сервер:логин (в группу или комнату). Он сам соглашается или отказывается
router.post('/chats/:id/invite', async (req, res) => {
  const chat = await dal.get('SELECT * FROM chats WHERE id = ?', Number(req.params.id));
  if (!chat || chat.type === 'direct' || chat.parent_id || chat.is_secret) return res.status(404).json({ error: 'Приглашают в группу или комнату' });
  if (chat.fed_instance) return res.status(403).json({ error: 'Группа находится на другом сервере: состав меняет её владелец' });
  const r = await require('../federation').lookupRemote(req.body?.address);
  if (r.error) return res.status(r.code === 'offline' ? 503 : 400).json({ error: r.error });
  const inv = await require('../fedgroups').invite(chat, req.user.id, r.shadow);
  if (inv.error) return res.status(400).json({ error: inv.error });
  logAudit(req, 'rooms', 'Приглашение с другого сервера', `${r.shadow.display_name} (@${r.shadow.fed_instance}:${r.shadow.fed_login}) → «${chat.name || '#' + chat.id}»`);
  res.json({ ok: true, pending: !!inv.pending, member: !!inv.member, name: r.shadow.display_name });
});

// Add member to any chat/room — notify via WS
router.post('/chats/:id/members', async (req, res) => {
  const { user_id } = req.body;
  if (!user_id) return res.status(400).json({ error: 'Missing user_id' });
  const chatId = Number(req.params.id);
  const userId = Number(user_id);
  const chat = await dal.get('SELECT * FROM chats WHERE id = ?', chatId);
  if (!chat) return res.status(404).json({ error: 'Not found' });
  // Личную и секретную переписку ведут двое: добавить третьего значило бы дать ему прочитать всю историю
  if (chat.type === 'direct') return res.status(403).json({ error: 'В личном чате участников не меняют' });
  if (chat.fed_instance) return res.status(403).json({ error: 'Группа находится на другом сервере: состав меняет её владелец' });
  if (!(await dal.get('SELECT 1 FROM users WHERE id = ?', userId || 0))) return res.status(404).json({ error: 'Пользователь не найден' });
  if ((await require('../spaces').isService(userId))) return res.status(400).json({ error: 'Служебный администратор не участвует в чатах' });
  if ((await require('../spaces').isFed(userId))) {
    // Человека с другого сервера приглашают (он сам соглашается)
    if (!chat || chat.type === 'direct' || chat.parent_id) return res.status(400).json({ error: 'Приглашают в группу или комнату' });
    const r = await require('../fedgroups').invite(chat, req.user.id, (await dal.get('SELECT * FROM users WHERE id = ?', userId)));
    if (r.error) return res.status(400).json({ error: r.error });
    logAudit(req, 'rooms', 'Приглашение в группу', `${(await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—'} → «${chat.name || '#' + chatId}»`);
    return res.json({ ok: true, pending: !!r.pending });
  }
  const ins = 'INSERT OR IGNORE INTO chat_members (chat_id, user_id) VALUES (?, ?)';
  await dal.run(ins, chatId, userId);
  for (const s of (await dal.all('SELECT id FROM chats WHERE parent_id = ?', chatId))
    ) (await dal.run(ins, s.id, userId)) ;
  (await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', chatId))
    .forEach(({ user_id: uid }) => sendTo(uid, { type: 'reload_chats' }));
  if (chat && chat.type !== 'direct') {
    const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—';
    await announcements.sendSystemMessage(chatId, `${name} добавлен(а) ${memberEventLabel(chat.type, 'add')}`, 'member_add');
    const chatName = (await dal.get('SELECT name FROM chats WHERE id = ?', chatId))?.name || `#${chatId}`;
    logAudit(req, 'rooms', 'Добавление участника', `${name} → «${chatName}»`);
  }
  if (chat) await require('../fedgroups').sendState(chat);
  res.json({ ok: true });
});

// Remove member from any chat/room
router.delete('/chats/:id/members/:userId', async (req, res) => {
  const chatId = Number(req.params.id);
  const kickedId = Number(req.params.userId);
  const chat = await dal.get('SELECT * FROM chats WHERE id = ?', chatId);
  if (chat?.type === 'direct') return res.status(403).json({ error: 'В личном чате участников не меняют' });
  if (chat?.fed_instance) return res.status(403).json({ error: 'Группа находится на другом сервере: состав меняет её владелец' });
  if ((await require('../spaces').isFed(kickedId))) {
    const fg = require('../fedgroups'), wasMember = !!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', chatId, kickedId));
    await fg.removeRemote(chat, (await dal.get('SELECT * FROM users WHERE id = ?', kickedId)));
    if (wasMember) await announcements.sendSystemMessage(chatId, `${(await dal.get('SELECT display_name FROM users WHERE id = ?', kickedId))?.display_name || '—'} удалён(а) ${memberEventLabel(chat.type, 'remove')}`, 'member_remove');
    return res.json({ ok: true });
  }
  const remaining = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ? AND user_id != ?', chatId, kickedId);
  // Убранный из чата бот лишается и вебхука, иначе он писал бы сюда дальше
  await dal.run('DELETE FROM webhooks WHERE user_id = ? AND (chat_id = ? OR chat_id IN (SELECT id FROM chats WHERE parent_id = ?))', kickedId, chatId, chatId);
  const del = 'DELETE FROM chat_members WHERE chat_id = ? AND user_id = ?';
  await dal.run(del, chatId, kickedId);
  for (const s of (await dal.all('SELECT id FROM chats WHERE parent_id = ?', chatId))
    ) { await dal.run(del, s.id, kickedId); sendTo(kickedId, { type: 'chat_deleted', chat_id: s.id }); } ;
  remaining.forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
  sendTo(kickedId, { type: 'chat_deleted', chat_id: chatId });
  if (chat && chat.type !== 'direct') {
    const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', kickedId))?.display_name || '—';
    await announcements.sendSystemMessage(chatId, `${name} удалён(а) ${memberEventLabel(chat.type, 'remove')}`, 'member_remove');
    const chatName = (await dal.get('SELECT name FROM chats WHERE id = ?', chatId))?.name || `#${chatId}`;
    logAudit(req, 'rooms', 'Удаление участника', `${name} из «${chatName}»`);
  }
  if (chat) await require('../fedgroups').sendState(chat);
  res.json({ ok: true });
});

// Rename room
router.patch('/rooms/:id', async (req, res) => {
  const { name, read_only, topics_manual } = req.body;
  const hasName = name !== undefined;
  const hasReadOnly = read_only !== undefined;
  const hasManual = topics_manual !== undefined;
  if (hasName && !String(name).trim()) return res.status(400).json({ error: 'Missing name' });
  if (hasName && nameError(String(name))) return res.status(400).json({ error: nameError(String(name)) });
  if (!hasName && !hasReadOnly && !hasManual) return res.status(400).json({ error: 'Nothing to update' });
  const prev = await dal.get("SELECT name, read_only, topics_manual FROM chats WHERE id = ? AND type = 'room'", req.params.id);
  if (hasManual) await dal.run("UPDATE chats SET topics_manual = ? WHERE id = ? AND type = 'room' AND parent_id IS NULL", topics_manual ? 1 : 0, req.params.id);
  if (hasName) await dal.run("UPDATE chats SET name = ? WHERE id = ? AND type = 'room'", String(name).trim(), req.params.id);
  if (hasReadOnly) await dal.run("UPDATE chats SET read_only = ? WHERE id = ? AND type = 'room'", read_only ? 1 : 0, req.params.id);
  const newName = hasName ? String(name).trim() : prev?.name;
  const isReadOnly = hasReadOnly ? !!read_only : !!prev?.read_only;
  const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', req.params.id);
  const isManual = hasManual ? !!topics_manual : !!prev?.topics_manual;
  members.forEach(({ user_id }) => sendTo(user_id, { type: 'chat_updated', chat_id: Number(req.params.id), name: newName, read_only: isReadOnly, topics_manual: isManual }));
  await require('../fedgroups').sendState((await dal.get('SELECT * FROM chats WHERE id = ?', Number(req.params.id))));   // зеркала у других серверов
  if (hasName) logAudit(req, 'rooms', 'Переименование комнаты', `«${prev?.name || '?'}» → «${newName}»`);
  if (hasManual && !!prev?.topics_manual !== !!topics_manual) logAudit(req, 'rooms', 'Сортировка тем', `«${newName}»: ${topics_manual ? 'ручная' : 'по последнему сообщению'}`);
  if (hasReadOnly && !!prev?.read_only !== !!read_only) logAudit(req, 'rooms', 'Режим «только чтение»', `«${newName}»: ${read_only ? 'включён' : 'выключен'}`);
  res.json({ ok: true });
});

// Upload avatar for any chat/room (admin)
function isImgBuf(buf) {
  return (buf[0]===0xFF&&buf[1]===0xD8)||(buf[0]===0x89&&buf[1]===0x50)||
         (buf[0]===0x47&&buf[1]===0x49)||(buf[0]===0x52&&buf[1]===0x49);
}
router.post('/chats/:id/avatar', async (req, res) => {
  const chatId = Number(req.params.id);
  if (!Number.isInteger(chatId) || chatId <= 0) return res.status(404).json({ error: 'Not found' });
  const { data } = req.body;
  if (!data) return res.status(400).json({ error: 'Missing data' });
  const buf = Buffer.from(data, 'base64');
  if (!isImgBuf(buf)) return res.status(400).json({ error: 'Not an image' });
  const avatarDir = path.join(path.dirname(DB_PATH), 'avatar');
  fs.mkdirSync(avatarDir, { recursive: true });
  fs.writeFileSync(path.join(avatarDir, `chat_${chatId}.jpg`), buf);
  await broadcast(chatId, { type: 'avatar_updated', user_id: 0 });   // новое фото участники видят сразу
  res.json({ ok: true });
});

router.get('/users', async (req, res) => {
  const fs = require('fs');
  const path = require('path');
  const avatarDir = path.join(path.dirname(DB_PATH), 'avatar');
  const users = await dal.all('SELECT u.id, u.username, u.display_name, u.is_admin, u.is_manager, u.tag, u.banned, u.created_at, u.last_seen_at, u.totp_required, u.totp_secret, u.can_announce, u.can_call_links, u.is_bot, u.workspace_id, w.name AS workspace_name FROM users u LEFT JOIN workspaces w ON w.id = u.workspace_id WHERE (u.is_bot IS NULL OR u.is_bot IN (0, 4))' + (req.user.is_manager ? ' AND u.is_admin = 0' : '') + ' ORDER BY u.created_at DESC');
  // Устройства, с которых человек сейчас в сети: в списке это «Electron 2.15.9 · macOS»
  const devices = new Map();
  for (const c of getClients()) {
    if (!devices.has(c.userId)) devices.set(c.userId, []);
    devices.get(c.userId).push({ version: c.clientVersion, platform: c.osPlatform, hostname: c.hostname, scope: c.installScope, since: c.connectedAt });
  }
  const memb = new Map();
  (await dal.all('SELECT m.user_id, w.id, w.name FROM user_workspaces m JOIN workspaces w ON w.id = m.workspace_id ORDER BY w.id'))
    .forEach(r => { if (!memb.has(r.user_id)) memb.set(r.user_id, []); memb.get(r.user_id).push({ id: r.id, name: r.name }); });
  const devCounts = await require('../devices').activeCounts();
  res.json(users.map(u => {
    const { totp_secret, is_bot, ...rest } = u;
    rest.is_service = is_bot === require('../spaces').SERVICE;
    rest.workspaces = memb.get(u.id) || (rest.is_service ? [] : [{ id: u.workspace_id, name: u.workspace_name }]);
    return {
      ...rest,
      banned: !!u.banned,
      is_manager: !!u.is_manager,
      connected: isConnected(u.id),
      status: getStatus(u.id), // online / away / offline — с учётом фокуса окон
      clients: devices.get(u.id) || [],
      device_count: devCounts.get(u.id) || 0,   // действующие устройства (ключи для входа без пароля), не только подключённые сейчас
      has_avatar: fs.existsSync(path.join(avatarDir, `${u.id}.jpg`)),
      can_announce: !!u.can_announce,
      can_call_links: !!u.can_call_links,
      totp_required: !!u.totp_required,
      totp_configured: !!totp_secret, // сам секрет наружу никогда не отдаём
    };
  }));
});

router.get('/chats', async (req, res) => {
  const chats = await dal.all(`
    SELECT c.id, c.type, c.name, c.created_at, c.created_by, c.parent_id, c.position, c.is_secret, c.read_only, c.topics_manual, c.fed_instance,
      (SELECT COUNT(*) FROM messages WHERE chat_id = c.id AND deleted = 0) as message_count,
      (SELECT MAX(sent_at) FROM messages WHERE chat_id = c.id AND deleted = 0) as last_at,
      (SELECT COUNT(*) FROM chat_members WHERE chat_id = c.id) as member_count,
      (SELECT GROUP_CONCAT(u.id || char(31) || u.display_name || char(31) || (CASE WHEN u.is_bot = 3 THEN '1' ELSE '0' END), char(30) ORDER BY cm.joined_at) FROM users u
       JOIN chat_members cm ON cm.user_id = u.id WHERE cm.chat_id = c.id) as member_list
    FROM chats c WHERE c.system_kind IS NULL ORDER BY c.created_at DESC
  `);
  // Участники с номером и признаком фото — таблицы показывают настоящие аватарки.
  // Номер и имя берём одной строкой, чтобы их порядок гарантированно совпадал.
  const hasPhoto = new Map();
  const photo = id => {
    if (!hasPhoto.has(id)) hasPhoto.set(id, fs.existsSync(path.join(AVATAR_DIR, `${id}.jpg`)));
    return hasPhoto.get(id);
  };
  chats.forEach(c => {
    c.members = (c.member_list ? c.member_list.split('\x1e') : []).map(row => {
      const [id, name, g] = row.split('\x1f');
      // Гость по ссылке: в списке участников помечается, статус «в сети» берётся из его соединения
      return { id: Number(id), name, has_avatar: photo(Number(id)), ...(g === '1' ? { guest: true, online: require('../ws').isConnected(Number(id)), status: getStatus(Number(id)) } : {}) };
    });
    c.member_names = c.members.map(m => m.name);
    delete c.member_list;
  });
  // Сообщения за последние 7 дней по дням — мини-график активности в «Комнатах»
  const since = Math.floor(Date.now() / 1000) - 7 * 86400;
  const week = new Map();
  (await dal.all('SELECT chat_id, CAST((sent_at - ?) / 86400 AS INTEGER) AS d, COUNT(*) AS n FROM messages WHERE deleted = 0 AND sent_at >= ? GROUP BY chat_id, d', since, since))
    .forEach(r => {
      if (r.d < 0 || r.d > 6) return;
      if (!week.has(r.chat_id)) week.set(r.chat_id, [0, 0, 0, 0, 0, 0, 0]);
      week.get(r.chat_id)[r.d] += r.n;
    });
  res.json(chats.map(c => ({
    ...c,
    week: week.get(c.id) || [0, 0, 0, 0, 0, 0, 0],
    has_avatar: fs.existsSync(path.join(AVATAR_DIR, `chat_${c.id}.jpg`)),
  })));
});

// Приглашённые с других серверов, которые ещё не ответили (в состав чата они не входят)
router.get('/chats/:id/pending', async (req, res) => {
  res.json((await dal.all(`SELECT u.id, u.display_name, u.username FROM chat_invites i JOIN users u ON u.id = i.user_id
    JOIN chats c ON c.id = i.chat_id WHERE i.chat_id = ? AND c.fed_instance IS NULL ORDER BY i.created_at`, Number(req.params.id))));
});
router.get('/chats/:id/members', async (req, res) => {
  const members = (await dal.all(`
    SELECT u.id, u.username, u.display_name, cm.joined_at, (u.is_bot = 2) AS federated, (u.is_bot = 3) AS guest FROM users u
    JOIN chat_members cm ON cm.user_id = u.id WHERE cm.chat_id = ? ORDER BY cm.joined_at
  `, req.params.id)).map(m => ({ ...m, federated: !!m.federated, guest: !!m.guest }));
  res.json(members);
});

// ── Кэш последней версии клиента с GitHub Releases (обновляется раз в 15 минут) ──
let _versionCache = { version: null, fetchedAt: 0 };
const VERSION_CACHE_TTL = 15 * 60 * 1000;

// Возвращает последнюю версию клиента из releases/latest (тег вида c1.4.x → 1.4.x).
// Используется для сравнения с clientVersion, которую клиент присылает при подключении.
async function fetchLatestVersion(force = false) {
  const now = Date.now();
  if (!force && _versionCache.version && now - _versionCache.fetchedAt < VERSION_CACHE_TTL) {
    return _versionCache.version;
  }
  try {
    const token = (await dal.get("SELECT value FROM settings WHERE key = 'github_token'"))?.value;
    const headers = { 'User-Agent': 'Electron-Admin', 'Accept': 'application/vnd.github.v3+json' };
    if (token) headers['Authorization'] = `Bearer ${token}`;
    const data = await new Promise((resolve, reject) => {
      const req = https.request({
        hostname: 'api.github.com',
        path: '/repos/bolgov0zero/Electron-Messenger/releases/latest',
        headers,
      }, res => {
        ghNote(res);
        let body = '';
        res.on('data', c => body += c);
        res.on('end', () => { try { resolve(JSON.parse(body)); } catch { reject(new Error('parse')); } });
      });
      req.on('error', reject);
      req.end();
    });
    if (data.tag_name) {
      _versionCache = { version: data.tag_name.replace(/^[a-zA-Z]+/, ''), fetchedAt: now };
    }
  } catch {}
  return _versionCache.version;
}

// Список подключённых клиентов + последняя версия с GitHub
router.get('/clients', async (req, res) => {
  const clients = getClients();
  const latestVersion = await fetchLatestVersion(req.query.force === 'true');
  // latestVersion — для приложений, которые обновляются только с GitHub; catalog — что раздаёт сам сервер
  res.json({ clients, latestVersion, ...(await require('../updates').catalog()) });
});

// Журнал приложения (diag.log): в нём общие строки и строки учётных записей этого сервера. Ничего не хранится,
// и в аудит-лог такие запросы не пишутся
router.get('/clients/:connId/log', async (req, res) => {
  const connId = Number(req.params.connId);
  const meta = getConnMeta(connId);
  if (!meta) return res.status(404).json({ error: 'Приложение уже не в сети' });
  if (!meta.journal) return res.status(400).json({ error: 'Эта версия приложения не присылает журнал' });
  const text = await requestLog(connId);
  if (text === null) return res.status(504).json({ error: 'Приложение не ответило' });
  res.set('Cache-Control', 'no-store');
  res.json({ text });
});

// ── Доверенные прокси ──
// Менеджеру недоступно: доверенный прокси вправе называть любой адрес клиента
const netutil = require('../netutil');
function proxyState(req) {
  const via = req.socket?.remoteAddress;
  return {
    ...netutil.info(),
    // Как сервер видит того, кто сейчас смотрит: по этому и понятно, верно ли настроено
    you: { via: netutil.plain(via), ip: netutil.plain(req.ip), proxied: !!req.headers['x-forwarded-for'], trusted: netutil.trust(via, 0) },
  };
}
router.get('/proxy', (req, res) => res.json(proxyState(req)));
router.put('/proxy', async (req, res) => {
  if (netutil.fixed) return res.status(400).json({ error: 'Правило задано переменной TRUST_PROXY службы — измените её' });
  const list = req.body?.list;
  if (!Array.isArray(list) || list.length > 20) return res.status(400).json({ error: 'Нужен список не длиннее 20 адресов' });
  const bad = list.find(x => typeof x !== 'string' || !netutil.checkEntry(x));
  if (bad !== undefined) return res.status(400).json({ error: `«${String(bad).slice(0, 60)}» — не адрес и не подсеть (маска не короче /8)` });
  const before = netutil.info().list;
  const saved = netutil.setTrusted(list);
  await dal.run('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)', 'trusted_proxies', saved.join(','));
  require('../ws').refreshClientIps();
  // По записи на адрес: в аудит-логе действие названо словами, рядом — только адрес, чтобы он не обрезался в колонке.
  // В журнале сервера — то же и что от этого меняется
  for (const x of saved.filter(x => !before.includes(x))) {
    logAudit(req, 'server', 'Добавлен доверенный прокси', x);
    console.log(`[Прокси] добавлен доверенный прокси ${x} (@${req.user.username}): адреса клиентов за ним берутся из X-Forwarded-For`);
  }
  for (const x of before.filter(x => !saved.includes(x))) {
    logAudit(req, 'server', 'Убран доверенный прокси', x);
    console.log(`[Прокси] убран доверенный прокси ${x} (@${req.user.username}): клиенты за ним видны под адресом самого прокси`);
  }
  res.json(proxyState(req));
});

// ── Настройки ──
router.get('/settings', async (req, res) => {
  const rows = await dal.all('SELECT key, value FROM settings');
  const settings = Object.fromEntries(rows.map(r => [r.key, r.value]));
  // Маскируем токен
  if (settings.github_token) settings.github_token_set = true;
  delete settings.github_token;
  // Секреты не должны уходить в браузер даже админу
  delete settings.jwt_secret;
  // Секрет сервера звонков показывается только по паролю админа (POST /api/admin/calls/credentials); личные настройки звонков людей здесь не нужны
  delete settings.calls_secret;
  for (const k of Object.keys(settings)) if (k.startsWith('calls_prefs_')) delete settings[k];
  delete settings.vapid_private;
  delete settings.fed_priv;
  res.json(settings);
});

// Что можно записать в настройку. Пустая строка стирает значение (для списков «не разрешено ничего»)
const wholeIn = (min, max) => v => /^\d+$/.test(v) && Number(v) >= min && Number(v) <= max;
const extList = v => v.split(',').every(x => !x.trim() || /^\.?[a-z0-9]{1,10}$/i.test(x.trim()));
const SETTING_RULES = {
  edit_time_limit: [wholeIn(1, 315360000), 'Срок правки — целое число секунд'],
  upload_image_max_size: [wholeIn(1, 500), 'Размер картинок — от 1 до 500 МБ'],
  upload_video_max_size: [wholeIn(1, 500), 'Размер видео — от 1 до 500 МБ'],
  upload_file_max_size: [wholeIn(1, 500), 'Размер файлов — от 1 до 500 МБ'],
  upload_image_extensions: [extList, 'Расширения — латиница и цифры через запятую'],
  upload_video_extensions: [extList, 'Расширения — латиница и цифры через запятую'],
  upload_file_extensions: [extList, 'Расширения — латиница и цифры через запятую'],
  upload_file_lifetime: [wholeIn(0, 3650), 'Срок хранения файлов — от 0 до 3650 дней'],
  backup_retention_days: [wholeIn(0, 3650), 'Срок хранения копий — от 0 до 3650 дней'],
  backup_schedule_days: [v => v.split(',').every(d => /^[0-6]$/.test(d.trim())), 'Дни копий — числа от 0 до 6'],
  backup_schedule_time: [v => /^([01]\d|2[0-3]):[0-5]\d$/.test(v), 'Время копий — ЧЧ:ММ'],
};

router.put('/settings', async (req, res) => {
  const allowed = ['github_token', 'edit_time_limit', 'status_window_days',
    'upload_image_max_size', 'upload_image_extensions',
    'upload_video_max_size', 'upload_video_extensions',
    'upload_file_max_size', 'upload_file_extensions', 'upload_file_lifetime',
    'backup_schedule_days', 'backup_schedule_time', 'backup_retention_days',
    ];
  const upsert = 'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)';
  const del = 'DELETE FROM settings WHERE key = ?';
  // «Окно времени статуса»: допустимо только целое число дней от 0 (0 — время не хранить)
  const statusDays = 'status_window_days' in req.body ? Math.floor(Number(req.body.status_window_days)) : null;
  if (statusDays !== null && !(statusDays >= 0 && statusDays <= 365)) return res.status(400).json({ error: 'Окно времени статуса — от 0 до 365 дней' });
  // Всё проверяется до записи: неверное значение не должно сохранить половину запроса
  const values = {};
  for (const key of allowed) {
    if (!(key in req.body)) continue;
    const raw = req.body[key];
    if (raw !== null && typeof raw !== 'string' && typeof raw !== 'number') return res.status(400).json({ error: `Неверное значение: ${key}` });
    const val = String(raw ?? '').trim();
    const rule = SETTING_RULES[key];
    if (val && rule && !rule[0](val)) return res.status(400).json({ error: rule[1] });
    values[key] = val;
  }
  const prevStatusDays = statusDays !== null ? Number((await dal.get("SELECT value FROM settings WHERE key = 'status_window_days'"))?.value ?? require('../statusmarks').DEFAULT_DAYS) : null;
  const keepEmpty = ['upload_image_extensions', 'upload_video_extensions', 'upload_file_extensions', 'upload_file_lifetime', 'backup_retention_days'];
  for (const [key, val] of Object.entries(values)) {
    if (val || keepEmpty.includes(key)) await dal.run(upsert, key, val);
    else await dal.run(del, key);
  }
  if (statusDays !== null) await require('../statusmarks').windowChanged(prevStatusDays, statusDays);
  _versionCache = { version: null, fetchedAt: 0 }; // сбросить кэш
  logAudit(req, 'server', 'Изменение настроек', Object.keys(req.body).filter(k => allowed.includes(k)).join(', ') || '—');
  res.json({ ok: true });
});

// Принудительное обновление — сервер сам находит нужный ассет по платформе клиента
router.post('/clients/:connId/force-update', async (req, res) => {
  const connId = Number(req.params.connId);
  const meta = getConnMeta(connId);
  const platform = meta?.osPlatform || '';
  // Сервер раздаёт обновления сам: приложению, которое это умеет, называем раздаваемую версию
  if (meta?.updates) {
    const updates = require('../updates');
    const { managed, row } = await updates.offer(meta.channel);
    if (managed) {
      if (!row) return res.status(409).json({ error: 'Никакая версия не раздаётся' });
      if (!updates.filesOf(row)[platform]) return res.status(409).json({ error: 'В раздаваемой версии нет файла для этой системы' });
      if (updates.compare(row.version, meta.clientVersion) <= 0) return res.status(409).json({ error: `Уже стоит ${meta.clientVersion}` });
      initUpdateProgress(connId, row.version);
      sendToConn(connId, { type: 'force_update', version: row.version });
      logAudit(req, 'server', 'Принудительное обновление клиента', `${meta.hostname || `conn #${connId}`} → ${row.version}`);
      return res.json({ ok: true, version: row.version });
    }
  }
  let downloadUrl = null;
  try {
    const token = (await dal.get("SELECT value FROM settings WHERE key = 'github_token'"))?.value;
    const headers = { 'User-Agent': 'Electron-Admin', 'Accept': 'application/vnd.github.v3+json' };
    if (token) headers['Authorization'] = `Bearer ${token}`;
    const data = await new Promise((resolve, reject) => {
      const req2 = https.request({ hostname: 'api.github.com', path: '/repos/bolgov0zero/Electron-Messenger/releases/latest', headers }, r => {
        ghNote(r);
        let body = ''; r.on('data', c => body += c); r.on('end', () => { try { resolve(JSON.parse(body)); } catch { reject(); } });
      });
      req2.on('error', reject);
      req2.end();
    });
    const assets = data.assets || [];
    // Выбираем ассет по платформе; для Linux предпочитаем x86_64 если платформа не arm
    const asset = platform === 'win32'  ? assets.find(a => /\.exe$/i.test(a.name))
                : platform === 'darwin' ? assets.find(a => /\.dmg$/i.test(a.name))
                : assets.find(a => /\.deb$/i.test(a.name));
    downloadUrl = asset?.browser_download_url || null;
  } catch {}
  initUpdateProgress(connId);
  sendToConn(connId, { type: 'force_update', downloadUrl });
  logAudit(req, 'server', 'Принудительное обновление клиента', meta?.hostname || `conn #${connId}`);
  res.json({ ok: true, downloadUrl });
});

router.get('/updates/progress', (req, res) => {
  res.json(getUpdateProgress());
});

// Завершить ВСЕ сессии пользователя (все устройства).
// Отметка нужна для выключенных клиентов: сообщение по соединению до них
// не дойдёт, а при следующем запуске старый токен уже не подойдёт.
router.post('/users/:id/logout', async (req, res) => {
  const userId = Number(req.params.id);
  if (!(await dal.get('SELECT 1 FROM users WHERE id = ?', userId || 0))) return res.status(404).json({ error: 'Пользователь не найден' });
  await dal.run('UPDATE users SET sessions_valid_from = unixepoch() WHERE id = ?', userId);
  await require('../devices').revokeAll(userId);   // иначе устройства тут же вошли бы обратно по своим ключам
  sendTo(userId, { type: 'force_logout' });
  require('../ws').dropSessions(userId);   // и соединения без ключа устройства: команду выхода можно не выполнить
  const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—';
  logAudit(req, 'security', 'Завершение всех сессий', name);
  res.json({ ok: true });
});

// Устройства пользователя (ключи для входа без пароля, см. devices.js): список, отзыв одного, отзыв всех
const devName = async id => (await dal.get('SELECT display_name FROM users WHERE id = ?', id))?.display_name || '—';
router.get('/users/:id/devices', async (req, res) => {
  const userId = Number(req.params.id);
  if (!(await dal.get('SELECT 1 FROM users WHERE id = ?', userId))) return res.status(404).json({ error: 'Пользователь не найден' });
  res.json({ devices: await require('../devices').list(userId), now: Math.floor(Date.now() / 1000) });
});
router.post('/users/:id/devices/revoke-all', async (req, res) => {
  const userId = Number(req.params.id);
  const n = await require('../devices').revokeAll(userId);
  logAudit(req, 'security', 'Отозваны все устройства', await devName(userId));
  res.json({ ok: true, revoked: n });
});
router.post('/users/:id/devices/:keyId/revoke', async (req, res) => {
  const userId = Number(req.params.id);
  const row = await require('../devices').revoke(userId, Number(req.params.keyId));
  if (!row) return res.status(404).json({ error: 'Не найдено' });
  logAudit(req, 'security', row.kind === 'profile' ? 'Запрещена регистрация устройств' : 'Отозвано устройство', `${await devName(userId)}: ${row.name}`);
  res.json({ ok: true });
});
router.post('/users/:id/devices/:keyId/allow', async (req, res) => {
  const userId = Number(req.params.id);
  if (!(await require('../devices').allow(userId, Number(req.params.keyId)))) return res.status(404).json({ error: 'Не найдено' });
  logAudit(req, 'security', 'Разрешена регистрация устройств', await devName(userId));
  res.json({ ok: true });
});

router.post('/users/:id/devices/:keyId/delete', async (req, res) => {
  const userId = Number(req.params.id);
  const row = await dal.get("SELECT name FROM device_keys WHERE id = ? AND user_id = ? AND kind = 'device'", Number(req.params.keyId), userId);
  if (!row || !(await require('../devices').remove(userId, Number(req.params.keyId)))) return res.status(404).json({ error: 'Удалить можно только отозванное устройство' });
  logAudit(req, 'security', 'Удалено устройство', `${await devName(userId)}: ${row.name}`);
  res.json({ ok: true });
});

// Блокировка / разблокировка пользователя
router.post('/users/:id/ban', async (req, res) => {
  const userId = Number(req.params.id);
  if (userId === req.user.id) return res.status(400).json({ error: 'Себя заблокировать нельзя' });
  if (!(await dal.get('SELECT 1 FROM users WHERE id = ?', userId))) return res.status(404).json({ error: 'Пользователь не найден' });
  await dal.run('UPDATE users SET banned = 1, sessions_valid_from = unixepoch() WHERE id = ?', userId);
  await require('../devices').revokeAll(userId);
  sendTo(userId, { type: 'force_logout' });
  require('../ws').dropSessions(userId);
  try { await require('../fedspaces').membersChanged(); } catch {}
  const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—';
  logAudit(req, 'moderation', 'Блокировка пользователя', name);
  res.json({ ok: true });
});

router.post('/users/:id/unban', async (req, res) => {
  const userId = Number(req.params.id);
  await dal.run('UPDATE users SET banned = 0 WHERE id = ?', userId);
  try { await require('../fedspaces').membersChanged(); } catch {}
  const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—';
  logAudit(req, 'moderation', 'Разблокировка пользователя', name);
  res.json({ ok: true });
});

// Требовать 2FA для входа в админ-панель — имеет смысл только для админов;
// сама настройка (секрет/QR) происходит у самого пользователя при следующем
// входе в админку, не здесь.
router.patch('/users/:id/totp', async (req, res) => {
  const userId = Number(req.params.id);
  const user = await dal.get('SELECT display_name, is_admin FROM users WHERE id = ?', userId);
  if (!user) return res.status(404).json({ error: 'Not found' });
  const required = !!req.body.required;
  await dal.run('UPDATE users SET totp_required = ? WHERE id = ?', required ? 1 : 0, userId);
  logAudit(req, 'security', required ? 'Включено требование 2FA' : 'Отключено требование 2FA', user.display_name);
  res.json({ ok: true });
});

// Право отправлять объявления из клиента. Клиент узнаёт о смене сразу, если человек в сети
router.patch('/users/:id/announce', async (req, res) => {
  const userId = Number(req.params.id);
  const user = await dal.get('SELECT display_name FROM users WHERE id = ?', userId);
  if (!user) return res.status(404).json({ error: 'Not found' });
  const allowed = !!req.body.allowed;
  await dal.run('UPDATE users SET can_announce = ? WHERE id = ?', allowed ? 1 : 0, userId);
  logAudit(req, 'security', allowed ? 'Включено право отправлять объявления' : 'Отключено право отправлять объявления', user.display_name);
  sendTo(userId, { type: 'perms', can_announce: allowed });
  res.json({ ok: true });
});

// Право создавать ссылки на видеозвонок для гостей. Клиент узнаёт о смене сразу, если человек в сети
router.patch('/users/:id/call-links', async (req, res) => {
  const userId = Number(req.params.id);
  const user = await dal.get('SELECT display_name FROM users WHERE id = ?', userId);
  if (!user) return res.status(404).json({ error: 'Not found' });
  const allowed = !!req.body.allowed;
  await dal.run('UPDATE users SET can_call_links = ? WHERE id = ?', allowed ? 1 : 0, userId);
  logAudit(req, 'security', allowed ? 'Включено право создавать ссылки на видеозвонок' : 'Отключено право создавать ссылки на видеозвонок', user.display_name);
  sendTo(userId, { type: 'perms', can_call_links: allowed });
  res.json({ ok: true });
});

// Сброс 2FA — на случай утерянного приложения-аутентификатора. При следующем
// входе в админку пользователь настраивает её заново (требование остаётся,
// если было включено).
router.post('/users/:id/totp/reset', async (req, res) => {
  const userId = Number(req.params.id);
  const user = await dal.get('SELECT display_name FROM users WHERE id = ?', userId);
  if (!user) return res.status(404).json({ error: 'Not found' });
  await dal.run('UPDATE users SET totp_secret = NULL, totp_pending_secret = NULL WHERE id = ?', userId);
  logAudit(req, 'security', 'Сброс 2FA', user.display_name);
  res.json({ ok: true });
});

// Принудительный выход
router.post('/clients/:connId/force-logout', (req, res) => {
  const connId = Number(req.params.connId);
  const meta = getConnMeta(connId);
  sendToConn(connId, { type: 'force_logout' });
  logAudit(req, 'security', 'Принудительный выход клиента', meta?.hostname || `conn #${connId}`);
  res.json({ ok: true });
});

// Принудительный перезапуск клиента (только Electron: app.relaunch + exit)
router.post('/clients/:connId/force-restart', (req, res) => {
  const connId = Number(req.params.connId);
  const meta = getConnMeta(connId);
  sendToConn(connId, { type: 'force_restart' });
  logAudit(req, 'server', 'Принудительный перезапуск клиента', meta?.hostname || `conn #${connId}`);
  res.json({ ok: true });
});

// Перезапуск службы PostgreSQL на этом сервере: на несколько секунд обрывает все соединения
router.post('/system/restart-postgres', async (req, res) => {
  if (!dal.pg) return res.status(400).json({ error: 'Сервер работает не на PostgreSQL' });
  const unit = await require('../pgmon').unit();
  if (!unit) return res.status(400).json({ error: 'PostgreSQL установлен не на этом сервере: перезапустить его отсюда нельзя' });
  const { exec } = require('child_process');
  exec(`systemctl is-active ${unit}`, (err, stdout) => {
    if ((stdout || '').trim() !== 'active') return res.status(400).json({ error: 'Служба PostgreSQL не активна' });
    logAudit(req, 'server', 'Перезапуск PostgreSQL', unit);
    res.json({ ok: true });
    setTimeout(() => exec(`systemctl restart ${unit}`), 300);
  });
});

// Перезапуск службы systemd
router.post('/system/restart', (req, res) => {
  const { exec } = require('child_process');
  exec('systemctl is-active electron', (err, stdout) => {
    const active = (stdout || '').trim();
    if (active !== 'active' && active !== 'activating') {
      return res.status(400).json({ error: 'Служба electron не активна или не найдена. Перезапуск невозможен.' });
    }
    monitor.addEvent('restart');
    logAudit(req, 'server', 'Перезапуск сервера', null);
    res.json({ ok: true });
    setTimeout(() => exec('systemctl restart electron'), 300);
  });
});

// Версия сервера
function semverGt(a, b) {
  if (!a || !b) return false;
  const n = v => v.replace(/^[^\d]*/, '').split('.').map(Number);
  const [am, an, ap] = n(a), [bm, bn, bp] = n(b);
  return am !== bm ? am > bm : an !== bn ? an > bn : ap > bp;
}

// Остаток лимита запросов к GitHub — то, что GitHub сам насчитал для этого токена (или для адреса
// сервера, если токена нет). Запрос /rate_limit в лимит не засчитывается, поэтому опрос ничего не тратит
router.get('/github/rate', async (req, res) => {
  const token = (await dal.get("SELECT value FROM settings WHERE key = 'github_token'"))?.value;
  const headers = { 'User-Agent': 'Electron-Admin', 'Accept': 'application/vnd.github.v3+json' };
  if (token) headers['Authorization'] = `Bearer ${token}`;
  let done = false;
  const finish = (code, body) => { if (done) return; done = true; clearTimeout(timer); res.status(code).json(body); };
  const req2 = https.request({ hostname: 'api.github.com', path: '/rate_limit', headers }, r => {
    let body = '';
    r.on('data', c => body += c);
    r.on('end', () => {
      if (r.statusCode === 401) return finish(502, { error: 'GitHub не принял токен' });
      try {
        const c = JSON.parse(body).resources.core;
        let limit = c.limit, remaining = c.remaining, reset = c.reset;
        // Заголовки настоящих ответов точнее отдельного /rate_limit: у него бывает «чистое» окно с расходом 0
        // и сбросом через час, хотя запросы уже идут. Пока окно из заголовков не закончилось, берём меньший остаток
        if (_ghSeen && _ghSeen.reset * 1000 > Date.now() && _ghSeen.remaining < remaining) {
          limit = _ghSeen.limit || limit; remaining = _ghSeen.remaining; reset = _ghSeen.reset;
        }
        const cut = Date.now() - 3600_000;
        finish(200, { limit, remaining, used: limit - remaining, reset, authenticated: !!token, own: _ghCalls.filter(t => t > cut).length });
      } catch { finish(502, { error: 'GitHub вернул неожиданный ответ' }); }
    });
  });
  const timer = setTimeout(() => { req2.destroy(); finish(504, { error: 'GitHub не ответил' }); }, 8000);
  req2.on('error', () => finish(502, { error: 'Нет связи с GitHub' }));
  req2.end();
});

router.get('/server/version', async (req, res) => {
  const local = getLocalVersion();
  const remote = await fetchRemoteVersion();
  const hasUpdate = semverGt(remote, local);
  // «Что нового» — описание последнего релиза: в репозитории оно одно и переписывается каждым релизом
  const notes = hasUpdate ? await fetchRepoFile('RELEASE_NOTES.md') : null;
  res.json({ current: local, latest: remote, hasUpdate, notes: notes ? notes.trim().slice(0, 4000) : null });
});

// Обновление сервера с GitHub
router.post('/server/update', (req, res) => {
  const { exec } = require('child_process');
  // Проверяем, что служба управляется systemd и активна — иначе перезапуск после
  // обновления не сработает (например, установка без root), а админка не должна
  // рапортовать ложный успех.
  exec('systemctl is-active electron', (err, stdout) => {
    const active = (stdout || '').trim();
    if (active !== 'active' && active !== 'activating') {
      return res.status(400).json({ error: 'Служба electron не активна или не найдена. Обновление невозможно.' });
    }
    const updateSh = path.join(__dirname, '..', '..', 'update.sh');
    // Обновление запускается ОТДЕЛЬНЫМ транзиентным юнитом через systemd-run.
    // Раньше скрипт был дочерним процессом самого сервера и жил в его cgroup:
    // при перезапуске службы systemd убивал всю группу — установка обрывалась
    // на середине, оставляя недописанный better_sqlite3.node, и служба уходила
    // в цикл падений с SIGBUS. Транзиентный юнит переживает перезапуск сервера.
    // Файл шагов — с чистого листа: update.sh дописывает в него строки по ходу работы
    try { fs.writeFileSync(UPDATE_STATUS_FILE, ''); } catch {}
    const cmd = `systemd-run --unit=electron-update --collect --description="Обновление Electron" --setenv=UPDATE_STATUS_FILE=${JSON.stringify(UPDATE_STATUS_FILE)} /bin/bash ${JSON.stringify(updateSh)}`;
    // Отметка на графиках: всплеск нагрузки и разрыв при перезапуске — это обновление
    monitor.addEvent('update');
    // Какую версию ставили — для подписи события на таймлайне главной
    const toVer = typeof req.body?.target === 'string' ? req.body.target.replace(/[^\w.\-]/g, '').slice(0, 20) : '';
    logAudit(req, 'server', 'Обновление сервера', toVer ? `до версии ${toVer}` : null);
    res.json({ ok: true });
    setTimeout(() => exec(cmd, (err, stdout, stderr) => {
      if (err) {
        console.error('[Update] не удалось запустить обновление:', err.message, '\n', stderr);
        console.error('[Update] журнал обновления: journalctl -u electron-update');
        try { fs.appendFileSync(UPDATE_STATUS_FILE, `${Math.floor(Date.now() / 1000)} result failed не удалось запустить обновление\n`); } catch {}
      } else {
        console.log('[Update] обновление запущено отдельным юнитом electron-update');
      }
    }), 300);
  });
});

// Ход обновления: что update.sh записал в файл шагов. Пока служба перезапускается,
// сервер недоступен — админка это переживает и дочитывает шаги, когда он вернётся.
router.get('/server/update-status', (req, res) => {
  const steps = {};
  let result = null, error = null, startedAt = null;
  let text = '';
  try { text = fs.readFileSync(UPDATE_STATUS_FILE, 'utf8'); } catch {}
  for (const line of text.split('\n')) {
    const m = line.match(/^(\d+) (\w+) (\w+) ?(.*)$/);
    if (!m) continue;
    const [, t, step, state, msg] = m;
    if (!startedAt) startedAt = Number(t) * 1000;
    if (step === 'result') { result = state; if (msg) error = msg; continue; }
    steps[step] = { state, msg: msg || null };
    if (state === 'failed' && msg) error = msg;
  }
  res.json({ version: getLocalVersion(), running: RUNNING_VERSION, startedAt, steps, result, error });
});

// История релизов — читается из RELEASE_HISTORY.md (не из git log: коммиты
// переписывать нельзя, а вид нужен причёсанный — см. ../../RELEASE_HISTORY.md
// в корне репозитория). Формат одной записи:
//   ## c2.15.54 / s1.2.383 — 2 октября 2026 г.
//
//   **Добавлено**
//   - пункт
//   **Исправлено**
//   - пункт
// Новые записи дописываются СВЕРХУ при каждом релизе, в том же формате.
router.get('/release-notes', (req, res) => {
  const filePath = path.join(__dirname, '..', '..', '..', 'RELEASE_HISTORY.md');
  let content;
  try {
    content = fs.readFileSync(filePath, 'utf8');
  } catch (e) {
    return res.json({ server: [], client: [] });
  }
  const server = [], client = [];
  const blocks = content.split(/\n(?=## )/);
  for (const block of blocks) {
    const header = /^##\s+(.+?)\s+—\s+(.+)$/m.exec(block);
    if (!header) continue;
    const [, verPart, dateLabel] = header;
    const cMatch = /c([\d.]+)/.exec(verPart);
    const sMatch = /s([\d.]+)/.exec(verPart);
    const sections = [];
    const sectionRe = /\*\*(.+?)\*\*\n((?:- .+\n?)+)/g;
    let m;
    while ((m = sectionRe.exec(block))) {
      sections.push({ label: m[1], items: m[2].split('\n').filter(Boolean).map(l => l.replace(/^- /, '')) });
    }
    const entry = { dateLabel, sections };
    if (cMatch) client.push({ ...entry, version: cMatch[1] });
    if (sMatch) server.push({ ...entry, version: sMatch[1] });
  }
  res.json({ server, client });
});

// Аудит-лог: последние N действий, новые сверху. Фильтрация по категории и
// поиск — на клиенте, как у страницы «Файлы» (один запрос, дальше всё в JS).
router.get('/audit-log', async (req, res) => {
  const rows = await dal.all(`
    SELECT a.id, a.category, a.action, a.target, a.ip, a.created_at,
      CASE WHEN a.actor_id IS NULL THEN 'Система' ELSE COALESCE(u.display_name, 'Удалённый аккаунт') END as actor_name, u.tag as actor_tag, a.actor_id
    FROM admin_audit_log a LEFT JOIN users u ON u.id = a.actor_id
    ORDER BY a.id DESC LIMIT ?
  `, Math.max(1, Math.min(1000, Number(req.query.limit) || 1000)));
  const avatarDir = path.join(path.dirname(DB_PATH), 'avatar');
  res.json(rows.map(r => ({ ...r, ...describe(r), actor_has_avatar: r.actor_id ? fs.existsSync(path.join(avatarDir, `${r.actor_id}.jpg`)) : false })));
});

// ── Главная: живые графики и сводка ──

// Точки графиков. Первый запрос — весь последний час, дальше только новые (since)
router.get('/monitor', async (req, res) => {
  // На PostgreSQL вместе с точками electron отдаём свежую нагрузку службы базы: блок «Службы» обновляется одним шагом
  res.json({ ...(await monitor.snapshot(req.query.since)), ws: getConnCount(), ...(dal.pg ? { pgService: require('../pgmon').service() } : {}) });
});

// Раскрытые графики процессора, отклика и числа людей в сети: сутки, неделя, месяц, год.
// Считается по пятиминуткам из базы; длинные периоды кэшируем, чтобы опрос не нагружал сервер
const METRICS_TTL = { '24h': 5e3, '7d': 30e3, '30d': 60e3, '1y': 5 * 60e3 };
const metricsCache = new Map();
router.get('/metrics', async (req, res) => {
  const range = METRICS_TTL[req.query.range] ? req.query.range : '24h';
  const hit = metricsCache.get(range);
  if (hit && Date.now() - hit.at < METRICS_TTL[range]) return res.json(hit.data);
  const data = await monitor.history(range);
  metricsCache.set(range, { at: Date.now(), data });
  res.json(data);
});

// События для таймлайна на главной: обновления и перезапуски сервера (из аудита) и системные
// объявления (из журнала объявлений). from и to — миллисекунды
router.get('/timeline', async (req, res) => {
  const to = Number(req.query.to) || Date.now();
  const from = Math.max(Number(req.query.from) || to - 86400000, to - 400 * 86400000);
  const f = Math.floor(from / 1000), t = Math.floor(to / 1000);
  const out = [];
  const audit = await dal.all(`
    SELECT a.action, a.target, a.created_at, u.display_name AS actor
    FROM admin_audit_log a LEFT JOIN users u ON u.id = a.actor_id
    WHERE a.action IN ('Обновление сервера', 'Перезапуск сервера') AND a.created_at BETWEEN ? AND ?
    ORDER BY a.created_at`, f, t);
  for (const a of audit) {
    const upd = a.action === 'Обновление сервера';
    out.push({ t: a.created_at * 1000, type: 'upd', title: upd ? 'Обновление сервера' : 'Перезапуск службы',
      text: upd && a.target ? a.target : '', meta: a.actor ? `выполнил ${a.actor}` : '' });
  }
  const KIND = { popup: 'всплывающее', banner: 'полоса', chat: 'в чаты' };
  const anns = await dal.all('SELECT kind, text, target, targets, sent_at FROM announcements WHERE sent_at IS NOT NULL AND sent_at BETWEEN ? AND ? ORDER BY sent_at', f, t);
  const plural = (n, a, b, c) => { const x = n % 100, y = x % 10; return x > 10 && x < 20 ? c : y === 1 ? a : y >= 2 && y <= 4 ? b : c; };
  for (const a of anns) {
    let ids = []; try { ids = JSON.parse(a.targets || '[]'); } catch {}
    const who = a.target === 'all' ? (a.kind === 'chat' ? 'во все группы и комнаты' : 'всем')
      : a.kind === 'chat' ? `${ids.length} ${plural(ids.length, 'чат', 'чата', 'чатов')}` : `${ids.length} ${plural(ids.length, 'получатель', 'получателя', 'получателей')}`;
    out.push({ t: a.sent_at * 1000, type: 'sys', title: 'Системное сообщение', text: `«${String(a.text).replace(/\s+/g, ' ').slice(0, 140)}»`, meta: `${KIND[a.kind] || a.kind} · ${who}` });
  }
  out.sort((x, y) => x.t - y.t);
  res.json(out.slice(-3000));
});

// Тепловая карта: сколько сообщений в среднем приходится на каждый час каждого дня недели за 30 дней
const heatCache = new Map();
router.get('/heatmap', async (req, res) => {
  const tz = Math.max(-840, Math.min(840, Math.round(Number(req.query.tz) || 0)));
  const hit = heatCache.get(tz);
  if (hit && Date.now() - hit.at < 5 * 60e3) return res.json(hit.data);
  const off = tz * 60, days = 30, since = Math.floor(Date.now() / 1000) - days * 86400;
  const rows = await dal.all(`
    SELECT CAST(strftime('%w', sent_at + ?, 'unixepoch') AS INTEGER) AS d, CAST(strftime('%H', sent_at + ?, 'unixepoch') AS INTEGER) AS h, COUNT(*) AS n
    FROM messages WHERE deleted = 0 AND sent_at >= ? GROUP BY d, h`, off, off, since);
  // сколько раз каждый день недели встретился в окне — чтобы получить среднее, а не сумму
  const seen = Array(7).fill(0);
  for (let i = 0; i < days; i++) seen[new Date(Date.now() + off * 1000 - i * 86400000).getUTCDay()]++;
  const matrix = Array.from({ length: 7 }, () => Array(24).fill(0));      // строки: пн … вс
  for (const r of rows) matrix[(r.d + 6) % 7][r.h] = Math.round(r.n / (seen[r.d] || 1) * 10) / 10;
  const data = { days, matrix, max: Math.max(1, ...matrix.flat()) };
  heatCache.set(tz, { at: Date.now(), data });
  res.json(data);
});

// Сводка: сервер, служба, хранилище и чат. Опрашивается реже графиков
router.get('/overview', async (req, res) => {
  const count = async sql => (await dal.get(sql)).c;

  // Кто в сети: соединения по людям — у одного человека бывает и компьютер, и телефон
  const avatarDir = path.join(path.dirname(DB_PATH), 'avatar');
  const byUser = new Map();
  for (const c of getClients()) {
    const u = byUser.get(c.userId) || { id: c.userId, name: c.displayName, since: c.connectedAt, clients: [] };
    u.since = Math.min(u.since, c.connectedAt);
    u.clients.push({ version: c.clientVersion, platform: c.osPlatform, hostname: c.hostname });
    byUser.set(c.userId, u);
  }
  // Менеджер администраторов не видит и в списке «в сети»
  const hidden = req.user.is_manager ? new Set((await dal.all('SELECT id FROM users WHERE is_admin = 1')).map(r => r.id)) : new Set();
  const online = [...byUser.values()]
    .filter(u => !hidden.has(u.id))
    .sort((a, b) => b.since - a.since)
    .map(u => ({ ...u, has_avatar: fs.existsSync(path.join(avatarDir, `${u.id}.jpg`)) }));

  if (req.user.is_manager) {
    // Менеджеру — только число людей и чатов и список «в сети»: без сведений о сервере, службе и хранилище
    return res.json({ manager: true, chat: {
      users: (await count('SELECT COUNT(*) AS c FROM users WHERE (is_bot IS NULL OR is_bot = 0) AND is_admin = 0')),
      rooms: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='room' AND parent_id IS NULL")),
      groups: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='group'")),
      chats: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='direct' AND system_kind IS NULL")),
      messages: (await count('SELECT COUNT(*) AS c FROM messages WHERE deleted = 0')),
      files: (await filesSummary()).count,
    }, online });
  }

  const storage = await monitor.storageInfo();
  const cacheSize = db ? db.pragma('cache_size', { simple: true }) : 0;
  const pageSize = db ? db.pragma('page_size', { simple: true }) : 0;
  res.json({
    host: monitor.hostInfo(),
    version: RUNNING_VERSION,
    uptime: Math.floor(process.uptime()),
    service: await monitor.serviceInfo(),
    pg: dal.pg ? require('../pgmon').info() : null,
    storage,
    // Отрицательный cache_size — предел в КиБ, положительный — в страницах
    sqliteCacheBytes: cacheSize < 0 ? -cacheSize * 1024 : cacheSize * pageSize,
    chat: {
      users: (await count('SELECT COUNT(*) AS c FROM users WHERE is_bot IS NULL OR is_bot = 0')),
      rooms: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='room' AND parent_id IS NULL")),
      groups: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='group'")),
      chats: (await count("SELECT COUNT(*) AS c FROM chats WHERE type='direct' AND system_kind IS NULL")),
      messages: (await count('SELECT COUNT(*) AS c FROM messages WHERE deleted = 0')),
      // Тот же счёт, что во вкладке «Файлы»: файлы на диске без миниатюр
      files: storage.files.count,
    },
    online,
  });
});

// ── Вебхуки ──
const AVATAR_DIR = path.join(path.dirname(DB_PATH), 'avatar');

function genToken() {
  return crypto.randomBytes(24).toString('base64url');
}

router.get('/webhooks', async (req, res) => {
  const webhooks = await dal.all(`
    SELECT w.id, w.token, w.chat_id, w.created_at,
      u.id as user_id, u.display_name as name, u.tag,
      c.name as chat_name, c.type as chat_type,
      (SELECT COUNT(*) FROM messages m WHERE m.sender_id = w.user_id) as message_count
    FROM webhooks w
    JOIN users u ON u.id = w.user_id
    JOIN chats c ON c.id = w.chat_id
    ORDER BY w.created_at DESC
  `);
  // Сообщения бота по дням за неделю — видно, пишет ли внешняя система. По чату и времени:
  // бот пишет в один чат, и запрос идёт по индексу, а не перебором всех сообщений
  const since = Math.floor(Date.now() / 1000) - 7 * 86400;
  const weekOf = 'SELECT CAST((sent_at - ?) / 86400 AS INTEGER) AS d, COUNT(*) AS n FROM messages WHERE chat_id = ? AND sender_id = ? AND sent_at >= ? GROUP BY d';
  res.json((await Promise.all(webhooks.map(async w => {
    const week = [0, 0, 0, 0, 0, 0, 0];
    (await dal.all(weekOf, since, w.chat_id, w.user_id, since)).forEach(r => { if (r.d >= 0 && r.d < 7) week[r.d] += r.n; });
    return { ...w, week, has_avatar: fs.existsSync(path.join(AVATAR_DIR, `${w.user_id}.jpg`)) };
  }))));
});

router.post('/webhooks', async (req, res) => {
  const { name, tag, chat_id } = req.body;
  if (nameError(name, tag)) return res.status(400).json({ error: nameError(name, tag) });
  if (!name?.trim() || !chat_id) return res.status(400).json({ error: 'Missing fields' });
  const chat = await dal.get("SELECT id FROM chats WHERE id = ? AND type IN ('group', 'room')", Number(chat_id));
  if (!chat) return res.status(400).json({ error: 'Invalid chat: must be a group or room' });

  const botUsername = 'bot_' + crypto.randomBytes(6).toString('hex');
  const token = genToken();

  const botResult = await dal.run("INSERT INTO users (username, password_hash, display_name, is_bot, tag) VALUES (?, ?, ?, 1, ?)", botUsername, '*', name.trim(), tag?.trim() || null);
  const botId = botResult.lastInsertRowid;

  await dal.run('INSERT OR IGNORE INTO chat_members (chat_id, user_id) VALUES (?, ?)', Number(chat_id), botId);

  const whResult = await dal.run('INSERT INTO webhooks (token, user_id, chat_id) VALUES (?, ?, ?)', token, botId, Number(chat_id));
  logAudit(req, 'security', 'Создан вебхук', `«${name.trim()}» → ${(await dal.get('SELECT name FROM chats WHERE id = ?', Number(chat_id)))?.name || 'чат ' + chat_id}`);
  res.json({ id: Number(whResult.lastInsertRowid), token, user_id: Number(botId) });
});

router.delete('/webhooks/:id', async (req, res) => {
  const wh = await dal.get('SELECT w.id, w.user_id, w.chat_id, u.display_name AS bot, c.name AS chat FROM webhooks w LEFT JOIN users u ON u.id = w.user_id LEFT JOIN chats c ON c.id = w.chat_id WHERE w.id = ?', Number(req.params.id));
  if (!wh) return res.status(404).json({ error: 'Not found' });
  await dal.run('DELETE FROM webhooks WHERE id = ?', wh.id);
  // Бот заведён только ради этого вебхука: из комнаты (и её тем) он уходит, его сообщения остаются с именем
  await dal.run('DELETE FROM chat_members WHERE user_id = ?', wh.user_id);
  (await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', wh.chat_id)).forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
  const home = await dal.get('SELECT * FROM chats WHERE id = ?', wh.chat_id);
  if (home) await require('../fedgroups').sendState(home);
  logAudit(req, 'security', 'Удалён вебхук', `«${wh.bot || ''}» → ${wh.chat || '—'}`);
  res.json({ ok: true });
});

router.post('/webhooks/:id/regen-token', async (req, res) => {
  const wh = await dal.get('SELECT w.id, u.display_name AS bot FROM webhooks w LEFT JOIN users u ON u.id = w.user_id WHERE w.id = ?', Number(req.params.id));
  if (!wh) return res.status(404).json({ error: 'Not found' });
  const newToken = genToken();
  await dal.run('UPDATE webhooks SET token = ? WHERE id = ?', newToken, wh.id);
  logAudit(req, 'security', 'Перевыпущен токен вебхука', `«${wh.bot || ''}»`);
  res.json({ ok: true, token: newToken });
});

router.post('/webhooks/:id/avatar', async (req, res) => {
  const wh = await dal.get('SELECT user_id, chat_id FROM webhooks WHERE id = ?', Number(req.params.id));
  if (!wh) return res.status(404).json({ error: 'Not found' });
  const { data } = req.body;
  if (!data) return res.status(400).json({ error: 'Missing data' });
  const buf = Buffer.from(data, 'base64');
  if (!isImgBuf(buf)) return res.status(400).json({ error: 'Not an image' });
  fs.mkdirSync(AVATAR_DIR, { recursive: true });
  fs.writeFileSync(path.join(AVATAR_DIR, `${wh.user_id}.jpg`), buf);
  await broadcast(wh.chat_id, { type: 'avatar_updated', user_id: wh.user_id });
  res.json({ ok: true });
});

// ── Темы ──
router.get('/topics/:roomId', async (req, res) => {
  const roomId = Number(req.params.roomId);
  const room = await dal.get("SELECT id FROM chats WHERE id = ? AND type = 'room' AND parent_id IS NULL", roomId);
  if (!room) return res.status(404).json({ error: 'Not found' });
  const topics = await dal.all('SELECT id, name, position FROM chats WHERE parent_id = ? ORDER BY position, id', roomId);
  res.json((await Promise.all(topics.map(async s => ({
    ...s,
    has_avatar: fs.existsSync(path.join(AVATAR_DIR, `chat_${s.id}.jpg`)),
    message_count: (await dal.get('SELECT COUNT(*) as c FROM messages WHERE chat_id = ?', s.id)).c,
  })))));
});

router.post('/topics', async (req, res) => {
  const { name, room_id } = req.body;
  if (!name?.trim() || !room_id) return res.status(400).json({ error: 'Missing fields' });
  if (nameError(name)) return res.status(400).json({ error: nameError(name) });
  const room = await dal.get("SELECT id FROM chats WHERE id = ? AND type = 'room' AND parent_id IS NULL", Number(room_id));
  if (!room) return res.status(400).json({ error: 'Invalid room' });
  const maxPos = (await dal.get('SELECT COALESCE(MAX(position), -1) as m FROM chats WHERE parent_id = ?', Number(room_id))).m;
  const result = await dal.tx(() => (async () => {
    const r = await dal.run("INSERT INTO chats (type, name, parent_id, position) VALUES ('room', ?, ?, ?)", name.trim(), Number(room_id), maxPos + 1);
    const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', Number(room_id));
    const ins = 'INSERT OR IGNORE INTO chat_members (chat_id, user_id) VALUES (?, ?)';
    for (const { user_id } of members) (await dal.run(ins, r.lastInsertRowid, user_id)) ;
    return r.lastInsertRowid;
  })());
  const { sendTo } = require('../ws');
  (await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', Number(room_id)))
    .forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
  const roomName = (await dal.get('SELECT name FROM chats WHERE id = ?', Number(room_id)))?.name || `#${room_id}`;
  logAudit(req, 'rooms', 'Создание темы', `«${name.trim()}» в «${roomName}»`);
  await require('../fedgroups').sendState((await dal.get('SELECT * FROM chats WHERE id = ?', Number(room_id))));
  res.json({ id: Number(result) });
});

router.patch('/topics/:id', async (req, res) => {
  const sub = await dal.get('SELECT id, parent_id FROM chats WHERE id = ? AND parent_id IS NOT NULL', Number(req.params.id));
  if (!sub) return res.status(404).json({ error: 'Not found' });
  const { name } = req.body;
  if (nameError(name)) return res.status(400).json({ error: nameError(name) });
  if (name?.trim()) {
    const old = await dal.get('SELECT name FROM chats WHERE id = ?', sub.id);
    await dal.run('UPDATE chats SET name = ? WHERE id = ?', name.trim(), sub.id);
    if (old && old.name !== name.trim()) logAudit(req, 'rooms', 'Переименование темы', `«${old.name}» → «${name.trim()}»`);
  }
  const { sendTo } = require('../ws');
  (await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', sub.parent_id))
    .forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
  await require('../fedgroups').sendState((await dal.get('SELECT * FROM chats WHERE id = ?', sub.parent_id)));
  res.json({ ok: true });
});

router.delete('/topics/:id', async (req, res) => {
  const sub = await dal.get('SELECT id, parent_id, name FROM chats WHERE id = ? AND parent_id IS NOT NULL', Number(req.params.id));
  if (!sub) return res.status(404).json({ error: 'Not found' });
  const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', sub.id);
  await deleteChatFiles(sub.id);
  await dal.run('DELETE FROM chats WHERE id = ?', sub.id);
  members.forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
  logAudit(req, 'rooms', 'Удаление темы', `«${sub.name}»`);
  await require('../fedgroups').sendState((await dal.get('SELECT * FROM chats WHERE id = ?', sub.parent_id)));
  res.json({ ok: true });
});

router.post('/topics/:id/avatar', async (req, res) => {
  const sub = await dal.get('SELECT id FROM chats WHERE id = ? AND parent_id IS NOT NULL', Number(req.params.id));
  if (!sub) return res.status(404).json({ error: 'Not found' });
  const { data } = req.body;
  if (!data) return res.status(400).json({ error: 'Missing data' });
  const buf = Buffer.from(data, 'base64');
  if (!isImgBuf(buf)) return res.status(400).json({ error: 'Not an image' });
  fs.writeFileSync(path.join(AVATAR_DIR, `chat_${sub.id}.jpg`), buf);
  await broadcast(sub.id, { type: 'avatar_updated', user_id: 0 });
  res.json({ ok: true });
});

router.post('/topics/reorder', async (req, res) => {
  const { ids } = req.body;
  if (!Array.isArray(ids)) return res.status(400).json({ error: 'Invalid' });
  const upd = 'UPDATE chats SET position = ? WHERE id = ? AND parent_id IS NOT NULL';
  await dal.tx(async () => { for (const [i, id] of ids.entries()) await dal.run(upd, i, id); });
  const first = ids.length && (await dal.get('SELECT parent_id FROM chats WHERE id = ?', ids[0]));
  if (first?.parent_id) await require('../fedgroups').sendState((await dal.get('SELECT * FROM chats WHERE id = ?', first.parent_id)));
  res.json({ ok: true });
});

// ── Файлы ──

// Список файлов: вложения из живых сообщений плюс то, что лежит на диске без
// привязки. Миниатюры (_t.webp у картинок, _t.jpg — кадр-превью у видео) не
// считаются отдельными файлами. Одна функция на
// дашборд и на вкладку — иначе счётчики расходятся, как было с миниатюрами.
async function collectFiles() {
  const msgs = await dal.all(`
    SELECT m.id, m.chat_id, m.attachment, m.sent_at, m.sender_id,
           u.display_name as sender_name, c.name as chat_name, c.type as chat_type
    FROM messages m
    LEFT JOIN users u ON u.id = m.sender_id
    LEFT JOIN chats c ON c.id = m.chat_id
    WHERE m.attachment IS NOT NULL AND m.deleted = 0
  `);

  const fileMap = new Map();
  let seen = 0;
  for (const msg of msgs) {
    if (++seen % 500 === 0) await breathe();
    try {
      // Сообщение с несколькими вложениями: каждый файл — отдельная строка
      for (const att of require('../attach').list(JSON.parse(msg.attachment))) {
        if (!att?.url) continue;
        const fname = path.basename(att.url);
        // Миниатюры (webp у картинок, кадр-превью jpg у видео) — не отдельные файлы
        if (/_[tp]\.(webp|jpg)$/.test(fname)) continue;
        if (!fileMap.has(fname)) {
          // Зашифрованный файл: имя и тип в базе не хранятся — админка видит только
          // факт и размер, открыть или скачать его нельзя
          const enc = att.enc === 1;
          fileMap.set(fname, {
            filename: fname, encrypted: enc,
            name: enc ? null : (att.name || null), mime: enc ? null : (att.mime || null), voice: enc ? null : (att.voice || null), thumb: enc ? null : (att.thumb || null),
            message_id: msg.id, chat_id: msg.chat_id, sender_id: msg.sender_id,
            chat_name: msg.chat_name, chat_type: msg.chat_type,
            sender_name: msg.sender_name, sent_at: msg.sent_at,
          });
        }
      }
    } catch {}
  }

  // Вложения пересланных сообщений: файл есть только в forward_data (например, переслан из общего
  // пространства с другого сервера). Отправитель — тот, кто переслал, чат — где лежит пересылка
  const fwds = await dal.all(`
    SELECT m.id, m.chat_id, m.forward_data, m.sent_at, m.sender_id,
           u.display_name as sender_name, c.name as chat_name, c.type as chat_type
    FROM messages m
    LEFT JOIN users u ON u.id = m.sender_id
    LEFT JOIN chats c ON c.id = m.chat_id
    WHERE m.forward_data IS NOT NULL AND m.deleted = 0
  `);
  for (const msg of fwds) {
    if (++seen % 500 === 0) await breathe();
    try {
      const fa = JSON.parse(msg.forward_data)?.attachment;
      if (!fa) continue;
      for (const att of require('../attach').list(fa)) {
        if (!att?.url) continue;
        const fname = path.basename(att.url);
        if (/_[tp]\.(webp|jpg)$/.test(fname) || fileMap.has(fname)) continue;
        const enc = att.enc === 1;
        fileMap.set(fname, {
          filename: fname, encrypted: enc,
          name: enc ? null : (att.name || null), mime: enc ? null : (att.mime || null), voice: enc ? null : (att.voice || null), thumb: enc ? null : (att.thumb || null),
          message_id: msg.id, chat_id: msg.chat_id, sender_id: msg.sender_id,
          chat_name: msg.chat_name, chat_type: msg.chat_type,
          sender_name: msg.sender_name, sent_at: msg.sent_at,
        });
      }
    } catch {}
  }

  // У личных чатов нет названия — подставляем имена собеседников, иначе в списке
  // файлов вместо чата стоял прочерк
  const directIds = [...new Set([...fileMap.values()].filter(f => f.chat_type === 'direct').map(f => f.chat_id))];
  if (directIds.length) {
    const ph = directIds.map(() => '?').join(',');
    const rows = await dal.all(`
      SELECT cm.chat_id, COALESCE(u.display_name, 'Удалённый аккаунт') AS name
      FROM chat_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.chat_id IN (${ph}) ORDER BY cm.chat_id, u.display_name
    `, ...directIds);
    const byChat = new Map();
    rows.forEach(r => { if (!byChat.has(r.chat_id)) byChat.set(r.chat_id, []); byChat.get(r.chat_id).push(r.name); });
    for (const f of fileMap.values()) {
      if (f.chat_type === 'direct') f.chat_name = (byChat.get(f.chat_id) || []).join(' — ') || 'Личный чат';
    }
  }

  // Вторичный источник: файлы на диске, не привязанные ни к одному сообщению
  try {
    for (const fname of fs.readdirSync(FILES_DIR)) {
      if (/_[tp]\.(webp|jpg)$/.test(fname) || fileMap.has(fname)) continue;
      fileMap.set(fname, { filename: fname });
    }
  } catch {}

  // Только то, что действительно лежит на диске. Сообщение с удалённым файлом
  // живо — в чате у него заглушка «Файл удалён», — но в списке файлов ему
  // места нет: смотреть и удалять там уже нечего, а строка висела с пометкой
  // «отсутствует» и завышала счётчик
  const out = [];
  for (const f of fileMap.values()) {
    if (++seen % 500 === 0) await breathe();
    let stat;
    try { stat = fs.statSync(path.join(FILES_DIR, f.filename)); } catch { continue; }
    // Админка не получает ни настоящего имени файла на диске (по нему он открывается по адресу /files/…), ни миниатюры, ни волны голосового:
    // содержимое через неё узнать нельзя. Вместо имени — непрозрачный ключ с тем же расширением (по нему файл можно только удалить)
    const { thumb, ...rest } = f;
    out.push({ ...rest, filename: fileKey(f.filename), voice: f.voice ? { dur: f.voice.dur } : null, size: stat.size, mtime: stat.mtimeMs });
  }
  return out.sort((a, b) => b.mtime - a.mtime);
}

const fileKey = fn => crypto.createHash('sha256').update('adminfile:' + fn).digest('hex').slice(0, 20) + path.extname(fn);
// Ключ из списка файлов → настоящее имя на диске (только среди файлов, что лежат в папке)
const realFileName = key => { try { return fs.readdirSync(FILES_DIR).find(n => fileKey(n) === key) || null; } catch { return null; } };

router.get('/files', async (req, res) => {
  res.json((await collectFiles()));
});

router.delete('/files/:filename', async (req, res) => {
  const filename = realFileName(path.basename(req.params.filename));
  if (!filename) return res.status(404).json({ error: 'Файл не найден' });

  logAudit(req, 'moderation', 'Удалён файл', fileKey(filename));
  forgetFiles();
  const withAtt = await dal.all('SELECT id, chat_id FROM messages WHERE deleted = 0 AND attachment LIKE ?', `%${filename}%`);
  const withFwd = await dal.all('SELECT id, chat_id, forward_data FROM messages WHERE deleted = 0 AND forward_data LIKE ?', `%${filename}%`);

  // Удалить файл и миниатюру с диска (webp у картинок, кадр-превью jpg у видео)
  const base = filename.replace(/\.[^.]+$/, '');
  [filename, base + '_t.webp', base + '_t.jpg', base + '_p.webp'].forEach(n => {
    const p = path.join(FILES_DIR, n);
    try { if (fs.existsSync(p)) fs.unlinkSync(p); } catch {}
  });

  // Обновить forward_data: убрать url/thumb вложения, добавить expired
  for (const msg of withFwd) {
    try {
      const fd = JSON.parse(msg.forward_data);
      if (fd?.attachment?.url && path.basename(fd.attachment.url) === filename) {
        fd.attachment = { name: fd.attachment.name, mime: fd.attachment.mime, expired: true };
        await dal.run('UPDATE messages SET forward_data = ? WHERE id = ?', JSON.stringify(fd), msg.id);
      }
    } catch {}
  }

  // Broadcast message_edited для затронутых сообщений
  const allAffected = new Map();
  [...withAtt, ...withFwd].forEach(m => allAffected.set(m.id, m.chat_id));
  for (const [msgId, chatId] of allAffected) {
    const updated = await getMessageWithStatus(msgId, null);
    if (updated) await broadcast(chatId, { type: 'message_edited', message: updated });
  }

  res.json({ ok: true });
});

// ── Объявления ──

// Профиль системного пользователя (имя, тег, аватар) больше не настраивается:
// объявление в чате рисуется отдельной плашкой и ни одно из этих полей не показывает.
//
// Отправка и планирование живут в announcements.js — сюда приходит уже разобранный
// запрос. kind: popup | banner | chat, target: all | select.
router.post('/announcement', async (req, res) => {
  const p = await announcements.parseRequest(req.body, req.user.id);
  if (p.error) return res.status(p.status || 400).json({ error: p.error });
  const kinds = { popup: 'всплывающее', banner: 'полоса', chat: 'в чаты' };
  const made = await announcements.create(p);
  logAudit(req, 'server', made.scheduled ? 'Запланировано объявление' : 'Отправлено объявление', `${kinds[p.kind]}: ${p.text.replace(/\s+/g, ' ').slice(0, 80)}`);
  res.json({ ok: true, ...made });
});

// Журнал: все объявления всех типов, свежие сверху
router.get('/announcements', async (req, res) => {
  res.json((await announcements.journal()));
});

router.post('/announcements/:id/stop', async (req, res) => {
  if (!(await announcements.stop(Number(req.params.id)))) return res.status(400).json({ error: 'Полоса уже не показывается' });
  logAudit(req, 'server', 'Остановлена полоса объявления', `№${req.params.id}`);
  res.json({ ok: true });
});

router.delete('/announcements/:id', async (req, res) => {
  const ok = await announcements.remove(Number(req.params.id));
  if (!ok) return res.status(404).json({ error: 'Не найдено' });
  logAudit(req, 'server', 'Удалено объявление', `№${req.params.id}`);
  res.json({ ok: true });
});

// ── РЕЗЕРВНЫЕ КОПИИ ──
// Только по кнопке, без автоматики. db.backup() — штатный онлайн-бэкап SQLite:
// работает на живой базе с WAL и не блокирует пользователей.
const BACKUP_DIR = path.join(path.dirname(DB_PATH), 'backups');
const BACKUP_RE = /^chat-\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}\.db$/;

function listBackups() {
  try {
    return fs.readdirSync(BACKUP_DIR)
      .filter(n => BACKUP_RE.test(n))
      .map(name => {
        const st = fs.statSync(path.join(BACKUP_DIR, name));
        // Вид копии (auto | man | pre) записан рядом в файле .kind; у старых копий его нет
        let kind = null; try { kind = fs.readFileSync(path.join(BACKUP_DIR, name + '.kind'), 'utf8').trim() || null; } catch {}
        return { name, size: st.size, created_at: Math.floor(st.mtimeMs / 1000), kind };
      })
      .sort((a, b) => b.created_at - a.created_at);
  } catch { return []; }
}

// Копия — файл SQLite на обоих движках. На PostgreSQL её собирает pgexport.js одним согласованным снимком
let _backupBusy = false;
async function createBackup(kind = 'man') {
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const ts = new Date().toISOString().slice(0, 19).replace('T', '_').replace(/:/g, '-');
  const name = `chat-${ts}.db`;
  if (_backupBusy) throw new Error('Копия уже создаётся');
  _backupBusy = true;
  try {
    if (dal.pg) await require('../pgexport').exportToSqlite(path.join(BACKUP_DIR, name));
    else await db.backup(path.join(BACKUP_DIR, name));
  } finally { _backupBusy = false; }
  try { fs.writeFileSync(path.join(BACKUP_DIR, name + '.kind'), kind); } catch {}
  return name;
}

// Срок хранения — вручную в днях, пусто/0 = хранить всегда (тот же принцип, что и у
// upload_file_lifetime для файлов). Чистим после каждого создания копии и раз в 6 часов —
// на случай, если новых копий долго не было, а старые всё равно должны истечь.
async function pruneBackups() {
  const days = parseInt((await dal.get("SELECT value FROM settings WHERE key = 'backup_retention_days'"))?.value || '0');
  if (!(days > 0)) return;
  const cutoff = Date.now() - days * 86_400_000;
  for (const b of listBackups()) {
    if (b.created_at * 1000 < cutoff) {
      try { fs.unlinkSync(path.join(BACKUP_DIR, b.name)); try { fs.unlinkSync(path.join(BACKUP_DIR, b.name + '.kind')); } catch {} console.log('[Backup] Удалена устаревшая копия:', b.name); } catch {}
    }
  }
}
setInterval(pruneBackups, 6 * 3_600_000).unref();

router.get('/backups', (req, res) => res.json(listBackups()));

router.post('/backups', async (req, res) => {
  try {
    const name = await createBackup();
    console.log('[Backup] Создана копия:', name);
    logAudit(req, 'server', 'Создана резервная копия', name);
    await pruneBackups();
    res.json({ ok: true, name, backups: listBackups() });
  } catch (e) {
    console.error('[Backup] Ошибка:', e.message);
    res.status(500).json({ error: 'Не удалось создать копию: ' + e.message });
  }
});

router.delete('/backups/:name', (req, res) => {
  const name = req.params.name;
  if (!BACKUP_RE.test(name)) return res.status(400).json({ error: 'Некорректное имя' });
  try {
    fs.unlinkSync(path.join(BACKUP_DIR, name));
    try { fs.unlinkSync(path.join(BACKUP_DIR, name + '.kind')); } catch {}
    console.log('[Backup] Копия удалена вручную:', name);
    logAudit(req, 'server', 'Удалена резервная копия', name);
    res.json({ ok: true, backups: listBackups() });
  } catch (e) {
    res.status(404).json({ error: 'Копия не найдена' });
  }
});

// ── ВОССТАНОВЛЕНИЕ ИЗ КОПИИ ──
// Выборочное слияние в работающей базе (см. ../restore.js): люди, чаты, настройки по отдельности.
// Файл берётся из списка копий или загружается сюда же; загруженный лежит во временной папке не дольше часа.
const RESTORE_TMP = path.join(BACKUP_DIR, '.restore');
const UPLOAD_MAX = 4 * 1024 ** 3;
function cleanRestoreTmp() {
  try { for (const n of fs.readdirSync(RESTORE_TMP)) { const p = path.join(RESTORE_TMP, n); if (Date.now() - fs.statSync(p).mtimeMs > 3600e3) fs.unlinkSync(p); } } catch {}
}
function restoreSource(b) {
  if (b?.name) {
    if (!BACKUP_RE.test(b.name)) throw new Error('Некорректное имя копии');
    const p = path.join(BACKUP_DIR, b.name);
    if (!fs.existsSync(p)) throw new Error('Копия не найдена');
    return { path: p, info: { type: 'backup', name: b.name, size: fs.statSync(p).size, created_at: Math.floor(fs.statSync(p).mtimeMs / 1000) }, tmp: false };
  }
  if (/^[0-9a-f]{16}$/.test(b?.upload_id || '')) {
    const p = path.join(RESTORE_TMP, `up-${b.upload_id}.db`);
    if (!fs.existsSync(p)) throw new Error('Загруженный файл не найден: загрузите его заново');
    return { path: p, info: { type: 'file', name: String(b.file_name || 'копия.db').slice(0, 120), size: fs.statSync(p).size }, tmp: true };
  }
  throw new Error('Не указана копия');
}

router.post('/backups/restore/upload', (req, res) => {
  fs.mkdirSync(RESTORE_TMP, { recursive: true });
  cleanRestoreTmp();
  const id = crypto.randomBytes(8).toString('hex'), file = path.join(RESTORE_TMP, `up-${id}.db`);
  let name = 'копия.db'; try { name = decodeURIComponent(String(req.headers['x-file-name'] || '')).slice(0, 120) || name; } catch {}
  let size = 0, dead = false;
  const out = fs.createWriteStream(file);
  const drop = () => { dead = true; try { out.destroy(); } catch {} try { fs.unlinkSync(file); } catch {} };
  req.on('data', c => { size += c.length; if (size > UPLOAD_MAX && !dead) { req.unpipe(out); drop(); res.status(413).json({ error: 'Файл больше 4 ГБ' }); } });
  req.on('aborted', drop);
  out.on('error', () => { if (!dead) { drop(); res.status(500).json({ error: 'Не удалось сохранить файл' }); } });
  out.on('finish', () => { if (!dead) res.json({ ok: true, id, name, size }); });
  req.pipe(out);
});

// Сравнение «сейчас → в копии» для окна подтверждения: ничего не меняет
router.post('/backups/restore/inspect', async (req, res) => {
  try {
    const src = restoreSource(req.body);
    res.json({ ok: true, source: src.info, ...(await restore.inspect(src.path)) });
  } catch (e) { res.status(400).json({ error: e.message }); }
});

// Первый шаг восстановления: копия текущей базы «до восстановления», чтобы можно было вернуться
router.post('/backups/restore/safety', async (req, res) => {
  try {
    const name = await createBackup('pre');
    console.log('[Restore] Копия перед восстановлением:', name);
    res.json({ ok: true, name, backups: listBackups() });
  } catch (e) { res.status(500).json({ error: 'Не удалось создать копию перед восстановлением: ' + e.message }); }
});

router.post('/backups/restore/apply', async (req, res) => {
  let src;
  try {
    src = restoreSource(req.body);
    // без свежей копии «до восстановления» не начинаем
    const sf = String(req.body.safety || '');
    if (!BACKUP_RE.test(sf) || !fs.existsSync(path.join(BACKUP_DIR, sf)) || Date.now() - fs.statSync(path.join(BACKUP_DIR, sf)).mtimeMs > 20 * 60e3)
      return res.status(400).json({ error: 'Сначала нужна свежая копия «до восстановления»' });
    const r = await restore.apply(src.path, { users: !!req.body.users, chats: !!req.body.chats, settings: !!req.body.settings });
    // Копия могла быть снята до того, как администратора сделали служебным: его переписки, группы и пространства из неё не возвращаем
    if (r.users || r.chats) await require('../service').purge();
    const parts = [r.users ? 'пользователи' : '', r.chats ? 'чаты' : '', req.body.settings ? 'настройки' : ''].filter(Boolean).join(', ');
    logAudit(req, 'server', 'Восстановление из копии', `${src.info.name}: ${parts}`);
    console.log('[Restore] Восстановлено из', src.info.name, '—', parts);
    if (req.body.settings) _versionCache = { version: null, fetchedAt: 0 };
    r.logout.forEach(uid => sendTo(uid, { type: 'force_logout' }));
    // Электрон перезапускается командой force_restart, веб и мобильный клиенты перезагружают страницу по data_restored
    if (r.chats) { broadcastAll({ type: 'force_restart' }); broadcastAll({ type: 'data_restored' }); }
    if (src.tmp) { try { fs.unlinkSync(src.path); } catch {} }
    res.json({ ok: true, result: { users: r.users, chats: r.chats, settings: r.settings }, backups: listBackups() });
  } catch (e) {
    console.error('[Restore] Ошибка:', e.message);
    res.status(400).json({ error: e.message });
  }
});

// Расписание: дни недели (0=вс..6=сб, как Date.getDay()) и время «ЧЧ:ММ» по времени
// сервера. Пусто — автокопирования нет, только по кнопке. Проверка раз в минуту;
// _lastAutoBackupKey не даёт запустить копию дважды в одну и ту же минуту
let _lastAutoBackupKey = null;
function startBackupSchedule() {
  setInterval(async () => {
    const daysRaw = (await dal.get("SELECT value FROM settings WHERE key = 'backup_schedule_days'"))?.value || '';
    const days = daysRaw.split(',').map(s => s.trim()).filter(Boolean).map(Number);
    if (!days.length) return;
    const time = (await dal.get("SELECT value FROM settings WHERE key = 'backup_schedule_time'"))?.value || '';
    const m = /^(\d{2}):(\d{2})$/.exec(time);
    if (!m) return;
    const now = new Date();
    if (!days.includes(now.getDay()) || now.getHours() !== Number(m[1]) || now.getMinutes() !== Number(m[2])) return;
    const key = now.toISOString().slice(0, 16);
    if (_lastAutoBackupKey === key) return;
    _lastAutoBackupKey = key;
    try {
      const name = await createBackup('auto');
      console.log('[Backup] Автоматическая копия создана:', name);
      await pruneBackups();
    } catch (e) { console.error('[Backup] Ошибка автокопии:', e.message); }
  }, 30_000);
}

router.get('/backups/:name/download', (req, res) => {
  // Имя сверяем с шаблоном, а не только с basename — иначе путь можно подобрать
  const name = req.params.name;
  if (!BACKUP_RE.test(name)) return res.status(400).json({ error: 'Некорректное имя' });
  const file = path.join(BACKUP_DIR, name);
  if (!fs.existsSync(file)) return res.status(404).json({ error: 'Копия не найдена' });
  res.download(file, name);
});

module.exports = router;
module.exports.startBackupSchedule = startBackupSchedule;
