'use strict';
// Удаление секретного чата: настоящий сервер на временной базе
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { startServer, until } = require('./helpers');

let s, alice, bob;
test.before(async () => { s = await startServer(); alice = await s.user('alice'); bob = await s.user('bob'); });
test.after(async () => { await s.stop(); });

const open = (from, to, device) => s.api(from.token, 'POST', '/chats/secret', { user_id: to.id, device_id: device, platform: 'electron' });
const remove = (user, chatId, device) => s.api(user.token, 'DELETE', `/chats/${chatId}?device_id=${device}`);
const exists = chatId => !!s.db.prepare('SELECT 1 FROM chats WHERE id = ?').get(chatId);
const devices = chatId => s.db.prepare('SELECT COUNT(*) c FROM secret_chat_devices WHERE chat_id = ?').get(chatId).c;

// Bob получает ключ по коду alice на ещё одно устройство
async function join(chatId, device) {
  const g = (await s.api(alice.token, 'POST', `/secret/${chatId}/grants`, { device_id: 'a1', platform: 'electron' })).body;
  const r = (await s.api(bob.token, 'POST', `/secret/${chatId}/grants/redeem`, { code: g.code, device_id: device, platform: 'electron', ephemeral_pubkey: 'k' })).body;
  await s.api(alice.token, 'POST', `/secret/${chatId}/requests/${r.request_id}/approve`, { code: g.code, approver_device_id: 'a1', approver_ephemeral_pubkey: 'k', wrapped_secret: 'w', platform: 'electron' });
  const done = await s.api(bob.token, 'POST', `/secret/${chatId}/requests/${r.request_id}/complete`, {});
  assert.equal(done.status, 200, JSON.stringify(done.body));
}

test('оба удалили — чат стирается вместе с забытым устройством и файлами, новый создаётся заново', async () => {
  const chat = (await open(alice, bob, 'a1')).body;
  await join(chat.id, 'b1');
  await join(chat.id, 'b-old');
  const file = path.join(s.dir, 'files', 'secret-test.bin');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, 'x');
  s.db.prepare('INSERT INTO messages (chat_id, sender_id, text, attachment) VALUES (?, ?, ?, ?)')
    .run(chat.id, alice.id, 'шифр', JSON.stringify({ url: '/files/secret-test.bin', enc: 1 }));

  await remove(alice, chat.id, 'a1');
  assert.ok(exists(chat.id), 'удалил один — чат остаётся');
  await remove(bob, chat.id, 'b1');
  assert.ok(!exists(chat.id));
  assert.equal(devices(chat.id), 0);
  assert.ok(!fs.existsSync(file), 'вложение стёрто');

  const again = (await open(alice, bob, 'a1')).body;
  assert.equal(again.created, true);
  assert.notEqual(again.id, chat.id);
  await remove(alice, again.id, 'a1');
});

test('после нового сообщения прежнее удаление не считается', async () => {
  const chat = (await open(alice, bob, 'a1')).body;
  await join(chat.id, 'b1');
  await join(chat.id, 'b2');
  await remove(bob, chat.id, 'b1');
  const ws = await s.connect(alice.token);
  ws.send(JSON.stringify({ type: 'message', chat_id: chat.id, text: 'шифр', client_id: 'secret-1' }));
  assert.ok(await until(() => s.db.prepare('SELECT 1 FROM messages WHERE chat_id = ?').get(chat.id)));
  ws.close();
  await remove(alice, chat.id, 'a1');
  assert.ok(exists(chat.id), 'удаление bob было до сообщения');
  await remove(bob, chat.id, 'b2');
  assert.ok(!exists(chat.id));
});

test('кто открыл чат заново, снова считается участником', async () => {
  const chat = (await open(alice, bob, 'a1')).body;
  await join(chat.id, 'b1');
  await join(chat.id, 'b2');
  await remove(bob, chat.id, 'b1');
  const back = (await open(bob, alice, 'b1')).body;
  assert.equal(back.id, chat.id);
  await remove(alice, chat.id, 'a1');
  assert.ok(exists(chat.id));
  await remove(bob, chat.id, 'b1');
  assert.ok(!exists(chat.id), 'удалили оба, хотя b2 остался в списке');
});
