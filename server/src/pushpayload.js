'use strict';
// Содержимое пуша под адрес подписки. Отдельным модулем: проверяется тестом без базы.

// Ссылка, открывающая чат в приложении на iPhone. host — адрес сервера, каким его знает подписка
function deepLink(chatId, host, msgId) {
  return `electron-messenger://chat/${encodeURIComponent(chatId)}?server=${encodeURIComponent(host)}${msgId ? '&msg=' + encodeURIComponent(msgId) : ''}`;
}

// Декларативный Web Push (Safari 18.4+): адрес для открытия указан прямо в уведомлении (navigate), и нажатие на него
// не зависит от service worker, который на iOS событие нажатия не всегда получает. Старое содержимое (title, body, chatId,
// unread) остаётся на верхнем уровне: браузеры без декларативных пушей отдают его service worker'у, как раньше.
function buildPayload(appUrl, payload) {
  if (!appUrl) return payload;
  let navigate;
  try {
    const u = new URL(appUrl);
    if (u.pathname === '/beta/') u.pathname = '/m/';   // подписки, оформленные в бете (убрана в s2.31.0), открывают /m/
    if (payload.chatId) u.searchParams.set('chatId', String(payload.chatId));
    if (payload.call) u.searchParams.set('call', String(payload.call));
    // Мост в приложение открывает чат сразу на нужном сообщении
    if (u.pathname === '/notify/' && payload.chatId && payload.msgId) u.searchParams.set('msg', String(payload.msgId));
    navigate = u.toString();
  } catch { return payload; }
  if (payload.direct) navigate = payload.direct;   // проверка: открыть приложение прямо из уведомления, без страницы
  const n = { title: payload.title || 'Новое сообщение', body: payload.body || '', navigate, silent: false };
  if (typeof payload.unread === 'number') n.app_badge = String(payload.unread);
  return Object.assign({ web_push: 8030, notification: n }, payload);
}

// Подписка службы Apple: iPhone, iPad и Safari на Mac
function appleEndpoint(endpoint) {
  try { return /(^|\.)push\.apple\.com$/.test(new URL(endpoint).hostname); } catch { return false; }
}

module.exports = { buildPayload, deepLink, appleEndpoint };
