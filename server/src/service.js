'use strict';
// Служебный администратор (users.is_bot = 4, is_admin = 1): учётная запись только для панели администрирования.
// В списках людей его нет сам собой (они отбирают людей по is_bot), доступ к чату закрывает auth.js, здесь — переход в этот вид и обратно.
const dal = require('./dal');
const spaces = require('./spaces');
const announcements = require('./announcements');
const attach = require('./attach');
const ws = require('./ws');

const warn = (what, e) => console.warn(`[Служебный администратор] ${what}:`, e && e.message);
const step = async (what, fn) => { try { await fn(); } catch (e) { warn(what, e); } };

// Личные переписки (обычные, секретные и служебная «Electron») удаляются с сервера целиком, у обоих собеседников.
// Файл остаётся на диске, только если на него ссылается другое сообщение (его переслали)
async function dropDirects(userId) {
  const chats = await dal.all(`SELECT c.id FROM chats c JOIN chat_members cm ON cm.chat_id = c.id
    WHERE cm.user_id = ? AND c.type = 'direct'`, userId);
  const parse = v => { try { return JSON.parse(v); } catch { return null; } };
  for (const { id } of chats) {
    const members = await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', id);
    const rows = await dal.all('SELECT attachment, forward_data FROM messages WHERE chat_id = ?', id);
    await dal.tx(async () => {
      for (const t of ['webhooks', 'chat_read_state', 'status_log', 'messages']) await dal.run(`DELETE FROM ${t} WHERE chat_id = ?`, id);
      await dal.run('DELETE FROM chats WHERE id = ?', id);
    });
    members.forEach(r => ws.sendTo(r.user_id, { type: 'chat_deleted', chat_id: id }));
    for (const r of rows) {
      await step('файлы переписки', async () => { await attach.release(parse(r.attachment)); await attach.release(parse(r.forward_data)?.attachment); });
    }
  }
}

// Убрать из всех групп и комнат (вместе с темами). Сообщения, написанные там, остаются
async function leaveGroups(userId) {
  const fed = require('./fedgroups');
  const name = (await dal.get('SELECT display_name FROM users WHERE id = ?', userId))?.display_name || '—';
  // Приглашения в группы других серверов, на которые он не ответил, отклоняются
  for (const chat of (await dal.all('SELECT c.* FROM chat_invites i JOIN chats c ON c.id = i.chat_id WHERE i.user_id = ? AND c.fed_instance IS NOT NULL', userId))) {
    await step('отказ от приглашения', () => fed.decline(chat, userId));
  }
  const mine = await dal.all(`SELECT c.* FROM chats c JOIN chat_members cm ON cm.chat_id = c.id
    WHERE cm.user_id = ? AND c.type IN ('group', 'room')`, userId);
  const del = 'DELETE FROM chat_members WHERE chat_id = ? AND user_id = ?';
  for (const chat of mine) {
    await dal.run(del, chat.id, userId);
    ws.sendTo(userId, { type: 'chat_deleted', chat_id: chat.id });
    if (chat.parent_id) continue;   // тема: о выходе сообщает сама комната
    if (chat.fed_instance) {        // зеркало группы с другого сервера — то же, что выйти из неё
      await step('выход из группы другого сервера', async () => { await fed.leaveMirror(chat, userId); await fed.dropMirrorIfEmpty(chat); });
    }
    (await dal.all('SELECT user_id FROM chat_members WHERE chat_id = ?', chat.id)).forEach(r => ws.sendTo(r.user_id, { type: 'reload_chats' }));
    if (!chat.fed_instance) {
      await step('сообщение о выходе', () => announcements.sendSystemMessage(chat.id, `${name} удалён(а) из ${chat.type === 'room' ? 'комнаты' : 'группы'}`, 'member_remove'));
      await step('состав для других серверов', () => fed.sendState(chat));
    }
  }
}

// Из всех пространств. users.workspace_id = 0 — «ни в каком», как у людей с других серверов без общего пространства
async function leaveSpaces(userId) {
  await dal.tx(async () => {
    await dal.run('DELETE FROM user_workspaces WHERE user_id = ?', userId);
    await dal.run('UPDATE users SET workspace_id = 0 WHERE id = ?', userId);
  });
}

// Всё, чего у служебного администратора быть не должно. userId не задан — пройти по всем таким (после восстановления из копии)
async function purge(userId) {
  if (userId === undefined) {
    for (const u of (await dal.all('SELECT id FROM users WHERE is_bot = ?', spaces.SERVICE))) await purge(u.id);
    return;
  }
  await dropDirects(userId);
  await leaveGroups(userId);
  await leaveSpaces(userId);
}

// Список людей у всех и состав общих пространств на других серверах изменились
async function directoryChanged() {
  await step('общие пространства', () => require('./fedspaces').membersChanged());
  ws.broadcastAll({ type: 'directory_changed' });
}

async function enable(userId, actorId) {
  userId = Number(userId);
  // Чужие сеансы закрываем отметкой времени; свой не трогаем — админ остаётся в панели (чат ему закрывает auth.js)
  const logout = userId !== Number(actorId) ? ', sessions_valid_from = unixepoch()' : '';
  await dal.run(`UPDATE users SET is_bot = ?, is_admin = 1, is_manager = 0${logout} WHERE id = ?`, spaces.SERVICE, userId);
  await step('ключи устройств', () => require('./devices').wipe(userId));
  ws.sendTo(userId, { type: 'force_logout' });
  ws.kick(userId);
  await step('подписки на уведомления', () => dal.run('DELETE FROM push_subscriptions WHERE user_id = ?', userId));
  await step('контакты', () => dal.run('DELETE FROM contacts WHERE owner_id = ? OR contact_id = ?', userId, userId));
  await step('ссылки на звонок', async () => {
    const links = require('./calllinks');
    for (const r of (await dal.all('SELECT id FROM call_links WHERE created_by = ? AND closed_at IS NULL', userId))) await links.remove(userId, r.id);
  });
  await purge(userId);
  await directoryChanged();
}

// Обратно в обычные люди: основное пространство. Переписки, группы, комнаты и контакты не возвращаются
async function disable(userId) {
  await dal.run('UPDATE users SET is_bot = 0 WHERE id = ? AND is_bot = ?', Number(userId), spaces.SERVICE);
  await spaces.setWorkspaces(Number(userId), [spaces.DEFAULT_WS]);
  await directoryChanged();
}

module.exports = { enable, disable, purge };
