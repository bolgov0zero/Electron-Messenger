const router = require('express').Router();
const bcrypt = require('bcryptjs');
const path2 = require('path');
const fs = require('fs');
const dal = require('../dal');
const { authMiddleware, staffMiddleware, tokenHash } = require('../auth');
const { getStatus, getMobile, sendTo, broadcastAll } = require('../ws');
const spaces = require('../spaces');
const service = require('../service');
const { nameError, PASSWORD_MIN } = require('../limits');
const { logAudit } = require('../audit');

// Папка данных всегда берётся из DB_PATH (как во всех остальных модулях): аватарки лежат рядом с базой
const DB_PATH = process.env.DB_PATH || path2.join(__dirname, '..', '..', '..', 'chat_db', 'chat.db');
const DB_DIR = path2.dirname(DB_PATH);
const AVATAR_DIR = path2.join(DB_DIR, 'avatar');

// Проверка магических байтов: принимаем только реальные изображения (JPEG/PNG/WebP/GIF),
// иначе на диск можно записать произвольный файл под видом аватара
function isImageBuffer(buf) {
  if (!buf || buf.length < 12) return false;
  if (buf[0] === 0xFF && buf[1] === 0xD8 && buf[2] === 0xFF) return true; // JPEG
  if (buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4E && buf[3] === 0x47) return true; // PNG
  if (buf.slice(0, 4).toString() === 'RIFF' && buf.slice(8, 12).toString() === 'WEBP') return true; // WebP
  if (buf.slice(0, 4).toString() === 'GIF8') return true; // GIF
  return false;
}

// Люди, которых видит этот пользователь (свои из пространства, добавленные контакты, администратору все)
// и те, кого он знает по общим чатам. rel: ws — то же пространство, other — из другого, chat — только по
// общему чату (в списки выбора не попадает, нужен для имён и аватарок в переписке).
router.get('/', authMiddleware, async (req, res) => {
  res.json((await spaces.listFor(req.user.id)));
});

// Статусы всех активных пользователей (контакты показывают точку присутствия у каждого)
router.get('/presence', authMiddleware, async (req, res) => {
  // Присутствие — только у тех, кого человек видит: чужое пространство по статусу не отслеживается
  const visible = new Set((await spaces.presenceIds(req.user.id)));
  const peers = (await dal.all(`
    SELECT id, last_seen_at FROM users
    WHERE id != ? AND COALESCE(banned, 0) = 0 AND COALESCE(is_bot, 0) IN (0, 2, 3)
  `, req.user.id)).filter(p => visible.has(p.id));
  const result = {};
  peers.forEach(({ id, last_seen_at }) => { result[id] = { status: getStatus(id), last_seen: last_seen_at, mobile: getMobile(id) || undefined }; });
  res.json(result);
});

// Update own display_name
router.patch('/me', authMiddleware, async (req, res) => {
  const { display_name } = req.body;
  if (!display_name?.trim()) return res.status(400).json({ error: 'Missing display_name' });
  if (nameError(display_name)) return res.status(400).json({ error: nameError(display_name) });
  await dal.run('UPDATE users SET display_name = ? WHERE id = ?', display_name.trim(), req.user.id);
  (await spaces.knownByOf(req.user.id)).forEach(id => sendTo(id, { type: 'user_updated', user_id: req.user.id, display_name: display_name.trim() }));
  sendTo(req.user.id, { type: 'user_updated', user_id: req.user.id, display_name: display_name.trim() });
  await require('../federation').onProfile(req.user.id);
  res.json({ ok: true });
});

