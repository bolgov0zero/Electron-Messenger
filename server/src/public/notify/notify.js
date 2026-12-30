'use strict';
// Страница /notify — мост для приложения на iPhone: принимает уведомления и по нажатию открывает приложение.
// Чатов и переписки здесь нет; ключ страницы умеет только подписать и отписать её саму.

const STORE = 'notifyKey';
const $ = id => document.getElementById(id);
const standalone = navigator.standalone === true || matchMedia('(display-mode: standalone)').matches;
const apple = /iPhone|iPad|iPod/.test(navigator.userAgent);
const params = new URLSearchParams(location.search);
let key = '';
try { key = localStorage.getItem(STORE) || ''; } catch {}
let stay = false;

function show(screen) {
  for (const s of document.querySelectorAll('[data-screen]')) s.hidden = s.dataset.screen !== screen;
}
function message(title, text) {
  $('message-title').textContent = title;
  $('message-text').textContent = text;
  show('message');
}
function remember(value) {
  key = value;
  try { value ? localStorage.setItem(STORE, value) : localStorage.removeItem(STORE); } catch {}
}

async function api(method, url, body) {
  const res = await fetch('/api/push' + url, {
    method,
    headers: { 'Content-Type': 'application/json', ...(key ? { 'X-Notify-Key': key } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  }).catch(() => { throw new Error('Нет связи с сервером'); });
  const data = await res.json().catch(() => ({}));
  if (res.ok) return data;
  const error = new Error(data.error || 'Сервер не отвечает');
  error.code = data.code;
  throw error;
}

// Ссылка в приложение: тот же вид, что разбирает клиент (electron-messenger://chat/<id>?server=…&msg=…)
function appLink() {
  const msg = params.get('msg');
  return `electron-messenger://chat/${encodeURIComponent(params.get('chatId'))}?server=${encodeURIComponent(location.host)}${msg ? '&msg=' + encodeURIComponent(msg) : ''}`;
}
function openApp() {
  const link = appLink();
  $('open-app').href = link;
  show('open');
  // iOS может не открыть приложение без нажатия — тогда остаётся кнопка
  location.href = link;
}

function bytes(b64) {
  const raw = atob((b64 + '='.repeat((4 - b64.length % 4) % 4)).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(raw, c => c.charCodeAt(0));
}
async function subscribe() {
  await navigator.serviceWorker.register('/notify/sw.js', { scope: '/notify/' });
  const registration = await navigator.serviceWorker.ready;
  const { key: vapid } = await api('GET', '/vapid-public-key');
  const wanted = bytes(vapid);
  let subscription = await registration.pushManager.getSubscription();
  // Ключи сервера сменились — подписываемся заново
  const used = subscription?.options?.applicationServerKey;
  if (used && String(new Uint8Array(used)) !== String(wanted)) {
    await subscription.unsubscribe();
    subscription = null;
  }
  subscription ||= await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: wanted });
  await api('PUT', '/link/subscription', { app_url: location.origin + '/notify/', ...subscription.toJSON() });
}

function askPermission(denied) {
  $('perm-text').textContent = denied
    ? 'Уведомления запрещены. Откройте «Настройки iPhone → Уведомления», выберите «Уведомления», разрешите и вернитесь сюда.'
    : 'Разрешите уведомления, чтобы узнавать о сообщениях и звонках, когда приложение закрыто.';
  $('allow').textContent = denied ? 'Проверить снова' : 'Разрешить уведомления';
  show('permission');
}

async function start() {
  if (params.get('chatId')) return openApp();
  if (!standalone && !stay) {
    $('stay').hidden = apple;   // на компьютере страницу можно посмотреть и без установки
    return show('install');
  }
  if (!key) return show('link');
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
    return message('Нужна более новая iOS', 'Уведомления для страниц работают с iOS 16.4.');
  }
  try {
    const me = await api('GET', '/link');
    $('who').textContent = me.display_name;
    $('where').textContent = location.host;
    if (Notification.permission !== 'granted') return askPermission(Notification.permission === 'denied');
    await subscribe();
    navigator.clearAppBadge?.().catch(() => {});
    show('ready');
  } catch (e) {
    if (e.code === 'unlinked') {
      remember('');
      $('link-error').textContent = e.message;
      return show('link');
    }
    message('Не получилось', e.message);
  }
}

$('stay').addEventListener('click', () => { stay = true; start(); });
$('retry').addEventListener('click', () => start());
$('to-settings').addEventListener('click', () => {
  history.replaceState(null, '', '/notify/');
  params.delete('chatId');
  start();
});

$('code').addEventListener('input', () => {
  $('code').value = $('code').value.replace(/\D/g, '').slice(0, 6);
  $('link-go').disabled = $('code').value.length !== 6;
  $('link-error').textContent = '';
});
$('link-form').addEventListener('submit', async e => {
  e.preventDefault();
  if ($('code').value.length !== 6) return;
  $('link-go').disabled = true;
  try {
    const linked = await api('POST', '/link', { code: $('code').value, replace_web: $('replace').checked });
    remember(linked.key);
    $('code').value = '';
    await start();
  } catch (err) {
    $('link-error').textContent = err.message;
    $('link-go').disabled = false;
  }
});

// Разрешение iOS спрашивает только по нажатию
$('allow').addEventListener('click', async () => {
  $('perm-error').textContent = '';
  const answer = await Notification.requestPermission();
  if (answer !== 'granted') return askPermission(answer === 'denied');
  try {
    await subscribe();
    show('ready');
  } catch (e) {
    $('perm-error').textContent = e.message;
  }
});

async function test(direct) {
  const note = $('test-note');
  note.textContent = 'Отправляю…';
  try {
    await api('POST', '/link/test', { direct });
    note.textContent = direct
      ? 'Отправлено. Сверните страницу и нажмите на уведомление: если сразу откроется приложение — переход без страницы работает.'
      : 'Отправлено. Сверните страницу: уведомление придёт через несколько секунд.';
  } catch (e) {
    note.textContent = e.message;
  }
}
$('test').addEventListener('click', () => test(false));
$('test-direct').addEventListener('click', () => test(true));

$('unlink').addEventListener('click', async () => {
  if (!confirm('Отвязать это устройство? Уведомления перестанут приходить.')) return;
  try {
    await api('DELETE', '/link');
  } catch (e) {
    if (e.code !== 'unlinked') return message('Не получилось', e.message);
  }
  try {
    const registration = await navigator.serviceWorker.getRegistration('/notify/');
    await (await registration?.pushManager.getSubscription())?.unsubscribe();
  } catch {}
  remember('');
  start();
});

// Вернулись из настроек iPhone — разрешение могли включить
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible' && !document.querySelector('[data-screen="permission"]').hidden) start();
});

start();
