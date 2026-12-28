'use strict';
// Права на чужие переписки, пересылка и удаление, предел частоты, длина имён
const test = require('node:test');
const assert = require('node:assert/strict');
const { startServer, sleep, until } = require('./helpers');

let s, alice, bob, eve, manager, direct, group;

// Сокет, который запоминает всё пришедшее
async function open(token) {
  const ws = await s.connect(token);
  ws.got = [];
  ws.on('message', raw => ws.got.push(JSON.parse(raw)));
  ws.say = (chat_id, payload) => ws.send(JSON.stringify({ type: 'message', chat_id, client_id: 'c' + Math.random().toString(36).slice(2, 12), ...payload }));
  return ws;
}
const history = async (who, chat) => (await s.api(who.token, 'GET', `/messages/chat/${chat}?limit=200`)).body;
const arrived = (ws, pick) => until(() => ws.got.find(pick));
const newGroup = async name => (await s.api(alice.token, 'POST', '/chats/group', { name, member_ids: [bob.id] })).body.id;

test.before(async () => {
  s = await startServer();
  alice = await s.user('alice'); bob = await s.user('bob'); eve = await s.user('eve');
  await s.api(s.admin, 'POST', '/users', { username: 'boss', password: 'test-user-pass', display_name: 'boss', is_manager: true });
  const r = (await s.api(null, 'POST', '/auth/login', { username: 'boss', password: 'test-user-pass' })).body;
  manager = { id: r.user.id, token: r.token };
  direct = (await s.api(alice.token, 'POST', '/chats/direct', { user_id: bob.id })).body.id;
  group = await newGroup('Свои');
});
test.after(async () => { await s.stop(); });

test('в личную переписку не добавляют и не убирают из неё', async () => {
  for (const who of [manager.token, s.admin]) {
    assert.equal((await s.api(who, 'POST', `/admin/chats/${direct}/members`, { user_id: manager.id })).status, 403);
    assert.equal((await s.api(who, 'DELETE', `/admin/chats/${direct}/members/${bob.id}`)).status, 403);
  }
  assert.equal((await s.api(manager.token, 'GET', `/messages/chat/${direct}`)).status, 403);
});

test('посторонний не может «выйти» из чужой группы и личной переписки', async () => {
  assert.equal((await s.api(eve.token, 'POST', `/chats/${group}/leave`)).status, 403);
  assert.equal((await s.api(eve.token, 'POST', `/chats/${direct}/leave`)).status, 400);
  assert.equal((await s.api(alice.token, 'POST', `/chats/${direct}/leave`)).status, 400);
  assert.ok(!(await history(alice, group)).messages.some(m => /покинул/.test(m.text)));
});

test('вышедший создатель не возвращает себя и не делает гостевых ссылок', async () => {
  const id = await newGroup('Уйду');
  assert.equal((await s.api(alice.token, 'POST', `/chats/${id}/leave`)).status, 200);
  assert.equal((await s.api(alice.token, 'POST', `/chats/${id}/members`, { user_id: alice.id })).status, 403);
  assert.equal((await s.api(alice.token, 'DELETE', `/chats/${id}/members/${bob.id}`)).status, 403);
  assert.equal((await s.api(alice.token, 'POST', '/guest/links', { chat_id: id, ttl_sec: 3600 })).status, 403);
  assert.equal((await history(alice, id)).error, 'Not a member');
});

