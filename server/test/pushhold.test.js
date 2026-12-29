'use strict';
// Уведомление на телефон придерживается, пока человек за компьютером, и не уходит о прочитанном
const test = require('node:test');
const assert = require('node:assert');
const { createPushHold } = require('../src/pushhold');

const conn = extra => ({ readyState: 1, _status: 'online', _idle: false, ...extra });
const wait = ms => new Promise(r => setTimeout(r, ms));
// База из двух вопросов: прочитано ли и живо ли сообщение
const base = state => ({ get: async sql => (sql.includes('chat_read_state') ? (state.read ? 1 : undefined) : (state.deleted ? undefined : 1)) });

test('за компьютером — ждём и молчим о прочитанном; иначе сразу', async () => {
  const state = { read: false, deleted: false }, clients = new Map();
  const hold = createPushHold({ clients, dal: base(state), delayMs: 20 });
  let sent = 0;
  const send = async () => { sent++; };

  await hold.deliver(1, 5, 10, send);
  assert.strictEqual(sent, 1, 'никого у компьютера — сразу');

  clients.set(1, new Set([conn()]));
  await hold.deliver(1, 5, 11, send);
  assert.strictEqual(sent, 1, 'за компьютером — придержали');
  await wait(60);
  assert.strictEqual(sent, 2, 'не прочитал — отправили');

  await hold.deliver(1, 5, 12, send);
  state.read = true;
  await wait(60);
  assert.strictEqual(sent, 2, 'прочитал за это время — не отправили');

  state.read = false;
  await hold.deliver(1, 5, 13, send);
  state.deleted = true;
  await wait(60);
  assert.strictEqual(sent, 2, 'сообщение удалили — не отправили');
});

test('кто не считается сидящим за компьютером', () => {
  const clients = new Map(), hold = createPushHold({ clients, dal: base({}), delayMs: 20 });
  for (const [why, c] of [
    ['телефон', conn({ _mobile: true })],
    ['окно не в фокусе', conn({ _status: 'away' })],
    ['отошёл от компьютера', conn({ _idle: true })],
    ['прежний клиент без отметки', conn({ _idle: undefined })],
    ['соединение закрывается', conn({ readyState: 2 })],
  ]) {
    clients.set(1, new Set([c]));
    assert.strictEqual(hold.atComputer(1), false, why);
  }
  clients.set(1, new Set([conn({ _mobile: true }), conn()]));
  assert.strictEqual(hold.atComputer(1), true);
});
