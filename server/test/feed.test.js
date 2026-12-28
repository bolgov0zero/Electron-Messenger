'use strict';
// Лента и пересылка: настоящий сервер на временной базе SQLite, запросы по HTTP и WebSocket.
const test = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const WebSocket = require('ws');
const Database = require('better-sqlite3');
const { sanitizeHtml } = require('../src/sanitize');

const PORT = 4800 + Math.floor(Math.random() * 100);
const BASE = `http://127.0.0.1:${PORT}`;
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'electron-test-'));
const DB_PATH = path.join(dir, 'chat.db');
let server, admin, alice, bob, group, db;

async function api(token, method, url, body) {
  const res = await fetch(`${BASE}/api${url}`, {
    method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return res.json();
}

function connect(token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${BASE.replace('http', 'ws')}/ws?token=${token}`);
    ws.on('open', () => resolve(ws));
    ws.on('error', reject);
  });
}

// Отправляет сообщение и ждёт, пока сервер разошлёт его самому отправителю
function send(ws, payload) {
  const client_id = 'test-' + Math.random().toString(36).slice(2, 12);
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('нет ответа на отправку')), 5000);
    const on = raw => {
      const d = JSON.parse(raw);
      if (d.type !== 'message' || d.message.client_id !== client_id) return;
      clearTimeout(timer); ws.off('message', on); resolve(d.message);
    };
    ws.on('message', on);
    ws.send(JSON.stringify({ type: 'message', chat_id: group, client_id, ...payload }));
  });
}

test.before(async () => {
  fs.mkdirSync(path.join(dir, 'conf'));
  fs.writeFileSync(path.join(dir, 'conf', 'admin.pass'), 'test-admin-pass');
  server = spawn(process.execPath, [path.join(__dirname, '..', 'src', 'index.js')], {
    env: { ...process.env, DB_PATH, PORT: String(PORT), ELECTRON_CONF_DIR: path.join(dir, 'conf') }, stdio: 'ignore',
  });
  for (let i = 0; ; i++) {
    try { admin = (await api(null, 'POST', '/auth/login', { username: 'admin', password: 'test-admin-pass' })).token; if (admin) break; } catch {}
    if (i > 100) throw new Error('сервер не поднялся');
    await new Promise(r => setTimeout(r, 100));
  }
  await api(admin, 'POST', '/users/me/password', { old_password: 'test-admin-pass', new_password: 'test-admin-pass-2' });
  for (const name of ['alice', 'bob']) await api(admin, 'POST', '/users', { username: name, password: 'test-user-pass', display_name: name });
  alice = await api(null, 'POST', '/auth/login', { username: 'alice', password: 'test-user-pass' });
  bob = await api(null, 'POST', '/auth/login', { username: 'bob', password: 'test-user-pass' });
  group = (await api(alice.token, 'POST', '/chats/group', { name: 'Тест', member_ids: [bob.user.id] })).id;
  db = new Database(DB_PATH);
  const ins = db.prepare('INSERT INTO messages (chat_id, sender_id, text, sent_at) VALUES (?, ?, ?, ?)');
  for (let i = 1; i <= 100; i++) ins.run(group, bob.user.id, 'сообщение ' + i, 1700000000 + i * 90);
});

test.after(async () => {
  db?.close();
  if (server && server.exitCode === null) await new Promise(r => { server.once('exit', r); server.kill(); });
  fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
});

const page = q => api(alice.token, 'GET', `/messages/chat/${group}${q}`);
const ids = () => db.prepare('SELECT id FROM messages WHERE chat_id = ? ORDER BY id').all(group).map(r => r.id);

test('страницы истории не превышают limit, а hasMore не врёт на ровном делении', async () => {
  const all = ids();
  let p = await page('?limit=50');
  assert.equal(p.messages.length, 50);
  assert.equal(p.hasMore, true);
  p = await page(`?limit=50&before=${all[50]}`);
  assert.equal(p.messages.length, 50);
  assert.equal(p.hasMore, false, 'ровно 50 оставшихся — дальше ничего нет');
  p = await page(`?limit=50&after=${all[49]}`);
  assert.equal(p.messages.length, 50);
  assert.equal(p.hasMoreAfter, false);
  p = await page(`?limit=50&around=${all[50]}`);
  assert.equal(p.messages.length, 50);
  assert.ok(p.messages.some(m => m.id === all[50]));
  p = await page('?limit=50&anchor=unread');
  assert.equal(p.messages.length, 50);
  assert.equal(p.first_unread_id, all[0]);
});

test('after=0 — это начало истории, а не последняя страница', async () => {
  const p = await page('?after=0&limit=10');
  assert.equal(p.messages[0].id, ids()[0]);
  assert.equal(p.hasMoreAfter, true);
});

const EVIL = '<img src="x" data-on-error="api" data-a=\'["DELETE","/x"]\'><b>жирный</b>';

test('клиент не может объявить свою пересылку «ботовой»', async () => {
  const src = db.prepare('INSERT INTO messages (chat_id, sender_id, text) VALUES (?, ?, ?)').run(group, bob.user.id, EVIL).lastInsertRowid;
  const ws = await connect(alice.token);
  const m = await send(ws, { text: '', forward_data: { user_id: bob.user.id, name: 'bob', text: EVIL, is_bot: true, src } });
  ws.close();
  assert.equal(m.forward_data.is_bot, false);
});

test('старая запись с is_bot в базе выдаётся без опасной разметки', async () => {
  const r = db.prepare('INSERT INTO messages (chat_id, sender_id, text, forward_data) VALUES (?, ?, ?, ?)')
    .run(group, bob.user.id, '', JSON.stringify({ user_id: bob.user.id, name: 'bob', text: EVIL, is_bot: true }));
  const got = (await page('?limit=5')).messages.find(x => x.id === r.lastInsertRowid);
  assert.ok(!got.forward_data.text.includes('<img'), got.forward_data.text);
  assert.ok(got.forward_data.text.includes('<b>жирный</b>'));
});

test('ответ на системное сообщение: цитата приходит без опасной разметки', async () => {
  const sys = db.prepare("SELECT id FROM users WHERE username = '__system__'").get().id;
  const s = db.prepare('INSERT INTO messages (chat_id, sender_id, text) VALUES (?, ?, ?)').run(group, sys, EVIL);
  const ws = await connect(alice.token);
  const m = await send(ws, { text: 'ответ', reply_to_id: s.lastInsertRowid });
  ws.close();
  assert.ok(!m.reply_text.includes('<img'), m.reply_text);
});

test('пересылка настоящего сообщения бота сохраняет оформление', async () => {
  const bot = db.prepare("INSERT INTO users (username, password_hash, display_name, is_bot) VALUES ('wh_test', '', 'Бот', 1)").run().lastInsertRowid;
  const src = db.prepare('INSERT INTO messages (chat_id, sender_id, text) VALUES (?, ?, ?)').run(group, bot, '<b>отчёт</b> готов').lastInsertRowid;
  const ws = await connect(alice.token);
  const m = await send(ws, { text: '', forward_data: { user_id: bot, name: 'Бот', text: 'подмена', is_bot: true, src } });
  ws.close();
  assert.equal(m.forward_data.is_bot, true);
  assert.equal(m.forward_data.text, '<b>отчёт</b> готов');
});

const BAD_URL = '/files/x"><img src=nope data-on-error=api >/a.pdf';

test('вложение с поддельным адресом не принимается и не выдаётся из старой записи', async () => {
  const ws = await connect(alice.token);
  const m = await send(ws, { text: 'с вложением', attachment: { url: BAD_URL, mime: 'image/png', name: 'x', size: 1 } });
  ws.close();
  assert.equal(m.attachment, null);
  const ins = db.prepare('INSERT INTO messages (chat_id, sender_id, text, attachment, forward_data) VALUES (?, ?, ?, ?, ?)');
  const bad = { url: BAD_URL, thumb: BAD_URL, mime: 'image/png', name: 'x', more: [{ url: BAD_URL }] };
  const r = ins.run(group, bob.user.id, 'старое', JSON.stringify(bad), JSON.stringify({ user_id: bob.user.id, name: 'b', text: '', attachment: bad }));
  const got = (await page('?limit=5')).messages.find(x => x.id === r.lastInsertRowid);
  assert.ok(!JSON.stringify(got).includes('<img'), JSON.stringify(got));
});

test('обычное вложение проходит без изменений', async () => {
  const att = { url: '/files/1700_ab.pdf', thumb: '/files/1700_ab_t.webp', name: 'Отчёт за год.pdf', mime: 'application/pdf', size: 12, width: 100, height: 50 };
  const ws = await connect(alice.token);
  const m = await send(ws, { text: '', attachment: att });
  ws.close();
  const { expired, ...rest } = m.attachment;
  assert.deepEqual(rest, att);
});

test('очистка разметки: повторный проход ничего не портит', () => {
  const once = sanitizeHtml('<a href="https://e.x/?a=1&b=2">ссылка</a> <script>x</script> <img src=x');
  assert.equal(sanitizeHtml(once), once);
  assert.ok(once.includes('a=1&amp;b=2'));
  assert.ok(!/<script|<img/.test(once));
});
