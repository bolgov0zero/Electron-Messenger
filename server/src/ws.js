const { WebSocketServer } = require('ws');
const { filterAsync } = require('./aiter.js');
const dal = require('./dal');
const netutil = require('./netutil');
const maintenance = require('./maintenance');
const spaces = require('./spaces');
const unreadCounts = require('./unread');
const statusMarks = require('./statusmarks');
const { createPushHold } = require('./pushhold');
const gifLib = require('./gif');
const linkPrev = require('./linkprev');
const { sanitizeHtml, safeMessage } = require('./sanitize');
const attach = require('./attach');
const guestLib = require('./guest');
// Требуем лениво, как и sendPushToUser ниже: push.js при загрузке генерирует
// ключи, и раньше времени его дёргать не нужно
async function hasPushSubscription(userId) {
  try { return await require('./routes/push').hasPushSubscription(userId); }
  catch { return false; }
}
const { wsAuth } = require('./auth');

// Текст сообщения: пустые строки в начале и пробелы в конце убираем (отступ первой строки остаётся), сообщение из одних
// невидимых знаков считается пустым, обрезка по лимиту не рвёт пару-суррогат смайла
const BLANK_TEXT = /^[\p{White_Space}\p{Default_Ignorable_Code_Point}\u2800\u3164]*$/u;
function cleanText(s, max) {
  s = s.replace(/^(?:[^\S\n]*\n)+/, '').replace(/\s+$/, '');
  if (BLANK_TEXT.test(s)) return '';
  s = s.slice(0, max);
  return /[\ud800-\udbff]$/.test(s) ? s.slice(0, -1) : s;
}
// Федерация подключается лениво: federation.js сам требует ws.js
const fed = () => require('./federation');
const groups = () => require('./fedgroups');

// Секрет в тексте пуша — ряд брайлевских точек, как в списке чатов клиентов (та же функция, что Fmt.noCode в shared/fmt.js)
const SECRET_DOTS = ['⠶', '⠖', '⠲', '⠦', '⠴', '⠢', '⠒', '⠔', '⠐', '⠠'];
function maskSecret(t) {
  let h = 7, s = '';
  for (const c of t) h = (h * 31 + c.codePointAt(0)) >>> 0;
  for (let i = 0, n = 3 + t.length % 4; i < n; i++) { h = (h * 1103515245 + 12345) >>> 0; s += SECRET_DOTS[(h >>> 16) % SECRET_DOTS.length]; }
  return s;
}

// Ленивая загрузка чтобы избежать циклических зависимостей
async function pushToUser(userId, payload) {
  try { await require('./routes/push').sendPushToUser(userId, payload); } catch (e) {
    console.error('[Push] pushToUser error:', e);
  }
}

// Проверяет, есть ли у пользователя хотя бы одно ОТКРЫТОЕ соединение (readyState===1).
// Нельзя полагаться только на clients.size — зомби-сокеты остаются в Set до срабатывания
// heartbeat (30 сек), не пропуская push-уведомления всё это время.
function hasOpenConnection(userId) {
  const conns = clients.get(userId);
  if (!conns) return false;
  for (const ws of conns) {
    if (ws.readyState === 1) return true;
  }
  return false;
}


function deleteAttachmentFile(attachment) {
  if (!attachment) return;
  try { attach.purge(typeof attachment === 'string' ? JSON.parse(attachment) : attachment); } catch {}
}

// «пользователь:client_id» -> { id сообщения, время }: защита от дублей при повторной отправке (15 минут)
const recentSends = new Map();
const sending = new Set();          // отправки, которые выполняются прямо сейчас (user:client_id)
const reactionNoted = new Map();    // когда автору уже сообщали о реакции этого человека на это сообщение

// userId -> Set<ws>
const clients = new Map();
const pushHold = createPushHold({ clients, dal });
// userId -> 'online'|'offline'
const userStatus = new Map();
// userId -> true, если человек сейчас «с телефона»: в сети, и последним активным был мобильный клиент (/m)
const userMobile = new Map();

let connCounter = 0;
// connId -> { ws, userId, username, displayName, hostname, clientVersion, osPlatform, osRelease, connectedAt }
const connMeta = new Map();

// connId -> { username, displayName, hostname, clientVersion, pct, status, error, startedAt }
// status: 'pending' | 'downloading' | 'installing' | 'restarting' | 'restarted' | 'error'
const updateProgress = new Map();

function initUpdateProgress(connId, target = null) {
  const meta = connMeta.get(connId);
  if (!meta) return;
  updateProgress.set(connId, {
    username: meta.username, displayName: meta.displayName,
    hostname: meta.hostname, clientVersion: meta.clientVersion,
    pct: 0, status: 'pending', error: null, startedAt: Date.now(), target,
  });
  // Чистим записи старше 30 мин чтобы карта не росла бесконечно
  const cutoff = Date.now() - 30 * 60 * 1000;
  for (const [id, entry] of updateProgress) {
    if (entry.startedAt < cutoff) updateProgress.delete(id);
  }
}
function getUpdateProgress() { return Array.from(updateProgress.entries()).map(([connId, e]) => ({ connId, ...e })); }
function clearUpdateProgress(connIds) { connIds.forEach(id => updateProgress.delete(id)); }

function getConn(userId) { return clients.get(userId) || new Set(); }

// exceptDk — соединения устройства с этим ключом не получают событие (уведомление о входе не показывается самому новому устройству)
async function broadcast(chatId, payload, excludeUserId = null, exceptDk = null) {
  const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', chatId);
  members.forEach(({ user_id }) => {
    if (user_id === excludeUserId) return;
    // Гость не получает ничего о сообщениях до своего подключения; цитаты старых сообщений ему скрываются
    const pl = guestLib.isGuest(user_id) ? guestLib.forRecipient(user_id, payload) : payload;
    if (!pl) return;
    const json = JSON.stringify(pl);
    getConn(user_id).forEach(ws => { if (ws.readyState === 1 && !(exceptDk && ws._dk === exceptDk)) ws.send(json); });
  });
}

// Число пересылок сообщения (без удалённых копий) всем в чате, где оно лежит
async function emitForwardCount(srcId) {
  try {
    const r = await dal.get('SELECT chat_id FROM messages WHERE id = ?', srcId);
    if (!r) return;
    const count = Number((await dal.get('SELECT COUNT(*) AS c FROM messages WHERE fwd_src = ? AND deleted = 0', srcId)).c) || 0;
    await broadcast(r.chat_id, { type: 'forward_count', message_id: srcId, count });
  } catch (e) { console.warn('[Пересылки]', e.message); }
}

function sendTo(userId, payload) {
  getConn(userId).forEach(ws => { if (ws.readyState === 1) ws.send(JSON.stringify(payload)); });
}

function getStatus(userId) { return userStatus.get(userId) || 'offline'; }
function getMobile(userId) { return !!userMobile.get(userId) && getStatus(userId) === 'online'; }
// Есть ли у пользователя хоть одно активное WS-соединение (для админки)
function isConnected(userId) {
  const conns = clients.get(userId);
  if (!conns) return false;
  for (const ws of conns) { if (ws.readyState === 1) return true; }
  return false;
}

// Мобильный клиент (/m) открыт и в фокусе: ему системные уведомления не нужны, всё приходит по соединению, а на iOS 18.4+ декларативный пуш
// система показывает сама, без участия страницы, поэтому отсекать его можно только здесь
function hasFocusedMobile(userId) {
  const conns = clients.get(userId);
  if (!conns) return false;
  for (const ws of conns) { if (ws.readyState === 1 && ws._mobile === true && ws._status === 'online') return true; }
  return false;
}

// Агрегированный статус: online, если хоть одно устройство в фокусе; away («отошёл»),
// если есть подключённые устройства, но все без фокуса; иначе offline
function computeStatus(userId) {
  const conns = clients.get(userId);
  if (!conns || !conns.size) return 'offline';
  let away = false;
  for (const ws of conns) {
    if (ws.readyState !== 1) continue;
    if (ws._status === 'online') return 'online';
    if (ws._status === 'away') away = true;
  }
  return away ? 'away' : 'offline';
}

