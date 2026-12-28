'use strict';
// Находки аудита 28.12.2026: чтобы исправленное не вернулось.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const WebSocket = require('ws');
const { startServer, sleep, until } = require('./helpers');

let s, mgr, alice;
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
test.before(async () => {
  s = await startServer();
  alice = await s.user('alice'); mgr = await s.user('mgr');
  s.db.prepare('UPDATE users SET is_manager = 1 WHERE id = ?').run(mgr.id);
});
test.after(() => s.stop());

const account = (name, isBot) => s.db.prepare("INSERT INTO users (username, password_hash, display_name, is_bot) VALUES (?, '', ?, ?)").run(name, name, isBot).lastInsertRowid;

test('менеджер не управляет ботами и людьми других серверов, а войти под ними нельзя', async () => {
  for (const [name, kind] of [['bot_x', 1], ['far:bob', 2]]) {
    const id = account(name, kind);
    for (const [m, u, body] of [['PATCH', `/users/${id}/password`, { password: 'new-password-1' }], ['PATCH', `/users/${id}`, { display_name: 'x' }], ['DELETE', `/users/${id}`], ['POST', `/admin/users/${id}/ban`]]) {
      assert.equal((await s.api(mgr.token, m, u, body)).status, 404, `${m} ${u}`);
    }
    assert.equal((await s.api(s.admin, 'PATCH', `/users/${id}/password`, { password: 'new-password-1' })).status, 400, 'пароль не задаётся и администратором');
    // Пароль, заданный раньше, и выданный тогда же токен не действуют
    s.db.prepare('UPDATE users SET password_hash = (SELECT password_hash FROM users WHERE id = ?) WHERE id = ?').run(alice.id, id);
    assert.equal((await s.api(null, 'POST', '/auth/login', { username: name, password: 'test-user-pass' })).status, 401, name);
    const payload = Buffer.from(alice.token.split('.')[1], 'base64url').toString();
    const secret = s.db.prepare("SELECT value FROM settings WHERE key = 'jwt_secret'").get().value;
    const forged = require('jsonwebtoken').sign({ ...JSON.parse(payload), id: Number(id) }, secret);
    assert.equal((await s.api(forged, 'GET', '/chats')).status, 401, 'сессия под ' + name);
  }
});

test('убранный из чата бот лишается вебхука', async () => {
  const room = ok(await s.api(s.admin, 'POST', '/admin/rooms', { name: 'Доска' })).id;
  const hook = ok(await s.api(s.admin, 'POST', '/admin/webhooks', { name: 'Бот', chat_id: room }));
  assert.equal((await fetch(`${s.base}/api/webhooks/${hook.token}?text=один`)).status, 200);
  ok(await s.api(s.admin, 'DELETE', `/admin/chats/${room}/members/${hook.user_id}`));
  assert.equal((await fetch(`${s.base}/api/webhooks/${hook.token}?text=два`)).status, 404);
});

test('страница звонка по ссылке защищена так же, как остальные', async () => {
  const r = await fetch(`${s.base}/k/abc`);
  assert.equal(r.headers.get('x-frame-options'), 'DENY');
  assert.match(r.headers.get('content-security-policy'), /script-src 'self'/);
});

test('токен соединения принимается из заголовка и подпротокола, а не только из адреса', async () => {
  const url = s.base.replace('http', 'ws') + '/ws';
  const opened = ws => new Promise(res => {
    ws.on('message', () => res(true)); ws.on('close', () => res(false)); ws.on('error', () => res(false));
    ws.on('open', () => ws.send(JSON.stringify({ type: 'ping' })));
  });
  for (const [label, make] of [['заголовок', () => new WebSocket(url, { headers: { Authorization: 'Bearer ' + alice.token } })], ['подпротокол', () => new WebSocket(url, ['bearer', alice.token])]]) {
    const ws = make();
    assert.ok(await opened(ws), label);
    ws.close();
  }
  const bad = new WebSocket(url, ['bearer', 'junk']);
  assert.equal(await opened(bad), false);
});

