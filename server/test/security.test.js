'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const { startServer, sleep, until } = require('./helpers');
const { isPrivateIp } = require('../src/linkprev');

let s, alice, bob;
test.before(async () => { s = await startServer(); alice = await s.user('alice'); bob = await s.user('bob'); });
test.after(() => s.stop());

async function upload(token, name, data, query = '', type = 'application/octet-stream') {
  const fd = new FormData(); fd.append('file', new Blob([data], { type }), name);
  const r = await fetch(`${s.base}/api/upload${query}`, { method: 'POST', headers: { Authorization: 'Bearer ' + token }, body: fd });
  return { status: r.status, body: await r.json().catch(() => null) };
}

test('зашифрованный файл не отдаётся в обход проверки, а чужой скрипт из файла не выполнится', async () => {
  const up = await upload(bob.token, 'p.xht', '<html xmlns="http://www.w3.org/1999/xhtml"><script>1</script></html>', '?enc=1');
  assert.equal(up.status, 200);
  assert.match(up.body.url, /^\/files\/enc_[\w]+$/, 'расширение не сохраняется');
  for (const url of [up.body.url, up.body.url.replace('/enc_', '/%65nc_'), up.body.url.replace('/enc_', '/%45NC_'), up.body.url.replace('/files/', '/files/x/..%2f')]) {
    const r = await fetch(s.base + url);
    assert.ok(r.status >= 400, url + ' → ' + r.status);
  }
});

test('обычный файл: всё, кроме картинок, звука, видео, PDF и текста, скачивается и без скриптов', async () => {
  s.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('upload_file_extensions', 'xht,txt,pdf')").run();
  const up = await upload(bob.token, 'a.xht', '<x/>');
  const r = await fetch(s.base + up.body.url);
  assert.equal(r.headers.get('content-disposition'), 'attachment');
  assert.match(r.headers.get('content-security-policy'), /sandbox/);
});

test('пометка секретного чата не обходит лимит размера', async () => {
  s.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('upload_image_max_size', '1')").run();
  s.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('upload_video_max_size', '1')").run();
  s.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('upload_file_max_size', '1')").run();
  const r = await upload(bob.token, 'x.exe', Buffer.alloc(3 * 1024 * 1024), '?enc=1');
  assert.equal(r.status, 400, JSON.stringify(r.body));
});

// Код TOTP текущего окна
function totp(secret) {
  const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = [...secret].map(c => A.indexOf(c).toString(2).padStart(5, '0')).join('');
  const key = Buffer.from(bits.match(/.{8}/g).map(b => parseInt(b, 2)));
  const msg = Buffer.alloc(8); msg.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const h = crypto.createHmac('sha1', key).update(msg).digest(), o = h[h.length - 1] & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1e6).padStart(6, '0');
}

test('двухфакторная защита: админские действия только по токену после кода', async () => {
  const admin2 = (await s.api(s.admin, 'POST', '/users', { username: 'boss', password: 'boss-password', display_name: 'boss', is_admin: true })).status;
  assert.equal(admin2, 200);
  s.db.prepare("UPDATE users SET totp_required = 1, totp_secret = 'JBSWY3DPEHPK3PXP', must_change_password = 0 WHERE username = 'boss'").run();
  const plain = (await s.api(null, 'POST', '/auth/login', { username: 'boss', password: 'boss-password' })).body.token;
  for (const [m, u] of [['GET', '/admin/users'], ['POST', '/users'], ['GET', '/push/subscriptions']]) {
    const r = await s.api(plain, m, u, m === 'POST' ? { username: 'evil', password: 'evil-password', display_name: 'e', is_admin: true } : undefined);
    assert.equal(r.status, 401, m + ' ' + u);
    assert.equal(r.body.code, 'mfa_required');
  }
  assert.equal((await s.api(plain, 'GET', '/chats')).status, 200, 'чат без кода работает как раньше');
  const step = (await s.api(null, 'POST', '/auth/login', { username: 'boss', password: 'boss-password', context: 'admin' })).body;
  const full = (await s.api(null, 'POST', '/auth/totp/verify', { challenge_token: step.challenge_token, code: totp('JBSWY3DPEHPK3PXP') })).body.token;
  assert.equal((await s.api(full, 'GET', '/admin/users')).status, 200);
  const refreshed = (await s.api(full, 'GET', '/auth/refresh')).body.token;
  assert.equal((await s.api(refreshed, 'GET', '/admin/users')).status, 200, 'продление не теряет отметку');
});

test('смена пароля закрывает старые сессии: чужую — сразу, свою оставляет', async () => {
  const carol = await s.user('carol');
  await sleep(1100);   // два входа в одну секунду дают одинаковый токен — это был бы один и тот же вход
  const other = (await s.api(null, 'POST', '/auth/login', { username: 'carol', password: 'test-user-pass' })).body.token;
  assert.equal((await s.api(carol.token, 'POST', '/users/me/password', { old_password: 'test-user-pass', new_password: 'carol-new-pass' })).status, 200);
  assert.equal((await s.api(other, 'GET', '/chats')).status, 401);
  assert.equal((await s.api(carol.token, 'GET', '/chats')).status, 200, 'тот, кто менял, остаётся в системе');
  const ws = await s.connect(carol.token);
  let closed = null; ws.on('close', c => { closed = c; });
  assert.equal((await s.api(s.admin, 'PATCH', `/users/${carol.id}/password`, { password: 'reset-by-admin' })).status, 200);
  assert.ok(await until(() => closed), 'соединение закрыто');
  assert.equal((await s.api(carol.token, 'GET', '/auth/refresh')).status, 401);
  assert.equal((await s.api(carol.token, 'GET', '/auth/me')).status, 401);
});