// Телефон показывается только у статуса «в сети» и только если из подключённых в сети клиентов последним был активен мобильный
// (_statusAt — момент последнего set_status). «Отошёл» — всегда обычная точка
function computeMobile(userId, status) {
  if (status !== 'online') return false;
  let best = null;
  for (const ws of clients.get(userId) || []) {
    if (ws.readyState !== 1 || ws._status !== 'online') continue;
    if (!best || (ws._statusAt || 0) >= (best._statusAt || 0)) best = ws;
  }
  return !!(best && best._mobile);
}

// Пересчитать агрегат и разослать собеседникам ТОЛЬКО при реальном изменении статуса (или смене «с телефона»).
async function broadcastStatus(userId) {
  const isGuest = guestLib.isGuest(userId);
  const status = computeStatus(userId);
  const mobile = computeMobile(userId, status);
  if (userStatus.get(userId) === status && !!userMobile.get(userId) === mobile) return; // не изменилось — не шумим
  userStatus.set(userId, status);
  userMobile.set(userId, mobile);
  // Статус видят те, для кого человек виден: его пространство, добавившие его в контакты и администраторы.
  // Из других пространств присутствие не отслеживается
  const online = new Set(clients.keys());
  const peers = (await spaces.presenceViewers(userId)).filter(id => online.has(id));
  let last_seen;
  if (status === 'offline') {
    const row = await dal.get('SELECT last_seen_at FROM users WHERE id = ?', userId);
    last_seen = row?.last_seen_at || Math.floor(Date.now() / 1000);
  }
  const payload = JSON.stringify({ type: 'presence', user_id: userId, status, last_seen, mobile: mobile || undefined });
  peers.forEach(peerId => {
    getConn(peerId).forEach(ws => { if (ws.readyState === 1) ws.send(payload); });
  });
  // Люди с других серверов, которые видят нас взаимно, узнают статус по федерации (гость есть только на этом сервере)
  if (!isGuest) await fed().onPresence(userId, status, last_seen, mobile);
  // Счётчик «в сети N из M» в шапках групп и комнат
  try { await groups().onUserStatus(userId); } catch (e) { console.warn('[Groups] счётчик:', e.message); }
}

// Лимит редактирования сообщений (сек), настраивается в админке. По умолчанию 2 минуты.
async function getEditTimeLimit() {
  const v = Number((await dal.get("SELECT value FROM settings WHERE key = 'edit_time_limit'"))?.value);
  return v > 0 ? v : 120;
}

// Список закреплённых сообщений чата — свежие первыми: плашка показывает
// последнее закреплённое, дальше перебор идёт к более старым.
async function getPins(chatId, floor = 0) {
  return (await dal.all(`
    SELECT p.message_id, p.pinned_by, p.pinned_at,
      m.text, m.deleted, m.attachment,
      COALESCE(u.display_name, m.guest_name, 'Удалённый аккаунт') AS sender_name, (u.is_bot = 1) AS sender_is_bot
    FROM pinned_messages p
    JOIN messages m ON m.id = p.message_id
    LEFT JOIN users u ON u.id = m.sender_id
    WHERE p.chat_id = ? AND m.deleted = 0 AND m.id > ?
    ORDER BY p.pinned_at DESC, p.message_id DESC
  `, chatId, Number(floor) || 0)).map(r => {
    if (r.attachment) { try { r.attachment = JSON.parse(r.attachment); } catch { r.attachment = null; } }
    return r;
  });
}
function sanitizeEncAttachment(att) {
  if (!att || att.enc !== 1 || typeof att.url !== 'string') return null;
  if (!/^\/files\/enc_[\w.-]+$/.test(att.url)) return null;
  if (typeof att.fiv !== 'string' || att.fiv.length > 64) return null;
  return { url: att.url, enc: 1, fiv: att.fiv, size: Number(att.size) || 0 };
}

// Пересылка берётся из исходного сообщения, а не из запроса: иначе «Переслано от …» с любым текстом можно выдумать.
// Клиент говорит только, что пересылает (src) и какую часть: начало текста и одно из вложений (из просмотра фото).
// null — исходное сообщение отправителю не видно: удалено, чужое или из секретного чата
async function forwardSource(userId, asked, floor) {
  const src = Number(asked.src);
  if (!(src > 0) || src <= floor) return null;
  const m = await dal.get(`SELECT m.id, m.fwd_src, m.forward_data, m.text, m.attachment, m.sender_id, COALESCE(u.display_name, m.guest_name, 'Удалённый аккаунт') AS sender_name, u.is_bot, u.username
    FROM messages m JOIN chat_members cm ON cm.chat_id = m.chat_id AND cm.user_id = ? JOIN chats c ON c.id = m.chat_id AND c.is_secret = 0
    LEFT JOIN users u ON u.id = m.sender_id WHERE m.id = ? AND m.deleted = 0`, userId, src);
  if (!m) return null;
  const parse = s => { try { return s ? JSON.parse(s) : null; } catch { return null; } };
  const passed = parse(m.forward_data);   // пересылают уже пересланное: автором остаётся первый
  const own = { user_id: m.sender_id || 0, name: m.sender_name, text: m.text, attachment: parse(m.attachment), is_bot: m.is_bot === 1 && m.username !== '__system__' };
  const url = asked.attachment && asked.attachment.url;
  const holds = x => !!url && attach.list(x.attachment).some(a => a.url === url);
  // Из просмотра фото переслать можно и своё вложение сообщения, у которого есть пересылка
  const base = passed ? (!holds(passed) && holds(own) ? own : passed) : own;
  const full = String(base.text || ''), said = String(asked.text || '');
  let attachment = null;
  if (asked.attachment && base.attachment) {
    const one = !asked.attachment.more?.length && attach.list(base.attachment).find(a => a.url === url);
    attachment = one || base.attachment;
  }
  return {
    src: m.fwd_src || m.id,
    data: {
      user_id: base.user_id || 0, name: String(base.name || ''),
      text: base.is_bot ? sanitizeHtml(full) : (full.startsWith(said) ? said : full).slice(0, 4096),
      attachment: attachment && attachment.gif !== undefined ? gifLib.sanitize(attachment) : attach.sanitize(attachment),
      is_bot: !!base.is_bot,
    },
  };
}