// Upload own avatar (base64 JSON body: { data: "base64..." })
router.post('/me/avatar', authMiddleware, async (req, res) => {
  const { data } = req.body;
  if (!data) return res.status(400).json({ error: 'No data' });
  try {
    const buf = Buffer.from(data, 'base64');
    if (!isImageBuffer(buf)) return res.status(400).json({ error: 'Not an image' });
    fs.writeFileSync(path2.join(AVATAR_DIR, `${req.user.id}.jpg`), buf);
    const peers = (await dal.all(`SELECT DISTINCT cm2.user_id FROM chat_members cm1 JOIN chat_members cm2 ON cm2.chat_id = cm1.chat_id AND cm2.user_id != cm1.user_id JOIN chats c ON c.id = cm1.chat_id WHERE cm1.user_id = ?`, req.user.id)).map(r=>r.user_id);
    peers.forEach(uid => sendTo(uid, { type: 'avatar_updated', user_id: req.user.id }));
    sendTo(req.user.id, { type: 'avatar_updated', user_id: req.user.id });
    await require('../federation').onProfile(req.user.id);
    res.json({ ok: true, url: `/api/users/${req.user.id}/avatar` });
  } catch (e) {
    console.error('avatar upload error:', e.stack || e);
    res.status(500).json({ error: 'Failed to save avatar' });
  }
});

// Список id, у которых есть аватарка: клиенты запрашивают файл только для них и не получают 404 на каждого без фото
router.get('/avatars/index', authMiddleware, (req, res) => {
  const u = [], c = [], v = {};
  try {
    for (const f of fs.readdirSync(AVATAR_DIR)) {
      const m = /^(chat_)?(\d+)\.jpg$/.exec(f);
      if (!m) continue;
      (m[1] ? c : u).push(Number(m[2]));
      // Версия файла (время изменения): клиент ставит её в адрес аватарки, и новая картинка не путается с закэшированной старой
      try { v[(m[1] ? 'c' : 'u') + m[2]] = Math.floor(fs.statSync(path2.join(AVATAR_DIR, f)).mtimeMs); } catch {}
    }
  } catch {}
  res.setHeader('Cache-Control', 'no-store');
  res.json({ u, c, v });
});

// Serve user avatar
router.get('/:id/avatar', (req, res) => {
  // id — только целое число: иначе «../» в адресе уводит путь из папки аватарок
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id <= 0) return res.status(404).end();
  const file = path2.join(AVATAR_DIR, `${id}.jpg`);
  // С ?t=... (клиенты /m и /chat сами версионируют URL при смене аватарки) файл под
  // этим URL больше не изменится — кэшируем надолго. Без ?t= (напр., таблица клиентов
  // в админке, она URL не версионирует) — короткий кэш, чтобы не мигало и не бомбило
  // сервер при частых опросах, но обновление было видно быстро.
  res.setHeader('Cache-Control', req.query.t ? 'private, max-age=31536000, immutable' : 'private, max-age=60');
  // Нет файла: ответ «не найдено» нельзя кэшировать. Иначе браузер на год запоминает отсутствие аватарки по адресу с ?t=
  // и не показывает её, даже когда файл появился (например, скачался с другого сервера позже первого запроса)
  res.sendFile(file, err => { if (err) { res.setHeader('Cache-Control', 'no-store'); res.status(404).end(); } });
});

// Список пространств из тела запроса: workspace_ids (массив) или старый workspace_id. Нет полей — fallback.
// null — есть несуществующее пространство или список пуст.
async function parseWsIds(body, fallback) {
  let raw = body.workspace_ids !== undefined ? body.workspace_ids : body.workspace_id !== undefined ? [body.workspace_id] : fallback;
  if (!Array.isArray(raw)) raw = [raw];
  const ids = [...new Set(raw.map(Number))].filter(Number.isFinite).sort((x, y) => x - y);
  if (!ids.length) return null;
  const have = new Set((await dal.all('SELECT id FROM workspaces')).map(r => r.id));
  return ids.every(id => have.has(id)) ? ids : null;
}

