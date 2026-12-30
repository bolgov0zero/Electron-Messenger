'use strict';
// Страница /notify: код из приложения, привязка, её границы и то, когда она гаснет
const test = require('node:test');
const assert = require('node:assert');
const { startServer } = require('./helpers');
const { buildPayload, deepLink, appleEndpoint } = require('../src/pushpayload');

let s, anna, device;
const keys = { p256dh: 'a', auth: 'b' };
const appUrl = 'https://chat.example.com/notify/';

// Вход приложения на телефоне: с устройством, как у настоящего клиента
async function phone(id) {
  const r = (await s.api(null, 'POST', '/auth/login', { username: 'anna', password: 'test-user-pass', device: { id, platform: 'mobile', name: 'iPhone' } })).body;
  return { token: r.token, deviceKey: r.device_key };
}
const code = async token => (await s.api(token, 'POST', '/push/link/code')).body.code;
const link = (value, extra) => s.api(null, 'POST', '/push/link', { code: value, ...extra });
const page = (key, method, url, body) => s.api(null, method, `/push${url}`, body, { 'X-Notify-Key': key });
const subscribe = (key, endpoint) => page(key, 'PUT', '/link/subscription', { endpoint, keys, app_url: appUrl });
const listed = async () => (await s.api(s.admin, 'GET', '/push/subscriptions')).body.filter(x => x.user_id === anna.id);

test.before(async () => {
  s = await startServer();
  anna = await s.user('anna');
  device = await phone('device-anna-0001');
});
test.after(() => s.stop());

test('код выдаётся только входу с устройства и подходит один раз', async () => {
  assert.equal((await s.api(anna.token, 'POST', '/push/link/code')).status, 400, 'вход без устройства');
  const value = await code(device.token);
  assert.match(value, /^\d{6}$/);
  const wrong = value === '000000' ? '000001' : '000000';
  assert.equal((await link(wrong)).status, 400);
  const linked = await link(value);
  assert.equal(linked.status, 200);
  assert.match(linked.body.key, /^nl_/);
  assert.equal(linked.body.display_name, 'anna');
  assert.equal((await link(value)).status, 400, 'тот же код второй раз');

  const key = linked.body.key;
  // Ключ страницы не открывает ничего, кроме её собственной подписки
  for (const url of ['/chats', '/users', '/push/prefs']) {
    assert.equal((await s.api(null, 'GET', url, null, { 'X-Notify-Key': key })).status, 401, url);
    assert.equal((await s.api(key, 'GET', url)).status, 401, url);
  }
  assert.deepEqual((await page(key, 'GET', '/link')).body, { display_name: 'anna', subscribed: false });

  assert.equal((await page(key, 'PUT', '/link/subscription', { endpoint: 'https://push.example.com/n1', keys, app_url: 'https://chat.example.com/m/' })).status, 400, 'адрес не той страницы');
  assert.equal((await subscribe(key, 'https://127.0.0.1/n1')).status, 400, 'только наружу');
  assert.equal((await subscribe(key, 'https://push.example.com/n1')).status, 200);
  assert.equal((await page(key, 'GET', '/link')).body.subscribed, true);
  assert.equal((await s.api(device.token, 'GET', '/push/link/mine')).body.linked, true);

  // Веб-версия на Apple молчит, пока её заменяет /notify; на других устройствах — нет
  await s.api(device.token, 'POST', '/push/subscribe', { endpoint: 'https://web.push.apple.com/m1', keys, app_url: 'https://chat.example.com/m/' });
  await s.api(device.token, 'POST', '/push/subscribe', { endpoint: 'https://fcm.googleapis.com/m2', keys, app_url: 'https://chat.example.com/m/' });
  const rows = Object.fromEntries((await listed()).map(x => [x.endpoint, [x.kind, x.muted]]));
  assert.deepEqual(rows, {
    'https://push.example.com/n1': ['notify', false],
    'https://web.push.apple.com/m1': ['m', true],
    'https://fcm.googleapis.com/m2': ['m', false],
  });

  assert.equal((await s.api(device.token, 'DELETE', '/push/link/mine')).status, 200);
  assert.equal((await page(key, 'GET', '/link')).body.code, 'unlinked');
  assert.deepEqual((await listed()).map(x => x.kind).sort(), ['m', 'm']);
});

test('выход из приложения гасит привязку', async () => {
  const other = await phone('device-anna-0002');
  const { body } = await link(await code(other.token), { replace_web: false });
  await subscribe(body.key, 'https://push.example.com/n2');
  assert.equal((await listed()).filter(x => x.muted).length, 0, 'веб-версию не заменяли');
  await s.api(null, 'POST', '/auth/device-logout', { key: other.deviceKey });
  assert.equal((await page(body.key, 'GET', '/link')).status, 401);
  assert.equal((await listed()).some(x => x.kind === 'notify'), false);
});

test('удаление подписки администратором отвязывает страницу', async () => {
  const { body } = await link(await code(device.token));
  await subscribe(body.key, 'https://push.example.com/n3');
  const row = (await listed()).find(x => x.kind === 'notify');
  assert.equal((await s.api(s.admin, 'DELETE', `/push/subscriptions/${row.id}`)).status, 200);
  assert.equal((await page(body.key, 'GET', '/link')).status, 401);
});

test('код нельзя подобрать перебором', async () => {
  let status = 0;
  for (let i = 0; i < 12 && status !== 429; i++) status = (await link('111111')).status;
  assert.equal(status, 429);
});

test('содержимое пуша: /notify ведёт на сообщение, /m/ — как раньше', () => {
  const payload = { title: 'Т', body: 'Б', chatId: 7, msgId: 42, unread: 3 };
  assert.equal(buildPayload(appUrl, payload).notification.navigate, 'https://chat.example.com/notify/?chatId=7&msg=42');
  assert.equal(buildPayload('https://chat.example.com/m/', payload).notification.navigate, 'https://chat.example.com/m/?chatId=7');
  assert.equal(deepLink(7, 'chat.example.com:8443', 42), 'electron-messenger://chat/7?server=chat.example.com%3A8443&msg=42');
  assert.equal(buildPayload(appUrl, { ...payload, direct: deepLink(7, 'h') }).notification.navigate, 'electron-messenger://chat/7?server=h');
  assert.equal(appleEndpoint('https://web.push.apple.com/x'), true);
  assert.equal(appleEndpoint('https://push.apple.com.evil.test/x'), false);
});

test('страница отдаётся со значком и без встроенных скриптов', async () => {
  const res = await fetch(`${s.base}/notify/`);
  assert.equal(res.status, 200);
  assert.match(res.headers.get('content-security-policy'), /script-src 'self' 'wasm-unsafe-eval'/);
  for (const file of ['manifest.json', 'sw.js', 'notify.js', 'notify.css', 'icons/apple-touch-icon.png', 'icons/icon-512.png']) {
    assert.equal((await fetch(`${s.base}/notify/${file}`)).status, 200, file);
  }
});
