'use strict';
// Service worker /notify: только уведомления. На iOS 18.4+ уведомление показывает сама система (декларативный пуш),
// и этот код нужен более старым.

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));

self.addEventListener('push', e => {
  let data = {};
  try { data = e.data?.json() || {}; } catch {}
  // Система покажет декларативное уведомление сама: своё поверх него подменило бы адрес нажатия
  if (data.web_push === 8030 && self.PushEvent && 'notification' in self.PushEvent.prototype) return;
  const url = data.notification?.navigate || '/notify/' + (data.chatId ? `?chatId=${data.chatId}` : '');
  const tasks = [self.registration.showNotification(data.title || 'Новое сообщение', {
    body: data.body || '',
    icon: '/notify/icons/icon-192.png',
    tag: data.call ? 'call' : data.chatId ? `chat-${data.chatId}` : 'msg',
    renotify: true,
    data: { url },
  })];
  if (self.navigator.setAppBadge && typeof data.unread === 'number') {
    tasks.push(data.unread > 0 ? self.navigator.setAppBadge(data.unread) : self.navigator.clearAppBadge());
  }
  e.waitUntil(Promise.all(tasks).catch(() => {}));
});

self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = e.notification.data?.url || '/notify/';
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(async list => {
    const open = list.find(c => new URL(c.url).pathname.startsWith('/notify/'));
    if (!open || !open.navigate) return self.clients.openWindow(url);
    await open.focus();
    return open.navigate(url);
  }));
});