// Менеджер действует только над обычными пользователями: админа он не видит вовсе (404),
// другого менеджера видит, но не трогает (403). Служебных и чужих учётных записей (is_bot: боты, люди других серверов,
// гости) для него тоже нет: задав такой пароль, можно было бы войти и читать их переписку. Для админа проверка всегда пропускает.
async function managerBlocked(req, res, id) {
  if (!req.user.is_manager) return false;
  const u = await dal.get('SELECT is_admin, is_manager, is_bot FROM users WHERE id = ?', Number(id));
  if (!u || u.is_admin || u.is_bot) { res.status(404).json({ error: 'Not found' }); return true; }
  if (u.is_manager) { res.status(403).json({ error: 'Недоступно менеджеру' }); return true; }
  return false;
}

// Admin: create user
router.post('/', authMiddleware, staffMiddleware, async (req, res) => {
  const { username, password, display_name, tag } = req.body;
  // Роль выдаёт только админ; менеджер создаёт только обычных пользователей
  if (req.user.is_manager && (req.body.is_admin || req.body.is_manager || req.body.is_service)) return res.status(403).json({ error: 'Недоступно менеджеру' });
  const is_service = !req.user.is_manager && !!req.body.is_service;   // служебный администратор — всегда администратор
  const is_admin = req.user.is_manager ? false : is_service || !!req.body.is_admin;
  const is_manager = req.user.is_manager ? false : (!is_admin && !!req.body.is_manager);
  if (!username?.trim() || !password || !display_name?.trim()) return res.status(400).json({ error: 'Missing fields' });
  if (String(username).includes(':')) return res.status(400).json({ error: 'В логине нельзя использовать двоеточие' });
  if (String(password).length < PASSWORD_MIN) return res.status(400).json({ error: `Пароль должен быть не короче ${PASSWORD_MIN} символов` });
  if (nameError(display_name, tag)) return res.status(400).json({ error: nameError(display_name, tag) });
  // Пространства: список workspace_ids (старый одиночный workspace_id тоже принимается); по умолчанию — основное
  const wsIds = await parseWsIds(req.body, [spaces.DEFAULT_WS]);
  if (!wsIds) return res.status(400).json({ error: 'Пространство не найдено' });
  try {
    const hash = bcrypt.hashSync(password, 10);
    const result = await dal.tx(() => (async () => {
      const r = await dal.run('INSERT INTO users (username, password_hash, display_name, is_admin, is_manager, tag, workspace_id, is_bot) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', username.trim(), hash, display_name.trim(), is_admin ? 1 : 0, is_manager ? 1 : 0, tag?.trim() || null, wsIds[0], is_service ? spaces.SERVICE : 0);
      if (is_service) await dal.run('UPDATE users SET workspace_id = 0 WHERE id = ?', r.lastInsertRowid);   // ни в одном пространстве
      else await spaces.setWorkspaces(r.lastInsertRowid, wsIds);
      return r;
    })());
    // Иначе новый человек не появляется в списках (упоминания, «написать») до
    // перезапуска клиента — список людей грузится один раз при входе
    broadcastAll({ type: 'user_created' });
    logAudit(req, 'moderation', 'Создан пользователь', `${display_name.trim()} (@${username.trim()})${is_service ? ', служебный администратор' : is_admin ? ', администратор' : is_manager ? ', менеджер' : ''}`);
    res.json({ id: result.lastInsertRowid, username, display_name, is_admin: !!is_admin, is_manager: !!is_manager, is_service, tag: tag?.trim() || null });
  } catch (e) {
    if (!/UNIQUE|unique|duplicate|23505/.test(String(e && e.message) + String(e && e.code))) { console.warn('[users.js]', e && e.message); return res.status(500).json({ error: 'Internal error' }); }
    res.status(409).json({ error: 'Username already exists' });
  }
});