async function getMessageWithStatus(msgId, viewerId) {
  const msg = await dal.get(`
    SELECT m.id, m.chat_id, m.text, m.iv, m.sent_at, m.edited_at, m.deleted, m.undelivered, m.attachment, m.mentions, m.forward_data, m.link_preview, m.system_kind, m.actions, m.call_info, (SELECT COUNT(*) FROM messages fx WHERE fx.fwd_src = m.id AND fx.deleted = 0) AS forward_count,
      u.id as sender_id, u.username as sender_username, COALESCE(u.display_name, m.guest_name, 'Удалённый аккаунт') as sender_name, COALESCE(u.tag, m.guest_tag) as sender_tag, (u.is_bot = 1) as sender_is_bot,
      m.reply_to_id, m.reply_quote,
      rm.text as reply_text, rm.attachment as reply_attachment, rm.deleted as reply_deleted,
      COALESCE(ru.display_name, rm.guest_name, 'Удалённый аккаунт') as reply_sender_name, (ru.is_bot = 1) as reply_sender_is_bot,
      ru.id as reply_sender_id, COALESCE(ru.tag, rm.guest_tag) as reply_sender_tag
    FROM messages m LEFT JOIN users u ON u.id = m.sender_id
    LEFT JOIN messages rm ON rm.id = m.reply_to_id
    LEFT JOIN users ru ON ru.id = rm.sender_id
    WHERE m.id = ?
  `, msgId);
  if (!msg) return null;
  if (msg.attachment) try { msg.attachment = JSON.parse(msg.attachment); } catch { msg.attachment = null; }
  if (msg.attachment?.url) msg.attachment = attach.markExpired(msg.attachment);
  if (msg.mentions) try { msg.mentions = JSON.parse(msg.mentions); } catch { msg.mentions = null; }
  if (msg.reply_attachment) try { msg.reply_attachment = JSON.parse(msg.reply_attachment); } catch { msg.reply_attachment = null; }
  if (msg.forward_data) try { msg.forward_data = JSON.parse(msg.forward_data); } catch { msg.forward_data = null; }
  if (msg.forward_data?.attachment?.url) msg.forward_data.attachment = attach.markExpired(msg.forward_data.attachment);   // пересланный файл могли стереть
  if (msg.link_preview) try { msg.link_preview = JSON.parse(msg.link_preview); } catch { msg.link_preview = null; }
  if (msg.actions) try { msg.actions = JSON.parse(msg.actions); } catch { msg.actions = null; }   // кнопки сообщения (notify.js)

  safeMessage(msg);   // разметка из бот-сообщений и пересылок — только по белому списку (sanitize.js)

  // Статус по отметкам участников: прочитал позднее — прочитал и раннее (msgstatus.js)
  const status = await require('./msgstatus').statusOf(msg.chat_id, { id: msg.id, sender_id: msg.sender_id });
  // Реакции — чтобы WS-payload совпадал по форме с REST /api/messages
  const reactions = await dal.all('SELECT reaction, COUNT(*) as count, group_concat(user_id) as user_ids FROM reactions WHERE message_id = ? GROUP BY reaction', msgId);

  return { ...msg, reactions, status };
}

// Всё, что происходит после того, как сообщение записано в базу: рассылка участникам чата и push.
// Общая для сообщений своих пользователей и пришедших с другого сервера.
async function finishMessage(msgId, chat_id, senderId, clientId, exceptDk = null) {
  const msg = await getMessageWithStatus(msgId, senderId);
  if (clientId) msg.client_id = clientId;   // отправитель по нему находит своё неподтверждённое сообщение
  const chatMeta = await dal.get('SELECT type, name, parent_id, is_secret FROM chats WHERE id = ?', chat_id);
  if (chatMeta?.parent_id) msg.parent_id = chatMeta.parent_id;
  await broadcast(chat_id, { type: 'message', message: msg }, null, exceptDk);

  // Push-уведомления всем участникам (кроме отправителя).
  const chat = chatMeta;
  const allMembers = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ? AND user_id != ?', chat_id, senderId);
  const stmtMuted = 'SELECT 1 FROM muted_chats WHERE user_id = ? AND (chat_id = ? OR chat_id = ?) AND (until IS NULL OR until > unixepoch())';
  allMembers.forEach(async ({ user_id }) => { try {
    const parentId = chatMeta?.parent_id || chat_id;
    if ((await dal.get(stmtMuted, user_id, chat_id, parentId))) return;
    // Сначала проверяем подписку, потом считаем. Раньше порядок был обратный,
    // и счётчик непрочитанного (перебор всей переписки человека) считался
    // каждому получателю на каждое сообщение — включая тех, у кого никакой
    // подписки нет, то есть всех, кто сидит в настольном клиенте. На группе
    // из одиннадцати человек это занимало 122 мс, и всё это время сервер
    // не обслуживал никого: обращения к базе синхронные.
    if (!(await hasPushSubscription(user_id))) return;
    const chatTitle = chat?.is_secret ? 'Секретный чат' : chat?.type === 'direct' ? msg.sender_name : (chat?.name || 'Electron');
    // Человек за компьютером: ждём, не прочтёт ли там (pushhold.js). Счётчик непрочитанного — на момент отправки
    await pushHold.deliver(user_id, chat_id, msgId, async () => {
    const unread = await unreadCounts.total(user_id);
    // Секретный чат: в пуше только факт наличия сообщения, без содержимого —
    // сервер и так не может расшифровать текст, а превью сознательно не
    // показываем даже тем, у кого ключ есть (защита от подглядывания).
    await pushToUser(user_id, {
      title: chatTitle,
      body: chat?.is_secret ? 'Новое сообщение' : (String(msg.text || '').replace(/\|\|(?! )([^|\n]*[^|\n ])\|\|/g, (m, t) => maskSecret(t)) || (msg.attachment ? (msg.attachment.gif ? 'GIF' : msg.attachment.voice ? '🎤 Голосовое сообщение' : msg.attachment.more?.length ? `📎 Вложений: ${msg.attachment.more.length + 1}` : '🖼 Изображение') : '')),
      chatId: chat_id,
      msgId,
      unread,
    });
    });
  } catch (e) { console.warn('[Push] уведомление не отправлено:', e.message); } });
  return msg;
}

// Статус человека с другого сервера приходит по федерации; рассылаем его тем, кто видит присутствие
async function setRemoteStatus(userId, status, lastSeen, mobile) {
  if (lastSeen) { try { await dal.run('UPDATE users SET last_seen_at = ? WHERE id = ?', lastSeen, userId); } catch {} }
  mobile = !!mobile && status === 'online';
  if (userStatus.get(userId) === status && !lastSeen && !!userMobile.get(userId) === mobile) return;
  userStatus.set(userId, status);
  userMobile.set(userId, mobile);
  const payload = JSON.stringify({ type: 'presence', user_id: userId, status, last_seen: status === 'offline' ? (lastSeen || Math.floor(Date.now() / 1000)) : undefined, mobile: mobile || undefined });
  (await spaces.presenceViewers(userId)).forEach(id => getConn(id).forEach(w => { if (w.readyState === 1) w.send(payload); }));
}

// Токен соединения: заголовок Authorization (приложение), подпротокол «bearer, <токен>» (браузер: заголовки ему не даны),
// в адресе — только у прежних клиентов
function wsToken(req, url) {
  const auth = String(req.headers.authorization || '');
  if (auth.startsWith('Bearer ')) return auth.slice(7);
  const offered = String(req.headers['sec-websocket-protocol'] || '').split(',').map(x => x.trim());
  return offered[0] === 'bearer' && offered[1] ? offered[1] : url.searchParams.get('token');
}

// Очередь на ключ: возвращает функцию, освобождающую место следующему
const dmQueues = new Map();
async function dmLock(key) {
  const prev = dmQueues.get(key) || Promise.resolve();
  let release;
  const mine = new Promise(r => { release = r; });
  const tail = prev.then(() => mine);
  dmQueues.set(key, tail);
  await prev;
  return () => { release(); if (dmQueues.get(key) === tail) dmQueues.delete(key); };
}