test('пересылка берётся из исходного сообщения, а не из запроса', async () => {
  const id = await newGroup('Пересылка');
  const b = await open(bob.token), a = await open(alice.token);
  b.say(id, { text: 'настоящий текст сообщения' });
  const src = (await arrived(a, d => d.type === 'message')).message;
  // выдуманные автор и текст заменяются настоящими; начало текста, присланное клиентом, сохраняется
  a.got.length = 0;
  a.say(id, { text: '', forward_data: { user_id: eve.id, name: 'eve', text: 'этого не писали', src: src.id } });
  const fake = (await arrived(a, d => d.type === 'message')).message.forward_data;
  assert.deepEqual([fake.user_id, fake.name, fake.text], [bob.id, 'bob', 'настоящий текст сообщения']);
  a.got.length = 0;
  a.say(id, { text: '', forward_data: { user_id: bob.id, name: { x: 1 }, text: 'настоящий', src: src.id } });
  const cut = (await arrived(a, d => d.type === 'message')).message.forward_data;
  assert.deepEqual([cut.name, cut.text], ['bob', 'настоящий']);
  // без номера, с чужим и удалённым сообщением — отказ с номером отправки
  const e = await open(eve.token);
  const mine = (await s.api(eve.token, 'POST', '/chats/direct', { user_id: alice.id })).body.id;
  for (const fd of [{ user_id: bob.id, name: 'bob', text: 'x' }, { user_id: bob.id, src: src.id }]) {
    e.got.length = 0;
    e.say(mine, { text: '', forward_data: fd });
    const no = await arrived(e, d => d.type === 'send_rejected');
    assert.equal(no?.reason, 'forward_gone');
    assert.ok(no.client_id);
  }
  a.close(); b.close(); e.close();
});

test('удалённое пересланное сообщение не отдаётся с текстом', async () => {
  const id = await newGroup('Удаление');
  const a = await open(alice.token);
  a.say(id, { text: 'секрет' });
  const src = (await arrived(a, d => d.type === 'message')).message;
  a.got.length = 0;
  a.say(id, { text: '', forward_data: { src: src.id } });
  const copy = (await arrived(a, d => d.type === 'message')).message;
  a.send(JSON.stringify({ type: 'delete_message', message_id: copy.id }));
  await arrived(a, d => d.type === 'message_deleted');
  assert.equal(s.db.prepare('SELECT forward_data FROM messages WHERE id = ?').get(copy.id).forward_data, null);
  // запись, удалённая прежней версией: в базе текст остался, но наружу не уходит
  s.db.prepare("UPDATE messages SET forward_data = ? WHERE id = ?").run(JSON.stringify({ user_id: bob.id, name: 'bob', text: 'старое' }), copy.id);
  assert.equal((await history(bob, id)).messages.find(m => m.id === copy.id).forward_data, null);
  const row = (await s.api(bob.token, 'GET', '/chats')).body.find(c => c.id === id);
  assert.equal(row.last_message.forward_data, null);
  a.close();
});

test('пачка сообщений: лишние не пропадают, сервер просит прислать позже и держит порядок', async () => {
  const id = await newGroup('Пачка');
  const a = await open(alice.token);
  for (let i = 0; i < 25; i++) a.say(id, { text: 'пачка ' + i });
  await until(() => a.got.filter(d => d.type === 'send_throttled').length === 5);
  const later = a.got.filter(d => d.type === 'send_throttled');
  assert.equal(later.length, 5);
  assert.ok(later.every(d => d.client_id && d.retry_in > 0 && d.retry_in <= 10_400));
  assert.equal(a.got.filter(d => d.type === 'message').length, 20);
  a.got.length = 0;
  await sleep(later[0].retry_in + 100);
  for (let i = 20; i < 25; i++) a.say(id, { text: 'пачка ' + i });
  await until(() => a.got.filter(d => d.type === 'message').length === 5);
  const texts = (await history(alice, id)).messages.map(m => m.text).filter(t => t.startsWith('пачка '));
  assert.deepEqual(texts, Array.from({ length: 25 }, (_, i) => 'пачка ' + i));
  a.close();
});

test('длинные имена и короткий пароль не принимаются', async () => {
  const long = 'я'.repeat(101);
  assert.equal((await s.api(eve.token, 'PATCH', '/users/me', { display_name: long })).status, 400);
  assert.equal((await s.api(eve.token, 'PATCH', '/users/me', { display_name: 'я'.repeat(100) })).status, 200);
  assert.equal((await s.api(alice.token, 'POST', '/chats/group', { name: long, member_ids: [bob.id] })).status, 400);
  assert.equal((await s.api(alice.token, 'PATCH', `/chats/${group}`, { name: long })).status, 400);
  assert.equal((await s.api(s.admin, 'POST', '/admin/rooms', { name: long })).status, 400);
  assert.equal((await s.api(s.admin, 'POST', '/users', { username: 'x1', password: '12345', display_name: 'x' })).status, 400);
  assert.equal((await s.api(s.admin, 'PATCH', `/users/${eve.id}`, { display_name: long })).status, 400);
});