// Admin: edit user
router.patch('/:id', authMiddleware, staffMiddleware, async (req, res) => {
  if (await managerBlocked(req, res, req.params.id)) return;
  // Роль меняет только админ; у менеджера эти поля игнорируются
  const { username, display_name, tag } = req.body;
  const user = await dal.get('SELECT * FROM users WHERE id = ?', req.params.id);
  if (!user) return res.status(404).json({ error: 'Not found' });
  // Прежнее длинное имя менять не заставляем, предел действует на новое
  const long = nameError(display_name !== user.display_name ? display_name : '', tag !== user.tag ? tag : '');
  if (long) return res.status(400).json({ error: long });
  // Служебный администратор: undefined — не трогаем. Снятие прав администратора снимает и эту отметку
  const wasService = user.is_bot === spaces.SERVICE;
  let is_service = req.user.is_manager || req.body.is_service === undefined ? undefined : !!req.body.is_service;
  if (is_service && user.is_bot && !wasService) return res.status(400).json({ error: 'Служебным администратором можно сделать только учётную запись человека' });
  if (is_service === undefined && wasService && !req.user.is_manager && req.body.is_admin !== undefined && !req.body.is_admin) is_service = false;
  const is_admin = req.user.is_manager ? undefined : is_service ? true : req.body.is_admin;
  const is_manager = req.user.is_manager ? undefined : is_service ? false : req.body.is_manager;
  if (username !== undefined && String(username).includes(':') && String(username) !== user.username) return res.status(400).json({ error: 'В логине нельзя использовать двоеточие' });
  let newWs = (req.body.workspace_ids !== undefined || req.body.workspace_id !== undefined) ? (await parseWsIds(req.body, null)) : undefined;
  if (is_service ?? wasService) newWs = undefined;   // служебный администратор не состоит ни в одном пространстве
  if (newWs === null) return res.status(400).json({ error: 'Пространство не найдено' });
  // Без администратора в админку не войти никому: вернуть права было бы некому
  if (user.is_admin && is_admin !== undefined && !is_admin && !(await dal.get('SELECT 1 FROM users WHERE is_admin = 1 AND COALESCE(banned, 0) = 0 AND id != ?', user.id))) {
    return res.status(400).json({ error: 'Это единственный администратор: сначала назначьте другого' });
  }
  try {
    const nu = { username: username?.trim() || user.username, display_name: display_name?.trim() || user.display_name, is_admin: is_admin !== undefined ? (is_admin ? 1 : 0) : user.is_admin };
    const diff = [];
    if (nu.username !== user.username) diff.push(`логин @${user.username} → @${nu.username}`);
    if (nu.display_name !== user.display_name) diff.push(`имя «${user.display_name}» → «${nu.display_name}»`);
    if (!!nu.is_admin !== !!user.is_admin) diff.push(nu.is_admin ? 'выданы права администратора' : 'сняты права администратора');
    if (tag !== undefined && (tag?.trim() || null) !== (user.tag || null)) diff.push(`тег «${user.tag || ''}» → «${tag?.trim() || ''}»`);
    if (diff.length) logAudit(req, !!nu.is_admin !== !!user.is_admin ? 'security' : 'moderation', 'Изменён пользователь', `${user.display_name}: ${diff.join('; ')}`);
    await dal.run('UPDATE users SET username = ?, display_name = ?, is_admin = ?, tag = ? WHERE id = ?', username?.trim() || user.username, display_name?.trim() || user.display_name, is_admin !== undefined ? (is_admin ? 1 : 0) : user.is_admin, tag !== undefined ? (tag?.trim() || null) : user.tag, req.params.id);
    // Менеджер и админ взаимоисключающие: при выдаче одной роли другая снимается
    if (is_admin !== undefined || is_manager !== undefined) {
      const admin = is_admin !== undefined ? !!is_admin : !!user.is_admin;
      const mgr = admin ? false : (is_manager !== undefined ? !!is_manager : !!user.is_manager);
      if (mgr !== !!user.is_manager) {
        logAudit(req, 'security', 'Изменён пользователь', `${user.display_name}: ${mgr ? 'выдана роль менеджера' : 'снята роль менеджера'}`);
      }
      await dal.run('UPDATE users SET is_manager = ? WHERE id = ?', mgr ? 1 : 0, req.params.id);
    }
    if (is_service !== undefined && is_service !== wasService) {
      const name = display_name?.trim() || user.display_name;
      if (is_service) await service.enable(user.id, req.user.id);
      else await service.disable(user.id);
      logAudit(req, 'security', 'Изменён пользователь', `${name}: ${is_service ? 'назначен служебным администратором' : 'снята отметка служебного администратора'}`);
    }
    // Люди других серверов в общих пространствах увидят новое имя и тег
    try { await require('../federation').onProfile(Number(req.params.id)); await require('../fedspaces').membersChanged((await spaces.wsIdsOf(Number(req.params.id)))); } catch {}
    // Клиенты обновляют имя и тег без перезапуска (отправляем и тогда, когда поменялся только тег)
    const updated = await dal.get('SELECT id, display_name, tag FROM users WHERE id = ?', req.params.id);
    const evt = { type: 'user_updated', user_id: updated.id, display_name: updated.display_name, tag: updated.tag };
    [updated.id, ...(await spaces.knownByOf(updated.id))].forEach(id => sendTo(id, evt));
    // Смена пространств: ручные контакты, ставшие «своими», убираем; все обновляют списки людей
    if (newWs) {
      const before = await spaces.wsIdsOf(user.id);
      if (before.join() !== newWs.join()) {
        const names = async ids => (await Promise.all(ids.map(async id => (await dal.get('SELECT name FROM workspaces WHERE id = ?', id))?.name || '—'))).map(n => `«${n}»`).join(', ');
        await spaces.setWorkspaces(user.id, newWs);
        await spaces.afterMove(user.id);
        logAudit(req, 'moderation', 'Изменены пространства пользователя', `${user.display_name}: ${(await names(before))} → ${(await names(newWs))}`);
        broadcastAll({ type: 'directory_changed' });
      }
    }
    res.json({ ok: true });
  } catch (e) {
    if (!/UNIQUE|unique|duplicate|23505/.test(String(e && e.message) + String(e && e.code))) { console.warn('[users.js]', e && e.message); return res.status(500).json({ error: 'Internal error' }); }
    res.status(409).json({ error: 'Username already exists' });
  }
});