test('адрес из X-Forwarded-For принимается только от прокси своей сети', () => {
  const proxyaddr = require('proxy-addr');
  const { TRUST } = require('../src/netutil');
  const trust = proxyaddr.compile(TRUST);
  const req = remote => ({ socket: { remoteAddress: remote }, headers: { 'x-forwarded-for': '6.6.6.6' } });
  assert.equal(proxyaddr(req('203.0.113.7'), trust), '203.0.113.7', 'чужой заголовок не меняет адрес');
  assert.equal(proxyaddr(req('127.0.0.1'), trust), '6.6.6.6', 'прокси на этой машине');
});

test('превью ссылок не ходит во внутреннюю сеть ни в какой записи адреса', () => {
  for (const ip of ['127.0.0.1', '10.1.2.3', '169.254.169.254', '::1', '::ffff:127.0.0.1', '::ffff:7f00:1', '::ffff:a9fe:a9fe', '64:ff9b::7f00:1', '2002:7f00:1::', 'fd00::1', 'мусор']) assert.equal(isPrivateIp(ip), true, ip);
  for (const ip of ['8.8.8.8', '93.184.216.34', '2606:4700:4700::1111']) assert.equal(isPrivateIp(ip), false, ip);
});

test('подписка на уведомления — только https и только наружу', async () => {
  for (const endpoint of ['http://push.example.com/x', 'https://127.0.0.1/x', 'https://localhost/x', 'https://[::ffff:7f00:1]/x']) {
    const r = await s.api(alice.token, 'POST', '/push/subscribe', { endpoint, keys: { p256dh: 'a', auth: 'b' } });
    assert.equal(r.status, 400, endpoint);
  }
});

test('исключённый из группы не меняет и не удаляет свои старые сообщения', async () => {
  const g = (await s.api(alice.token, 'POST', '/chats/group', { name: 'G', member_ids: [bob.id] })).body.id;
  const ws = await s.connect(bob.token);
  ws.send(JSON.stringify({ type: 'message', chat_id: g, text: 'было', client_id: 'p1' }));
  const row = await until(() => s.db.prepare("SELECT id FROM messages WHERE chat_id = ? AND text = 'было'").get(g));
  await s.api(alice.token, 'DELETE', `/chats/${g}/members/${bob.id}`);
  ws.send(JSON.stringify({ type: 'edit_message', message_id: row.id, text: 'стало' }));
  ws.send(JSON.stringify({ type: 'delete_message', message_id: row.id }));
  await sleep(400); ws.close();
  assert.deepEqual(s.db.prepare('SELECT text, deleted FROM messages WHERE id = ?').get(row.id), { text: 'было', deleted: 0 });
});

test('одна отправка с двух соединений сразу не задваивается, а порядок сохраняется', async () => {
  const g = (await s.api(alice.token, 'POST', '/chats/group', { name: 'D', member_ids: [bob.id] })).body.id;
  const a = await s.connect(alice.token), b = await s.connect(alice.token);
  const msg = JSON.stringify({ type: 'message', chat_id: g, text: 'один раз', client_id: 'dup-1' });
  a.send(msg); b.send(msg); a.send(msg);
  for (let i = 0; i < 8; i++) a.send(JSON.stringify({ type: 'message', chat_id: g, text: 'п' + i, client_id: 'o-' + i }));
  await sleep(700); a.close(); b.close();
  const rows = s.db.prepare("SELECT text FROM messages WHERE chat_id = ? AND system_kind IS NULL ORDER BY id").all(g).map(r => r.text);
  assert.equal(rows.filter(t => t === 'один раз').length, 1);
  assert.deepEqual(rows.filter(t => t.startsWith('п')), [0, 1, 2, 3, 4, 5, 6, 7].map(i => 'п' + i));
});

test('секретный чат: сервер не получает код, а только его отпечаток', async () => {
  const chat = (await s.api(alice.token, 'POST', '/chats/secret', { user_id: bob.id, device_id: 'dev-a', platform: 'electron' })).body;
  assert.ok(chat.id, JSON.stringify(chat));
  const lookup = crypto.randomBytes(32).toString('hex');
  const grant = (await s.api(alice.token, 'POST', `/secret/${chat.id}/grants`, { device_id: 'dev-a', platform: 'electron', code_lookup: lookup })).body;
  assert.equal(grant.v, 2); assert.equal(grant.code, undefined);
  const wrong = await s.api(bob.token, 'POST', `/secret/${chat.id}/grants/redeem`, { code_lookup: 'f'.repeat(64), device_id: 'dev-b', ephemeral_pubkey: 'k' });
  assert.equal(wrong.status, 404);
  const ok = await s.api(bob.token, 'POST', `/secret/${chat.id}/grants/redeem`, { code_lookup: lookup, device_id: 'dev-b', ephemeral_pubkey: 'k' });
  assert.ok(ok.body.request_id, JSON.stringify(ok.body));
  const approve = await s.api(alice.token, 'POST', `/secret/${chat.id}/requests/${ok.body.request_id}/approve`, { code_lookup: lookup, approver_device_id: 'dev-a', approver_ephemeral_pubkey: 'k', wrapped_secret: 'w', platform: 'electron' });
  assert.equal(approve.status, 200, JSON.stringify(approve.body));
});