function setup(server) {
  // maxPayload: вложения ходят через /api/upload, по WS — только текст и метаданные.
  // Без лимита один клиент может прислать фрейм на сотни МБ (дефолт ws — 100 MiB).
  // noServer: на одном порту живут два сокета, клиентский /ws и межсерверный /fed (см. federation.js), разводим их вручную
  const wss = new WebSocketServer({ noServer: true, maxPayload: 256 * 1024 });
  server.on('upgrade', (req, socket, head) => {
    let p = ''; try { p = new URL(req.url, 'http://localhost').pathname; } catch {}
    if (p === '/ws') wss.handleUpgrade(req, socket, head, ws => wss.emit('connection', ws, req));
  });

  // Серверный heartbeat: отлавливаем «зомби»-сокеты (клиент пропал без TCP-close).
  // Без него пользователь остаётся «онлайн», а push ему не уходит.
  const heartbeat = setInterval(() => {
    wss.clients.forEach(ws => {
      if (ws.isAlive === false) { try { ws.terminate(); } catch {} return; }
      ws.isAlive = false;
      try { ws.ping(); } catch {}
    });
  }, 30000);
  wss.on('close', () => clearInterval(heartbeat));

  wss.on('connection', (ws, req) => {
    // Без этого слушателя слишком большой или испорченный кадр ронял весь сервер, причём и без входа.
    // Соединение ws закрывает сам
    ws.on('error', e => console.warn('[WS] соединение:', e && e.message));
    const url = new URL(req.url, 'http://localhost');
    // Проверка токена и подготовка соединения обращаются к базе асинхронно, а клиент может прислать
    // сообщение сразу после открытия. Поэтому слушатель ставится сразу: сообщения копятся и отдаются
    // обработчику в порядке прихода, как только он готов
    let handler = null;
    const queue = [];
    ws.on('message', raw => { if (handler) handler(raw); else queue.push(raw); });
    const setHandler = fn => {
      handler = raw => { Promise.resolve(fn(raw)).catch(e => console.warn('[WS] обработчик:', e && e.message)); };
      queue.splice(0).forEach(handler);
    };
    wsAuth(wsToken(req, url)).then(user => user.must_change_password ? ws.close(1008, 'must_change_password') : attachConn(ws, req, user, setHandler), () => ws.close(1008, 'Unauthorized'))
      .catch(e => { console.warn('[WS] подключение:', e && e.message); try { ws.close(1011, 'error'); } catch {} });
  });

  async function attachConn(ws, req, user, setHandler) {
    if (ws.readyState > 1) return;   // сокет закрылся, пока проверялся токен: событие close уже прошло

    ws.isAlive = true;
    ws.on('pong', () => { ws.isAlive = true; });
    ws._status = 'online'; // уточнится первым set_status от клиента (~через 300мс)
    ws._statusAt = Date.now();

    if (!clients.has(user.id)) clients.set(user.id, new Set());
    clients.get(user.id).add(ws);
    ws._inst = String(new URL(req.url, 'http://localhost').searchParams.get('inst') || '').slice(0, 40) || null;
    require('./calls').onConnect(user.id, ws._inst);   // вернулся после обрыва связи: звонок не трогаем
    ws._dk = user.dk || null;   // ключ устройства, по которому выдан токен: отзыв устройства закрывает его соединения
    await broadcastStatus(user.id);
    if (ws.readyState > 1) {   // закрылся за время рассылки статуса: слушателя close ещё нет, убираем сами
      const c = clients.get(user.id);
      if (c) { c.delete(ws); if (!c.size) clients.delete(user.id); }
      await broadcastStatus(user.id);
      return;
    }

    const connId = ++connCounter;
    const clientIp = netutil.clientIp(req) || '—';
    connMeta.set(connId, { ws, userId: user.id, username: user.username, displayName: user.display_name, hostname: '—', clientVersion: '—', osPlatform: '—', osRelease: '—', installScope: null, connectedAt: Date.now(), clientIp });
    ws._connId = connId;
    // Откуда пришло соединение: чтобы пересчитать адрес, когда меняется список прокси
    ws._from = { headers: { 'x-forwarded-for': req.headers['x-forwarded-for'] }, socket: { remoteAddress: req.socket.remoteAddress } };

    // Изменения переписки от одного соединения выполняются по очереди: иначе на PostgreSQL второе сообщение могло
    // записаться раньше первого, а пачка одинаковых — пройти проверки одновременно
    let order = Promise.resolve();
    const ORDERED = new Set(['message', 'resend_message', 'edit_message', 'delete_message', 'react', 'pin_message', 'unpin_message']);
    setHandler(async raw => {
      let data; try { data = JSON.parse(raw); } catch { return; }
      if (!data || typeof data !== 'object') return;
      if (!ORDERED.has(data.type)) return await handle(data);
      const done = order.then(() => handle(data));
      order = done.then(() => {}, () => {});
      return await done;
    });

    async function handle(data) {

      // Реакции и закрепы расходятся всему чату, а реакция ещё и шлёт уведомление: потоку есть предел
      if (data.type === 'react' || data.type === 'pin_message' || data.type === 'unpin_message' || data.type === 'resend_message' || data.type === 'edit_message') {
        const t = Date.now();
        ws._actTimes = (ws._actTimes || []).filter(x => t - x < 10_000);
        if (ws._actTimes.length >= 40) return;
        ws._actTimes.push(t);
      }
      // Статус расходится всем, кто видит человека: свой предел, с большим запасом против обычной смены
      if (data.type === 'set_status') {
        const t = Date.now();
        ws._statusTimes = (ws._statusTimes || []).filter(x => t - x < 10_000);
        if (ws._statusTimes.length >= 30) return;
        ws._statusTimes.push(t);
      }

      // Гость: короткий список событий (запрет по умолчанию); порог истории применяется ниже, где читаются сообщения
      if (user.is_guest && !guestLib.WS_ALLOW.has(data.type)) return;
      const gfloor = user.is_guest ? guestLib.floorOf(user.id) : 0;

      // Перенос базы: запись запрещена, клиент получает отказ и оставляет сообщение неотправленным
      if (maintenance.isOn() && ['message', 'resend_message', 'edit_message', 'delete_message', 'react', 'pin_message', 'unpin_message', 'read', 'delivered'].includes(data.type)) {
        if (data.type === 'message') ws.send(JSON.stringify({ type: 'send_rejected', chat_id: data.chat_id, reason: 'maintenance', client_id: typeof data.client_id === 'string' ? data.client_id.slice(0, 40) : undefined }));
        return;
      }

      if (data.type === 'message') {
        const { chat_id, reply_to_id, iv } = data;
        const clientId = typeof data.client_id === 'string' && /^[\w.\-]{1,40}$/.test(data.client_id) ? data.client_id : null;
        // Отказ называет сообщение: клиент помечает неотправленным именно его и не теряет набранный текст
        const reject = (reason, extra) => ws.send(JSON.stringify({ type: 'send_rejected', chat_id, reason, ...(clientId ? { client_id: clientId } : {}), ...extra }));
        // Flood-контроль: скользящее окно 20 сообщений / 10 сек на соединение. Лишнее не выбрасываем молча, а просим
        // прислать позже (после обрыва связи очередь уходит пачкой). Пока ждём, задерживаем и следующие: порядок сохраняется
        const nowMs = Date.now();
        ws._msgTimes = (ws._msgTimes || []).filter(t => nowMs - t < 10_000);
        if (ws._msgTimes.length >= 20 || nowMs < (ws._holdUntil || 0)) {
          if (nowMs >= (ws._holdUntil || 0)) ws._holdUntil = ws._msgTimes[0] + 10_100;
          if (clientId) ws.send(JSON.stringify({ type: 'send_throttled', chat_id, client_id: clientId, retry_in: ws._holdUntil - nowMs + 250 }));
          return;
        }
        ws._msgTimes.push(nowMs);
        // Повторная отправка после обрыва связи: сообщение с тем же client_id второй раз не создаём, отдаём уже созданное
        const sendKey = clientId ? user.id + ':' + clientId : null;
        if (sendKey && sending.has(sendKey)) return;   // эхо получат все соединения человека, когда первая закончится
        if (sendKey && recentSends.has(sendKey)) {
          const prev = await getMessageWithStatus(recentSends.get(sendKey).id, user.id);
          if (prev && !prev.deleted) { prev.client_id = clientId; ws.send(JSON.stringify({ type: 'message', message: prev })); }
          return;
        }
        if (sendKey) sending.add(sendKey);
        let unlock = null;
        try {
        const chatRow = await dal.get('SELECT c.is_secret, c.read_only, (SELECT p.read_only FROM chats p WHERE p.id = c.parent_id) AS parent_read_only FROM chats c WHERE c.id = ?', chat_id);
        // Комната «только для чтения» (и её темы) — писать может только вебхук; реакции остаются
        if (chatRow?.read_only || chatRow?.parent_read_only) {
          reject('read_only');
          return;
        }
        const isSecret = !!chatRow?.is_secret;
        // Личный чат: если один из двоих заблокировал другого, сообщение не доставляется
        const dm = await dal.get("SELECT cm.user_id FROM chats c JOIN chat_members cm ON cm.chat_id = c.id WHERE c.id = ? AND c.type = 'direct' AND cm.user_id != ?", chat_id, user.id);
        if (dm) {
          // Проверка предела «без ответа» и его увеличение идут по очереди: иначе сообщения с нескольких соединений проскакивают разом
          unlock = await dmLock(user.id + ':' + dm.user_id);
          if ((await spaces.isService(dm.user_id))) { reject('service'); return; }
          if ((await spaces.isBlocked(dm.user_id, user.id))) { reject('blocked'); return; }
          if ((await spaces.isBlocked(user.id, dm.user_id))) { reject('you_blocked'); return; }
          // Люди из разных пространств: без ответа и без добавления в контакты — не больше DM_LIMIT сообщений подряд
          const lim = await spaces.limitFor(user.id, dm.user_id);
          if (lim && lim.used >= lim.max) { reject('limit', { dm_limit: lim }); return; }
          // Собеседник с другого сервера: соединение должно существовать (не удалено), а секретных чатов с ним нет
          if ((await spaces.isFed(dm.user_id)) && (isSecret || !(await fed().peerOfUser(dm.user_id)))) { reject('federation_off'); return; }
        }
        // Зеркало группы с другого сервера: пока связи нет, писать в него нельзя (сообщение разошлось бы с оригиналом)
        const gm = await dal.get("SELECT fed_instance FROM chats WHERE id = ? AND fed_instance IS NOT NULL", chat_id);
        if (gm) {
          const gp = await fed().peerByInstance(gm.fed_instance);
          if (!gp || gp.status !== 'active' || !fed().isOnline(gp.id)) { reject('fed_offline'); return; }
        }
        // В секретном чате attachment/forward_data пока не поддерживаются (не шифруются),
        // а text — это base64-шифротекст, который нельзя обрезать как обычный текст
        // (slice по символам испортил бы шифротекст) — лимит по длине выше и без .trim().
        // В секретном чате вложение — только зашифрованный файл: имя и тип клиент
        // прячет в шифротексте сообщения, сюда приходит лишь ссылка и вектор
        let attachment = isSecret ? sanitizeEncAttachment(data.attachment) : data.attachment;
        // GIF из Klipy: файла у нас нет, вложение — только проверенные ссылки Klipy; нужен включённый модуль
        if (!isSecret && attachment && typeof attachment === 'object') attachment = attach.sanitize(attachment);
        if (!isSecret && attachment && typeof attachment === 'object' && attachment.gif !== undefined) {
          attachment = gifLib.sanitize(attachment);
          if (!attachment || !(await gifLib.isOn())) { reject('gif_off'); return; }
        }
        const forward_data = isSecret ? null : data.forward_data;
        const text = isSecret
          ? (typeof data.text === 'string' ? data.text.slice(0, 8192) : '')
          : (typeof data.text === 'string' ? cleanText(data.text, 4096) : '');
        // Лимит как в Telegram (4096 символов) — иначе одно гигантское сообщение
        // разойдётся всем участникам и осядет в БД
        const hasForward = !!(forward_data && typeof forward_data === 'object' && (forward_data.src || forward_data.user_id));
        if (!chat_id || (!text && !attachment && !hasForward)) return;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', chat_id, user.id))) return;
        if (reply_to_id) {
          const ref = await dal.get('SELECT chat_id FROM messages WHERE id = ?', reply_to_id);
          if (!ref || ref.chat_id !== chat_id) return;
        }
        // Цитата выделенного фрагмента: только простой текст и только с ответом; в секретных чатах её нет
        const replyQuote = (reply_to_id && !isSecret && typeof data.reply_quote === 'string') ? (data.reply_quote.replace(/\s+/g, ' ').trim().slice(0, 500) || null) : null;

        // Unhide chat for any members who had hidden it (e.g. deleted direct chat)
        const hidden = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ? AND hidden_at IS NOT NULL', chat_id);
        if (hidden.length) {
          await dal.run('UPDATE chat_members SET hidden_at = NULL WHERE chat_id = ? AND hidden_at IS NOT NULL', chat_id);
          hidden.forEach(({ user_id }) => sendTo(user_id, { type: 'reload_chats' }));
        }

        const attJson = attachment ? JSON.stringify(attachment) : null;
        let fd = null, fwdSrc = null;
        if (hasForward) {
          const found = await forwardSource(user.id, forward_data, gfloor);
          if (!found) { reject('forward_gone'); return; }
          fd = found.data;
          if (!user.is_guest) fwdSrc = found.src;   // по нему считается отметка «переслали N раз»
        }
        const fdJson = fd ? JSON.stringify(fd) : null;

        // Превью ссылки: только проверенное (картинка — наша), в секретных чатах не бывает
        const lpObj = isSecret ? null : linkPrev.sanitize(data.link_preview);
        const lpJson = lpObj ? JSON.stringify(lpObj) : null;

        // Упоминания: @username участников чата (кроме себя). В секретном чате text —
        // шифротекст, разбирать его на упоминания бессмысленно и не нужно.
        let mentionsJson = null;
        if (!isSecret && text.includes('@')) {
          const names = [...text.matchAll(/@([\w.-]+(?::[\w.-]+)?)/g)].map(m => m[1].toLowerCase());
          if (names.length) {
            const members = await dal.all('SELECT u.id, u.username FROM users u JOIN chat_members cm ON cm.user_id = u.id WHERE cm.chat_id = ?', chat_id);
            const ids = members.filter(mb => mb.id !== user.id && names.includes(mb.username.toLowerCase())).map(mb => mb.id);
            if (ids.length) mentionsJson = JSON.stringify(ids);
          }
        }

        // Подготавливаем стейтменты вне транзакции — db.prepare нельзя вызывать внутри неё
        const stmtInsertMsg = 'INSERT INTO messages (chat_id, sender_id, text, iv, reply_to_id, attachment, mentions, forward_data, link_preview, fwd_src, reply_quote) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)';
        const stmtGetMembers = 'SELECT user_id FROM chat_members WHERE chat_id = ? AND user_id != ?';

        // Вставка сообщения и статусов доставки в одной транзакции
        const msgId = await dal.tx(() => (async () => {
          const result = await dal.run(stmtInsertMsg, chat_id, user.id, text, isSecret && typeof iv === 'string' ? iv.slice(0, 256) : null, reply_to_id || null, attJson, mentionsJson, fdJson, lpJson, fwdSrc, replyQuote);
          const newMsgId = result.lastInsertRowid;
          // Пометить как delivered тем участникам, которые сейчас онлайн (кроме отправителя)
          const members = await dal.all(stmtGetMembers, chat_id, user.id);
          const online = members.filter(m => hasOpenConnection(m.user_id)).map(m => m.user_id);
          await statusMarks.delivered(chat_id, online, newMsgId, members.length + 1);
          return newMsgId;
        })());

        // Счётчик «без ответа»: своё сообщение увеличивает его у меня, а у собеседника (если он мне писал) сбрасывает
        if (dm) {
          if ((await spaces.limitApplies(user.id, dm.user_id))) { await spaces.limitBump(user.id, dm.user_id); ws.send(JSON.stringify({ type: 'chat_limit', chat_id, dm_limit: (await spaces.limitFor(user.id, dm.user_id)) })); }
          if ((await spaces.limitUsed(dm.user_id, user.id)) > 0) {
            await spaces.limitReset(dm.user_id, user.id);
            sendTo(dm.user_id, { type: 'chat_limit', chat_id, dm_limit: (await spaces.limitFor(dm.user_id, user.id)) });
          }
        }
        if (unlock) { unlock(); unlock = null; }
        if (sendKey) {
          recentSends.set(sendKey, { id: msgId, t: Date.now() });
          if (recentSends.size > 2000) { const old = Date.now() - 900_000; for (const [k, v] of recentSends) if (v.t < old) recentSends.delete(k); }
        }
        await finishMessage(msgId, chat_id, user.id, clientId);
        if (fwdSrc) await emitForwardCount(fwdSrc);   // у автора и читателей исходного сообщения обновится «переслали N раз»
        // Собеседник с другого сервера: сообщение уходит в очередь отправки
        if (dm && (await spaces.isFed(dm.user_id))) await fed().onLocalMessage(msgId);
        // Группа с участниками или хозяином на другом сервере
        if (!dm && !isSecret) await fed().onGroupMessage(msgId);
        } finally {
          if (unlock) unlock();
          if (sendKey) sending.delete(sendKey);
        }
      }

      // «Повторить» у сообщения, которое не принял сервер собеседника: отправляется то же самое
      if (data.type === 'resend_message') {
        const msg = await dal.get('SELECT * FROM messages WHERE id = ? AND deleted = 0 AND undelivered IS NOT NULL', Number(data.message_id));
        if (!msg || msg.sender_id !== user.id) return;
        const dm = await dal.get("SELECT cm.user_id FROM chats c JOIN chat_members cm ON cm.chat_id = c.id WHERE c.id = ? AND c.type = 'direct' AND cm.user_id != ?", msg.chat_id, user.id);
        if (!dm || !(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;
        const reject = (reason, extra) => ws.send(JSON.stringify({ type: 'send_rejected', chat_id: msg.chat_id, reason, message_id: msg.id, ...extra }));
        if ((await spaces.isBlocked(dm.user_id, user.id))) return reject('blocked');
        if ((await spaces.isBlocked(user.id, dm.user_id))) return reject('you_blocked');
        const lim = await spaces.limitFor(user.id, dm.user_id);
        if (lim && lim.used > lim.max) return reject('limit', { dm_limit: lim });
        if (!(await spaces.isFed(dm.user_id)) || !(await fed().peerOfUser(dm.user_id))) return reject('federation_off');
        await dal.run('UPDATE messages SET undelivered = NULL WHERE id = ?', msg.id);
        await broadcast(msg.chat_id, { type: 'message_edited', message: (await getMessageWithStatus(msg.id, user.id)) });
        await fed().onLocalMessage(msg.id);
      }

      if (data.type === 'delivered') {
        const { message_id } = data;
        const msg = await dal.get('SELECT * FROM messages WHERE id = ?', message_id);
        if (!msg || msg.sender_id === user.id || msg.id <= gfloor) return;
        // Членство в чате — как в обработчике 'read' ниже: иначе можно подтвердить
        // доставку чужого сообщения и исказить счётчики статусов
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;
        await statusMarks.delivered(msg.chat_id, [user.id], message_id);
        const updated = await getMessageWithStatus(message_id, msg.sender_id);
        sendTo(msg.sender_id, { type: 'status_update', message: updated });
        if ((await spaces.isFed(msg.sender_id))) await fed().onStatus('dlv', msg.sender_id, user.id, message_id);
      }

      if (data.type === 'read') {
        const { chat_id } = data;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', chat_id, user.id))) return;
        // Только реально непрочитанные — иначе на чате в 5000 сообщений каждый вход
        // в чат рассылал status_update по КАЖДОМУ сообщению (шторм WS + SQL)
        const prevRead = (await statusMarks.marksOf(user.id, chat_id)).r;
        // up_to — прочитано до этого сообщения (клиент показал ленту только до него):
        // как в Telegram, непрочитанное остаётся там, куда человек ещё не долистал
        const upTo = Number.isInteger(data.up_to) && data.up_to > 0 ? data.up_to : null;
        let readTo = null;
        if (upTo) {
          readTo = await unreadCounts.markReadTo(user.id, chat_id, upTo);
          if (!readTo) return;
        }
        const unread = await dal.all(`
          SELECT m.id, m.sender_id FROM messages m
          WHERE m.chat_id = ? AND m.id > ? AND m.sender_id IS NOT ? AND m.deleted = 0${readTo ? ' AND m.id <= ?' : ''}
        `, ...[chat_id, Math.max(gfloor, prevRead), user.id].concat(readTo ? [readTo] : []));
        // Отметка «докуда прочитано» — до раннего выхода: если непрочитанного нет,
        // отметку всё равно надо подтянуть к последнему сообщению, иначе она может
        // отстать и счётчик покажет непрочитанное там, где его нет
        if (!readTo) await unreadCounts.markRead(user.id, chat_id);
        // Остаток непрочитанного после частичного прочтения — всем устройствам, в том числе этому
        const ackPartial = async () => {
          const left = await unreadCounts.inChat(user.id, chat_id), leftMn = await unreadCounts.mentionsInChat(user.id, chat_id);
          const ev = JSON.stringify({ type: 'chat_read', chat_id, unread: left, unread_mentions: leftMn });
          getConn(user.id).forEach(w => { if (w.readyState === 1) w.send(ev); });
        };
        if (!unread.length) { if (readTo) await ackPartial(); return; }
        // Статус — это отметка «прочитано до»: одна запись вместо строки на каждое сообщение
        await statusMarks.read(user.id, chat_id, Math.max(...unread.map(m => m.id)));
        // Одно событие-диапазон на отправителя вместо status_update на каждое
        // сообщение (модель read_up_to из Telegram): меньше трафика и SQL
        const bySender = new Map();
        unread.forEach(({ id, sender_id }) => {
          if (!sender_id) return; // удалённый аккаунт
          const r = bySender.get(sender_id) || { min: id, max: id };
          r.min = Math.min(r.min, id); r.max = Math.max(r.max, id);
          bySender.set(sender_id, r);
        });
        for (const [senderId, r] of bySender) {
          sendTo(senderId, { type: 'status_range', chat_id, kind: 'read', min_id: r.min, max_id: r.max, reader_id: user.id });
          // Отправитель с другого сервера узнаёт о прочтении по федерации
          if ((await spaces.isFed(senderId))) await fed().onStatus('read', senderId, user.id, r.max);
        } ;
        // Синхронизация прочтения между устройствами самого пользователя
        if (readTo) await ackPartial();
        else getConn(user.id).forEach(w => { if (w !== ws && w.readyState === 1) w.send(JSON.stringify({ type: 'chat_read', chat_id })); });
      }

      if (data.type === 'edit_message') {
        const { message_id } = data;
        const text = typeof data.text === 'string' ? cleanText(data.text, 4096) : '';
        if (!text) return;
        const msg = await dal.get('SELECT * FROM messages WHERE id = ? AND deleted = 0', message_id);
        if (!msg || msg.sender_id !== user.id) return;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;   // вышел или исключён
        if (msg.call_info) return;   // запись о звонке не правится: приложения показывают её по пометке, а не по тексту
        // Редактирование в секретных чатах не поддерживается (не шифруется)
        if ((await dal.get('SELECT is_secret FROM chats WHERE id = ?', msg.chat_id))?.is_secret) return;
        if (Date.now() / 1000 - msg.sent_at > (await getEditTimeLimit())) {
          if (ws.readyState === 1) ws.send(JSON.stringify({ type: 'edit_rejected', message_id, reason: 'time' }));
          return;
        }
        // link_preview в запросе: объект — заменить превью, null — убрать, поля нет — оставить как было
        if (data.link_preview !== undefined) {
          const lp = linkPrev.sanitize(data.link_preview);
          await dal.run('UPDATE messages SET link_preview = ? WHERE id = ?', lp ? JSON.stringify(lp) : null, message_id);
        }
        await dal.run('UPDATE messages SET text = ?, edited_at = unixepoch() WHERE id = ?', text, message_id);
        const updated = await getMessageWithStatus(message_id, user.id);
        await broadcast(msg.chat_id, { type: 'message_edited', message: updated });
        // Если сообщение закреплено — обновим текст в плашке, иначе там останется старый
        const isPinned = await dal.get('SELECT 1 FROM pinned_messages WHERE message_id = ?', message_id);
        if (isPinned) await broadcast(msg.chat_id, { type: 'pins_updated', chat_id: msg.chat_id, pins: (await getPins(msg.chat_id)) });
        if (msg.fed_uid) await fed().onEdit(message_id);
      }

      if (data.type === 'delete_message') {
        const { message_id } = data;
        const msg = await dal.get('SELECT * FROM messages WHERE id = ? AND deleted = 0', message_id);
        if (!msg || msg.sender_id !== user.id) return;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;
        // Удаляем файл только если на него нет ссылок из других сообщений (в т.ч. пересланных)
        const attObj = msg.attachment ? (() => { try { return JSON.parse(msg.attachment); } catch { return null; } })() : null;
        if (attObj?.url) {
          await attach.release(attObj, message_id);
        } else if (msg.attachment) {
          deleteAttachmentFile(msg.attachment);
        }
        // Пересланный файл, на который больше никто не ссылается, стирается вместе с сообщением
        try { const fwd = msg.forward_data && JSON.parse(msg.forward_data).attachment; if (fwd?.url) await attach.release(fwd, message_id); } catch {}
        await dal.run("UPDATE messages SET deleted = 1, text = '', attachment = NULL, forward_data = NULL, link_preview = NULL, reply_quote = NULL WHERE id = ?", message_id);
        await broadcast(msg.chat_id, { type: 'message_deleted', message_id, chat_id: msg.chat_id });
        if (msg.fwd_src) await emitForwardCount(msg.fwd_src);   // удалили копию: у исходного сообщения число пересылок уменьшилось
        if (msg.fed_uid) await fed().onDelete(msg);
        // Удаление мягкое (deleted = 1), поэтому ON DELETE CASCADE не сработает —
        // снимаем закрепление руками и сообщаем клиентам
        const wasPinned = (await dal.run('DELETE FROM pinned_messages WHERE message_id = ?', message_id)).changes;
        if (wasPinned) await broadcast(msg.chat_id, { type: 'pins_updated', chat_id: msg.chat_id, pins: (await getPins(msg.chat_id)) });
      }

      if (data.type === 'set_status') {
        const s = data.status;
        if (s === 'online' || s === 'away' || s === 'offline') {
          if (s === 'offline') {
            try { await dal.run('UPDATE users SET last_seen_at = unixepoch() WHERE id = ?', user.id); } catch {}
          }
          ws._status = s;
          ws._statusAt = Date.now();
          // Давно ли трогали мышь и клавиатуру: для уведомлений на телефон; статус человека это не меняет
          ws._idle = typeof data.idle === 'boolean' ? data.idle : undefined;
          await broadcastStatus(user.id);
        }
      }

      if (data.type === 'react') {
        const { message_id, reaction } = data;
        // Любой эмодзи (как в Telegram), но именно эмодзи: короткая строка с пиктограммой
        if (typeof reaction !== 'string' || !reaction || reaction.length > 16) return;
        if (!/\p{Extended_Pictographic}/u.test(reaction) || !/^(?:\p{Extended_Pictographic}|\p{Emoji_Component})+$/u.test(reaction)) return;
        const msg = await dal.get('SELECT * FROM messages WHERE id = ? AND deleted = 0', message_id);
        if (!msg || msg.id <= gfloor) return;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;
        const existing = await dal.get('SELECT 1 FROM reactions WHERE message_id = ? AND user_id = ? AND reaction = ?', message_id, user.id, reaction);
        const isAdd = !existing;
        if (existing) {
          await dal.run('DELETE FROM reactions WHERE message_id = ? AND user_id = ? AND reaction = ?', message_id, user.id, reaction);
        } else {
          await dal.run('INSERT OR IGNORE INTO reactions (message_id, user_id, reaction) VALUES (?, ?, ?)', message_id, user.id, reaction);
        }
        const counts = await dal.all('SELECT reaction, COUNT(*) as count, group_concat(user_id) as user_ids FROM reactions WHERE message_id = ? GROUP BY reaction', message_id);
        await broadcast(msg.chat_id, { type: 'reaction_update', message_id, counts });
        if (msg.fed_uid) await fed().onReact(msg, user.id, reaction, isAdd);

        // Уведомление автору сообщения о новой реакции — только при добавлении
        // (не при снятии) и не самому себе. Только пуш/нативное уведомление,
        // счётчики непрочитанного не трогаем.
        const noteKey = `${user.id}:${message_id}`;
        if (isAdd && msg.sender_id !== user.id && Date.now() - (reactionNoted.get(noteKey) || 0) > 60_000) {
          reactionNoted.set(noteKey, Date.now());
          if (reactionNoted.size > 2000) { const old = Date.now() - 60_000; for (const [k, t] of reactionNoted) if (t < old) reactionNoted.delete(k); }
          const chatMeta = await dal.get('SELECT parent_id FROM chats WHERE id = ?', msg.chat_id);
          const parentId = chatMeta?.parent_id || msg.chat_id;
          const muted = await dal.get('SELECT 1 FROM muted_chats WHERE user_id = ? AND (chat_id = ? OR chat_id = ?) AND (until IS NULL OR until > unixepoch())', msg.sender_id, msg.chat_id, parentId);
          if (!muted) {
            // За компьютером реакцию видно там же: телефон не беспокоим
            if (!pushHold.atComputer(msg.sender_id) && (await hasPushSubscription(msg.sender_id))) {
              await pushToUser(msg.sender_id, {
                title: user.display_name,
                body: `${reaction} на ваше сообщение`,
                chatId: msg.chat_id,
                unread: await unreadCounts.total(msg.sender_id),
              });
            }
            sendTo(msg.sender_id, {
              type: 'reaction_notify',
              chatId: msg.chat_id,
              reactorName: user.display_name,
              reaction,
            });
          }
        }
      }

      // Закрепление доступно любому участнику чата — открепление тоже
      if (data.type === 'pin_message' || data.type === 'unpin_message') {
        const { message_id } = data;
        const msg = await dal.get('SELECT chat_id FROM messages WHERE id = ? AND deleted = 0', message_id);
        if (!msg) return;
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', msg.chat_id, user.id))) return;
        if (data.type === 'pin_message') {
          await dal.run('INSERT OR IGNORE INTO pinned_messages (chat_id, message_id, pinned_by) VALUES (?, ?, ?)', msg.chat_id, message_id, user.id);
        } else {
          await dal.run('DELETE FROM pinned_messages WHERE chat_id = ? AND message_id = ?', msg.chat_id, message_id);
        }
        await fed().onPin(msg.chat_id, message_id, user.id, data.type === 'pin_message');
        await broadcast(msg.chat_id, { type: 'pins_updated', chat_id: msg.chat_id, pins: (await getPins(msg.chat_id)) });
      }

      if (data.type === 'typing') {
        const chat_id = Number(data.chat_id);   // только номер: строку любой длины в памяти не держим
        if (!Number.isSafeInteger(chat_id) || chat_id <= 0) return;
        // Троттлинг: не чаще раза в 2 сек на чат, иначе каждый keystroke уходит всем участникам
        const now = Date.now();
        if (!ws._typingAt || ws._typingAt.size > 500) ws._typingAt = new Map();   // номера чатов присылает клиент
        if (now - (ws._typingAt.get(chat_id) || 0) < 2000) return;
        ws._typingAt.set(chat_id, now);
        if (!(await dal.get('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?', chat_id, user.id))) return;
        // «Печатает…» видят те же, кто видит присутствие: иначе по нему можно узнать, что человек в сети
        (await filterAsync((await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ? AND user_id != ?', chat_id, user.id))
          , async m => (await spaces.canSeePresence(m.user_id, user.id))))
          .forEach(m => sendTo(m.user_id, { type: 'typing', chat_id, user_id: user.id, sender_name: user.display_name, voice: data.voice ? true : undefined }));
        await fed().onTyping(chat_id, user.id);
      }

      // Чат открыт в клиенте: присылаем и обновляем «в сети N из M»
      if (data.type === 'watch_chat') await groups().watch(ws, Number(data.chat_id), user.id);
      if (data.type === 'unwatch_chat') groups().unwatch(ws);

      if (data.type === 'client_info') {
        const meta = connMeta.get(ws._connId);
        if (meta) { meta.hostname = data.hostname || '—'; meta.clientVersion = data.clientVersion || '—'; meta.osPlatform = data.osPlatform || '—'; meta.osRelease = data.osRelease || '—'; meta.installScope = data.installScope || null; meta.updates = Number(data.updates) || 0; meta.channel = data.channel === 'beta' ? 'beta' : 'stable'; meta.journal = data.journal === true; }
        // Мобильная версия (/m) сообщает о себе: от этого зависит значок «с телефона» у статуса
        const mob = data.mobile === true;
        if (ws._mobile !== mob) { ws._mobile = mob; await broadcastStatus(user.id); }
      }

      if (data.type === 'client_log') {
        // Принимаем только от того соединения, которое спрашивали
        const waiter = logWaiters.get(data.req);
        if (waiter && waiter.ws === ws && typeof data.text === 'string') waiter.done(data.text);
      }

      if (data.type === 'update_progress') {
        const entry = updateProgress.get(ws._connId);
        if (entry) {
          entry.pct = typeof data.pct === 'number' ? data.pct : entry.pct;
          entry.status = data.status || entry.status;
          entry.error = data.error || null;
        }
      }

      if (data.type === 'ping') ws.send(JSON.stringify({ type: 'pong' }));

    }

    ws.on('close', async () => {
      try { groups().unwatch(ws); } catch {}
      try { await dal.run('UPDATE users SET last_seen_at = unixepoch() WHERE id = ?', user.id); } catch {}
      const updEntry = updateProgress.get(ws._connId);
      if (updEntry && updEntry.status === 'restarting') { updEntry.status = 'restarted'; updEntry.pct = 100; }
      connMeta.delete(ws._connId);
      const conns = clients.get(user.id);
      if (conns) {
        conns.delete(ws);
        if (!conns.size) clients.delete(user.id);
      }
      // Пересчитываем агрегат: если осталось активное устройство — статус не упадёт в offline.
      await broadcastStatus(user.id);
      // Последнее соединение закрылось — звонок, в котором был человек, не продолжить
      if (!isConnected(user.id)) require('./calls').onDisconnect(user.id, ws._forced ? null : ws._inst);
    });

    // Конфигурация для клиента: лимит редактирования подхватывается без релиза клиента
    ws.send(JSON.stringify({ type: 'connected', user_id: user.id, edit_time_limit: (await getEditTimeLimit()), read_up_to: true }));

    // Авто-доставка при подключении: безопасно, после регистрации всех обработчиков
    setImmediate(async () => {
      try {
        // По одной строке на (чат, отправитель): всё, что новее отметки «доставлено» этого человека
        const undelivered = await dal.all(`
          SELECT m.chat_id, m.sender_id, MIN(m.id) AS min_id, MAX(m.id) AS max_id
          FROM chat_members cm
          JOIN messages m ON m.chat_id = cm.chat_id
          LEFT JOIN chat_read_state s ON s.user_id = cm.user_id AND s.chat_id = cm.chat_id
          WHERE cm.user_id = ? AND m.sender_id IS NOT ? AND m.deleted = 0 AND m.id > ?
            AND m.id > MAX(COALESCE(s.delivered_id, 0), COALESCE(s.last_read_id, 0))
          GROUP BY m.chat_id, m.sender_id
        `, user.id, user.id, user.is_guest ? guestLib.floorOf(user.id) : 0);
        if (!undelivered.length) return;
        const upto = new Map();
        for (const r of undelivered) upto.set(r.chat_id, Math.max(upto.get(r.chat_id) || 0, r.max_id));
        for (const [chatId, id] of upto) await statusMarks.delivered(chatId, [user.id], id);
        for (const r of undelivered) {
          if (!r.sender_id) continue; // удалённый аккаунт
          sendTo(r.sender_id, { type: 'status_range', chat_id: r.chat_id, kind: 'delivered', min_id: r.min_id, max_id: r.max_id, reader_id: user.id });
          if ((await spaces.isFed(r.sender_id))) await fed().onStatus('dlv', r.sender_id, user.id, r.max_id);
        }
      } catch (e) { console.error('auto-deliver error:', e); }
    });
  }
}

// Сколько разных людей сейчас в сети (у одного может быть несколько устройств)
function onlineUserCount() { return new Set(getClients().map(c => c.userId)).size; }
function getClients() {
  return Array.from(connMeta.values()).map(m => ({
    connId: m.ws._connId,
    userId: m.userId,
    username: m.username,
    displayName: m.displayName,
    hostname: m.hostname,
    clientVersion: m.clientVersion,
    osPlatform: m.osPlatform,
    osRelease: m.osRelease,
    installScope: m.installScope,
    updates: m.updates || 0,
    journal: !!m.journal,
    channel: m.channel || 'stable',
    connectedAt: m.connectedAt,
    clientIp: m.clientIp,
    status: userStatus.get(m.userId) || 'offline',
  }));
}

function sendToConn(connId, payload) {
  const meta = connMeta.get(connId);
  if (meta && meta.ws.readyState === 1) meta.ws.send(JSON.stringify(payload));
}

function getConnCount() { return connMeta.size; }

function getConnMeta(connId) { return connMeta.get(connId) || null; }
function refreshClientIps() {
  for (const m of connMeta.values()) if (m.ws._from) m.clientIp = netutil.clientIp(m.ws._from) || '—';
}

// Журнал приложения по запросу админа: приложение отвечает сообщением client_log с тем же номером
const logWaiters = new Map();   // номер запроса -> { ws, done }
let logRequests = 0;
function requestLog(connId, timeout = 10000) {
  const meta = connMeta.get(connId);
  if (!meta || meta.ws.readyState !== 1) return Promise.resolve(null);
  const req = ++logRequests;
  return new Promise(resolve => {
    const done = text => { clearTimeout(timer); logWaiters.delete(req); resolve(text); };
    const timer = setTimeout(done, timeout, null);
    logWaiters.set(req, { ws: meta.ws, done });
    meta.ws.send(JSON.stringify({ type: 'get_log', req }));
  });
}

function broadcastAll(payload) {
  for (const [uid, conns] of clients) {
    if (guestLib.isGuest(uid)) continue;    // объявления и служебные события гостям не нужны
    conns.forEach(ws => { if (ws.readyState === 1) ws.send(JSON.stringify(payload)); });
  }
}
// Разорвать все соединения пользователя (закрытие доступа гостя)
// Отозвано устройство: его соединения получают выход и закрываются, остальные устройства человека не затрагиваются
function kickDevice(userId, dk) {
  getConn(userId).forEach(ws => { if (ws._dk === dk) { ws._forced = true; try { ws.send(JSON.stringify({ type: 'force_logout' })); ws.close(4001, 'device_revoked'); } catch {} } });
}

// Пароль сменили: соединения закрываются, кроме этого устройства. Клиент подключается заново, и сервер пускает только тех,
// чья сессия ещё действует
function dropSessions(userId, keepDk) {
  getConn(userId).forEach(ws => { if (!keepDk || ws._dk !== keepDk) { ws._forced = true; try { ws.close(4001, 'password_changed'); } catch {} } });
}

function kick(userId) {
  getConn(userId).forEach(ws => { ws._forced = true; try { ws.close(4001, 'guest_ended'); } catch {} });
}

module.exports = { refreshClientIps, hasFocusedMobile, setup, kick, dropSessions, kickDevice, finishMessage, getMessageWithStatus, setRemoteStatus, hasOpenConnection, onlineUserCount, getPins, broadcast, broadcastAll, sendTo, getStatus, getMobile, isConnected, getClients, sendToConn, getConnCount, getConnMeta, requestLog, initUpdateProgress, getUpdateProgress, clearUpdateProgress, getMessageWithStatus };