// Admin: change password
router.patch('/:id/password', authMiddleware, staffMiddleware, async (req, res) => {
  if (await managerBlocked(req, res, req.params.id)) return;
  const { password } = req.body;
  if (!password) return res.status(400).json({ error: 'Missing password' });
  if (String(password).length < MIN_PASSWORD_LEN)
    return res.status(400).json({ error: `Пароль должен быть не короче ${MIN_PASSWORD_LEN} символов` });
  // Ботам, людям других серверов и гостям пароль не нужен никому: под этими записями не входят
  if (spaces.noLogin((await dal.get('SELECT is_bot FROM users WHERE id = ?', Number(req.params.id)))?.is_bot))
    return res.status(400).json({ error: 'У этой учётной записи нет пароля' });
  // Старые токены и открытые соединения закрываются: пароль меняют и тогда, когда его узнал кто-то другой
  await dal.run('UPDATE users SET password_hash = ?, pw_version = COALESCE(pw_version, 0) + 1, pw_keep = NULL WHERE id = ?', bcrypt.hashSync(password, 10), req.params.id);
  await require('../devices').wipe(Number(req.params.id));   // ключи устройств выданы под старый пароль
  require('../ws').dropSessions(Number(req.params.id));
  const pu = await dal.get('SELECT display_name, username FROM users WHERE id = ?', req.params.id);
  logAudit(req, 'security', 'Администратор задал новый пароль', pu ? `${pu.display_name} (@${pu.username})` : `id ${req.params.id}`);
  res.json({ ok: true });
});

