'use strict';
// Два настоящих сервера, соединённых федерацией: личная переписка и общая группа.
const test = require('node:test');
const assert = require('node:assert/strict');
const { startServer, sleep, until } = require('./helpers');

let a, b, alice, bob, wa, wb;
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const texts = (s, chat) => s.db.prepare('SELECT text FROM messages WHERE chat_id = ? AND deleted = 0 AND system_kind IS NULL ORDER BY id').all(chat).map(r => r.text);
const say = (ws, chat_id, text) => ws.send(JSON.stringify({ type: 'message', chat_id, text, client_id: 't-' + Math.random().toString(36).slice(2, 12) }));
const rowOf = (s, text) => s.db.prepare('SELECT * FROM messages WHERE text = ?').get(text);

test.before(async () => {
  a = await startServer(); b = await startServer();
  alice = await a.user('alice'); bob = await b.user('bob');
  ok(await a.api(a.admin, 'PUT', '/admin/federation/identity', { id: 'aaa', name: 'A', url: a.base }));
  ok(await b.api(b.admin, 'PUT', '/admin/federation/identity', { id: 'bbb', name: 'B', url: b.base }));
  const { key } = ok(await a.api(a.admin, 'POST', '/admin/federation/invites'));
  ok(await b.api(b.admin, 'POST', '/admin/federation/connect', { key }));
  assert.ok(await until(async () => (await a.api(a.admin, 'GET', '/admin/federation')).body.peers?.some(p => p.online), 15000), 'серверы не связались');
  wa = await a.connect(alice.token); wb = await b.connect(bob.token);
});
test.after(async () => { wa?.close(); wb?.close(); await a?.stop(); await b?.stop(); });

test('личный чат через федерацию: отправка, ответ, правка, реакция, удаление', async () => {
  ok(await a.api(alice.token, 'POST', '/contacts', { username: 'bbb:bob' }));
  const shadow = a.db.prepare("SELECT id FROM users WHERE username = 'bbb:bob'").get().id;
  const chat = ok(await a.api(alice.token, 'POST', '/chats/direct', { user_id: shadow })).id;
  say(wa, chat, 'привет из A');
  const got = await until(() => rowOf(b, 'привет из A'));
  assert.ok(got, 'сообщение не дошло');
  say(wb, got.chat_id, 'ответ из B');
  assert.ok(await until(() => rowOf(a, 'ответ из B')), 'ответ не дошёл');
  const mine = rowOf(a, 'привет из A');
  wa.send(JSON.stringify({ type: 'edit_message', message_id: mine.id, text: 'привет, исправлено' }));
  assert.ok(await until(() => rowOf(b, 'привет, исправлено')), 'правка не дошла');
  wb.send(JSON.stringify({ type: 'react', message_id: got.id, reaction: '🔥' }));
  assert.ok(await until(() => a.db.prepare('SELECT 1 FROM reactions WHERE message_id = ?').get(mine.id)), 'реакция не дошла');
  wa.send(JSON.stringify({ type: 'delete_message', message_id: mine.id }));
  assert.ok(await until(() => b.db.prepare('SELECT deleted FROM messages WHERE id = ?').get(got.id).deleted === 1), 'удаление не дошло');
});

test('общая группа: приглашение, сообщения в обе стороны, правка участника', async () => {
  const shadow = a.db.prepare("SELECT id FROM users WHERE username = 'bbb:bob'").get().id;
  const g = ok(await a.api(alice.token, 'POST', '/chats/group', { name: 'Общая', member_ids: [] })).id;
  ok(await a.api(alice.token, 'POST', `/chats/${g}/members`, { user_id: shadow }));
  const mirror = await until(() => b.db.prepare("SELECT id FROM chats WHERE fed_instance = 'aaa'").get());
  assert.ok(mirror, 'приглашение не дошло');
  await b.api(bob.token, 'POST', `/chats/${mirror.id}/invite/accept`);
  assert.ok(await until(() => a.db.prepare('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?').get(g, shadow)), 'участник не добавился');
  say(wa, g, 'всем из A');
  assert.ok(await until(() => texts(b, mirror.id).includes('всем из A')), 'сообщение хозяина не дошло');
  say(wb, mirror.id, 'всем из B');
  assert.ok(await until(() => texts(a, g).includes('всем из B')), 'сообщение участника не дошло');
  const own = rowOf(b, 'всем из B');
  wb.send(JSON.stringify({ type: 'edit_message', message_id: own.id, text: 'из B, исправлено' }));
  assert.ok(await until(() => texts(a, g).includes('из B, исправлено')), 'правка участника не дошла');
  await sleep(200);
  assert.ok(texts(a, g).includes('всем из A'), 'сообщение хозяина на месте');
});
