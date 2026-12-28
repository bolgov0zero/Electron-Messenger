const router = require('express').Router();
const dal = require('../dal');
const unreadCounts = require('../unread');
const { broadcast, getMessageWithStatus } = require('../ws');
const { sanitizeHtml } = require('../sanitize');   // белый список тегов для сообщений ботов

// Rate limit: 30 messages per minute per token
const _rateLimits = new Map();
function checkRateLimit(token) {
  const now = Date.now();
  const times = (_rateLimits.get(token) || []).filter(t => now - t < 60_000);
  if (times.length >= 30) return false;
  times.push(now);
  _rateLimits.set(token, times);
  return true;
}

async function handleWebhook(req, res) {
  const { token } = req.params;
  const rawText = req.method === 'GET' ? req.query.text : req.body?.text;
  if (!rawText) return res.status(400).json({ ok: false, error: 'missing text' });

  // Заблокированный бот не пишет
  const wh = await dal.get(`
    SELECT w.id, w.user_id, w.chat_id FROM webhooks w JOIN users u ON u.id = w.user_id WHERE w.token = ? AND COALESCE(u.banned, 0) = 0
  `, token);
  if (!wh) return res.status(404).json({ ok: false, error: 'invalid token' });

  const chat = await dal.get('SELECT id FROM chats WHERE id = ?', wh.chat_id);
  if (!chat) return res.status(410).json({ ok: false, error: 'chat not found' });

  if (!checkRateLimit(token)) return res.status(429).json({ ok: false, error: 'rate limit exceeded' });

  const text = sanitizeHtml(rawText);
  if (!text.replace(/<[^>]*>/g, '').trim()) return res.status(400).json({ ok: false, error: 'empty text after sanitization' });

  const result = await dal.run('INSERT INTO messages (chat_id, sender_id, text) VALUES (?, ?, ?)', wh.chat_id, wh.user_id, text);
  const msg = await getMessageWithStatus(result.lastInsertRowid, null);
  const chatMeta = await dal.get('SELECT parent_id FROM chats WHERE id = ?', wh.chat_id);
  if (chatMeta?.parent_id) msg.parent_id = chatMeta.parent_id;
  await broadcast(wh.chat_id, { type: 'message', message: msg });
  // Комната с участниками на других серверах: сообщение вебхука уходит и им
  try { await require('../federation').onGroupMessage(result.lastInsertRowid); } catch (e) { console.warn('[Fed] вебхук:', e.message); }

  // Push notifications
  try {
    const { sendPushToUser } = require('./push');
    const chatRow = await dal.get('SELECT type, name FROM chats WHERE id = ?', wh.chat_id);
    const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ? AND user_id != ?', wh.chat_id, wh.user_id);
    const { hasPushSubscription } = require('./push');
    for (const { user_id } of members) {
      // «Без звука» действует и на вебхуки — на чат и на всю комнату, если это тема
      if (await dal.get('SELECT 1 FROM muted_chats WHERE user_id = ? AND (chat_id = ? OR chat_id = ?) AND (until IS NULL OR until > unixepoch())', user_id, wh.chat_id, chatMeta?.parent_id || wh.chat_id)) continue;
      // Подписки нет — считать непрочитанное незачем (см. ws.js)
      if (!(await hasPushSubscription(user_id))) continue;
      const unread = await unreadCounts.total(user_id);
      await sendPushToUser(user_id, {
        title: chatRow?.name || msg.sender_name,
        body: msg.text.replace(/<br\s*>|<\/?blockquote\s*>/gi, '\n').replace(/<[^>]*>/g, '')
          .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/\n{2,}/g, '\n').trim(),
        chatId: wh.chat_id,
        unread,
      });
    }
  } catch {}

  res.json({ ok: true, message_id: Number(result.lastInsertRowid) });
}

router.post('/:token', handleWebhook);
router.get('/:token', handleWebhook);

module.exports = router;