// Заблокировать своё устройство (кнопка в уведомлении «Electron» о входе с нового устройства): ключ отзывается, токен и соединения
// устройства закрываются, войти с него можно только по логину и паролю
router.post('/me/devices/:id/block', authMiddleware, async (req, res) => {
  const id = Number(req.params.id);
  const row = await dal.get("SELECT id, kind, revoked_at FROM device_keys WHERE id = ? AND user_id = ? AND kind = 'device'", id, req.user.id);
  if (!row) return res.status(404).json({ error: 'Устройство не найдено' });
  await require('../devices').revoke(req.user.id, id);
  await require('../notify').markBlocked(req.user.id, id);
  res.json({ ok: true, already: !!row.revoked_at });
});

// «Это я» в том же уведомлении: на устройство ничего не влияет, у всех устройств человека кнопки сменяются надписью «Подтверждено»
router.post('/me/devices/:id/confirm', authMiddleware, async (req, res) => {
  const id = Number(req.params.id);
  const row = await dal.get("SELECT id, revoked_at FROM device_keys WHERE id = ? AND user_id = ? AND kind = 'device'", id, req.user.id);
  if (!row) return res.status(404).json({ error: 'Устройство не найдено' });
  if (row.revoked_at) return res.status(409).json({ error: 'Устройство уже заблокировано' });
  await require('../notify').markConfirmed(req.user.id, id);
  res.json({ ok: true });
});

// Смена собственного пароля: старый → новый. Снимает требование смены.
// Используется модалкой в админке для дефолтного пароля admin.
const MIN_PASSWORD_LEN = PASSWORD_MIN;
router.post('/me/password', authMiddleware, async (req, res) => {
  const { old_password, new_password } = req.body || {};
  if (!old_password || !new_password) return res.status(400).json({ error: 'Заполните все поля' });
  if (String(new_password).length < MIN_PASSWORD_LEN)
    return res.status(400).json({ error: `Пароль должен быть не короче ${MIN_PASSWORD_LEN} символов` });
  const row = await dal.get('SELECT password_hash FROM users WHERE id = ?', req.user.id);
  if (!row) return res.status(404).json({ error: 'Пользователь не найден' });
  if (!bcrypt.compareSync(old_password, row.password_hash))
    return res.status(400).json({ error: 'Текущий пароль неверен' });
  if (bcrypt.compareSync(new_password, row.password_hash))
    return res.status(400).json({ error: 'Новый пароль совпадает со старым' });
  const token = String(req.headers.authorization || '').replace('Bearer ', '');
  await dal.run('UPDATE users SET password_hash = ?, must_change_password = 0, pw_version = COALESCE(pw_version, 0) + 1, pw_keep = ? WHERE id = ?', bcrypt.hashSync(new_password, 10), tokenHash(token), req.user.id);
  await require('../devices').wipe(req.user.id, req.user.dk);   // остальные ключи сбрасываются; ключ этого устройства остаётся: его токен продолжает действовать
  require('../ws').dropSessions(req.user.id, req.user.dk);
  res.json({ ok: true });
});