test('предел «без ответа» не обходится двумя соединениями', async () => {
  const ws2 = ok(await s.api(s.admin, 'POST', '/admin/workspaces', { name: 'Другое' })).id;
  const carol = await s.user('carol');
  ok(await s.api(s.admin, 'PATCH', `/users/${carol.id}`, { workspace_ids: [ws2] }));
  ok(await s.api(alice.token, 'POST', '/contacts', { username: 'carol' }));
  const chat = ok(await s.api(alice.token, 'POST', '/chats/direct', { user_id: carol.id })).id;
  const conns = await Promise.all([1, 2, 3].map(() => s.connect(alice.token)));
  await sleep(200);
  for (let i = 0; i < 9; i++) conns[i % 3].send(JSON.stringify({ type: 'message', chat_id: chat, text: 'спам ' + i, client_id: 'l-' + i }));
  await sleep(1000);
  assert.equal(s.db.prepare('SELECT COUNT(*) c FROM messages WHERE chat_id = ? AND sender_id = ?').get(chat, alice.id).c, 2);
  conns.forEach(w => w.close());
});

test('один код двухфакторной защиты — один вход', async () => {
  const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567', secret = 'JBSWY3DPEHPK3PXP';
  const key = Buffer.from([...secret].map(c => A.indexOf(c).toString(2).padStart(5, '0')).join('').match(/.{8}/g).map(x => parseInt(x, 2)));
  const msg = Buffer.alloc(8); msg.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const h = crypto.createHmac('sha1', key).update(msg).digest(), o = h[h.length - 1] & 15;
  const code = String((h.readUInt32BE(o) & 0x7fffffff) % 1e6).padStart(6, '0');
  s.db.prepare('UPDATE users SET totp_required = 1, totp_secret = ? WHERE id = ?').run(secret, mgr.id);
  const enter = async () => {
    const step = ok(await s.api(null, 'POST', '/auth/login', { username: 'mgr', password: 'test-user-pass', context: 'admin' }));
    return (await s.api(null, 'POST', '/auth/totp/verify', { challenge_token: step.challenge_token, code })).status;
  };
  assert.equal(await enter(), 200);
  assert.equal(await enter(), 401);
});

test('сброс привязки гостевой ссылки закрывает прежнему устройству доступ', async () => {
  const g = ok(await s.api(alice.token, 'POST', '/chats/group', { name: 'Гости', member_ids: [] })).id;
  const link = ok(await s.api(alice.token, 'POST', '/guest/links', { chat_id: g, ttl_sec: 3600 }));
  const first = ok(await s.api(null, 'POST', '/guest/open', { token: link.token, name: 'Гость' }));
  assert.equal((await s.api(first.token, 'GET', `/messages/chat/${g}`)).status, 200);
  ok(await s.api(alice.token, 'POST', `/guest/links/${link.id}/reset-device`));
  assert.equal((await s.api(first.token, 'GET', `/messages/chat/${g}`)).status, 401);
  const second = ok(await s.api(null, 'POST', '/guest/open', { token: link.token }));
  assert.equal((await s.api(second.token, 'GET', `/messages/chat/${g}`)).status, 200);
  assert.equal((await s.api(first.token, 'GET', `/messages/chat/${g}`)).status, 401);
});

test('слишком большой файл обрывается во время приёма и на диске не остаётся', async () => {
  for (const k of ['upload_image_max_size', 'upload_video_max_size', 'upload_file_max_size']) s.db.prepare('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)').run(k, '1');
  const before = fs.readdirSync(path.join(s.dir, 'files')).length;
  const fd = new FormData(); fd.append('file', new Blob([Buffer.alloc(8 * 1024 * 1024)]), 'x.txt');
  const r = await fetch(`${s.base}/api/upload`, { method: 'POST', headers: { Authorization: 'Bearer ' + alice.token }, body: fd });
  assert.equal(r.status, 400);
  assert.ok(await until(() => fs.readdirSync(path.join(s.dir, 'files')).length === before), 'остаток загрузки');
});

test('пароль базы вымарывается из журнала установки, а журнал закрывается', () => {
  const file = path.join(s.dir, 'install.log');
  fs.writeFileSync(file, '  лог\n@RESULT|{"host":"127.0.0.1","user":"electron","password":"S3cr\\"et"}\nконец\n', { mode: 0o644 });
  const { clean } = require('../src/installlog');
  assert.equal(clean(file), true);
  const text = fs.readFileSync(file, 'utf8');
  assert.ok(text.includes('"password":"***"') && !text.includes('S3cr'), text);
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  assert.equal(clean(file), false, 'повторно менять нечего');
});
