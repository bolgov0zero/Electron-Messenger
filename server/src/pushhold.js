'use strict';
// ── УВЕДОМЛЕНИЕ НА ТЕЛЕФОН, ПОКА ЧЕЛОВЕК ЗА КОМПЬЮТЕРОМ ──
// Если человек сейчас сидит за компьютером с открытым приложением, уведомление на телефон придерживается на несколько
// секунд и не уходит, когда сообщение за это время прочитано (как в Telegram). Во всех остальных случаях — сразу.
//
// «За компьютером»: приложение не на телефоне, окно в фокусе (статус online) и человек недавно трогал мышь или
// клавиатуру. Последнее клиент сообщает полем idle. Прежние клиенты его не присылают: при открытом и брошенном окне
// они отмечают сообщения прочитанными, поэтому им веры нет и уведомление уходит как раньше.

const HOLD_MS = Number(process.env.PUSH_HOLD_MS) || 6000;

function createPushHold({ clients, dal, delayMs = HOLD_MS }) {
  function atComputer(userId) {
    for (const ws of clients.get(userId) || []) {
      if (ws.readyState === 1 && !ws._mobile && ws._status === 'online' && ws._idle === false) return true;
    }
    return false;
  }

  // Прочитано (или уже удалено) — напоминать не о чем
  async function seen(userId, chatId, messageId) {
    if (await dal.get('SELECT 1 FROM chat_read_state WHERE user_id = ? AND chat_id = ? AND last_read_id >= ?', userId, chatId, messageId)) return true;
    return !(await dal.get('SELECT 1 FROM messages WHERE id = ? AND deleted = 0', messageId));
  }

  // send() — отправить уведомление; вызывается сразу или после задержки, если сообщение так и не прочитали
  async function deliver(userId, chatId, messageId, send) {
    if (!atComputer(userId)) return send();
    const timer = setTimeout(async () => {
      try { if (!(await seen(userId, chatId, messageId))) await send(); }
      catch (e) { console.warn('[Push] отложенное уведомление не отправлено:', e.message); }
    }, delayMs);
    timer.unref?.();
  }

  return { atComputer, deliver };
}

module.exports = { createPushHold, HOLD_MS };