// Admin: delete user
// Сообщения и чаты сохраняются: sender_id/created_by обнуляются, отправитель
// отображается как «Удалённый аккаунт» (практика Telegram). Иначе DELETE падает
// по FK (messages.sender_id REFERENCES users), если пользователь что-то писал.
router.delete('/:id', authMiddleware, staffMiddleware, async (req, res) => {
  if (await managerBlocked(req, res, req.params.id)) return;
  const userId = Number(req.params.id);
  const delUser = await dal.get('SELECT display_name, username, is_admin FROM users WHERE id = ?', userId);
  if (!delUser) return res.status(404).json({ error: 'Not found' });
  if (userId === req.user.id) return res.status(400).json({ error: 'Cannot delete yourself' });
  // Собеседники по общим чатам — им уйдёт reload_chats после удаления
  const peers = (await dal.all(`
    SELECT DISTINCT user_id FROM chat_members
    WHERE chat_id IN (SELECT chat_id FROM chat_members WHERE user_id = ?) AND user_id != ?
  `, userId, userId)).map(r => r.user_id);
  await dal.tx(() => (async () => {
    await dal.run('UPDATE messages SET sender_id = NULL WHERE sender_id = ?', userId);
    await dal.run('UPDATE chats SET created_by = NULL WHERE created_by = ?', userId);
    // Журнал действий администраторов и одобрения ключей секретных чатов остаются, автор подписывается «Удалённый аккаунт».
    // Раньше эти ссылки не обнулялись, и удаление любого администратора, успевшего что-то сделать в админке, падало
    await dal.run('UPDATE admin_audit_log SET actor_id = NULL WHERE actor_id = ?', userId);
    await dal.run('UPDATE secret_key_requests SET approver_user_id = NULL WHERE approver_user_id = ?', userId);
    await dal.run('DELETE FROM users WHERE id = ?', userId);
  })());
  try { await require('../fedspaces').membersChanged(); } catch {}   // люди других серверов уберут его из общих пространств
  sendTo(userId, { type: 'force_logout' });
  require('../ws').dropSessions(userId);
  try { fs.unlinkSync(path2.join(AVATAR_DIR, `${userId}.jpg`)); } catch {}
  peers.forEach(uid => sendTo(uid, { type: 'reload_chats' }));
  broadcastAll({ type: 'directory_changed' });
  logAudit(req, 'moderation', 'Удалён пользователь', `${delUser.display_name} (@${delUser.username})${delUser.is_admin ? ', был администратором' : ''}`);
  res.json({ ok: true });
});

// Часто используемые смайлы: счётчики хранятся на сервере, чтобы список был общим на всех устройствах человека.
// use — один выбранный смайл; merge — накопленное устройством до перехода на сервер (складывается с имеющимся)
const EMOJI_KEEP = 200;      // сколько разных смайлов помним на человека
const emojiOk = e => typeof e === 'string' && e.length > 0 && e.length <= 32;
async function emojiFreq(userId) {
  const rows = await dal.all('SELECT emoji, cnt FROM user_emoji_freq WHERE user_id = ? ORDER BY cnt DESC LIMIT ?', userId, EMOJI_KEEP);
  return Object.fromEntries(rows.map(r => [r.emoji, r.cnt]));
}
router.get('/me/emoji', authMiddleware, async (req, res) => {
  res.json({ freq: await emojiFreq(req.user.id) });
});
router.post('/me/emoji', authMiddleware, async (req, res) => {
  const { use, merge } = req.body || {};
  const add = new Map();
  if (use !== undefined) { if (!emojiOk(use)) return res.status(400).json({ error: 'Некорректный смайл' }); add.set(use, 1); }
  if (merge && typeof merge === 'object' && !Array.isArray(merge)) {
    for (const [e, n] of Object.entries(merge).slice(0, EMOJI_KEEP)) {
      const c = Math.floor(Number(n));
      if (emojiOk(e) && c > 0) add.set(e, (add.get(e) || 0) + Math.min(c, 100000));
    }
  }
  for (const [e, c] of add) {
    await dal.run('INSERT INTO user_emoji_freq (user_id, emoji, cnt) VALUES (?, ?, ?) ON CONFLICT(user_id, emoji) DO UPDATE SET cnt = user_emoji_freq.cnt + excluded.cnt', req.user.id, e, c);
  }
  // Больше предела — забываем самые редкие
  if (add.size) await dal.run(`DELETE FROM user_emoji_freq WHERE user_id = ? AND emoji NOT IN
    (SELECT emoji FROM (SELECT emoji FROM user_emoji_freq WHERE user_id = ? ORDER BY cnt DESC LIMIT ?) t)`, req.user.id, req.user.id, EMOJI_KEEP);
  const freq = await emojiFreq(req.user.id);
  // Остальные устройства человека узнают сразу: шлём новые значения изменившихся смайлов
  if (add.size) sendTo(req.user.id, { type: 'emoji_freq', freq: Object.fromEntries([...add.keys()].filter(e => e in freq).map(e => [e, freq[e]])) });
  res.json({ freq });
});

module.exports = router;
module.exports.isImageBuffer = isImageBuffer;
