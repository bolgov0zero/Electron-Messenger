'use strict';
// Исключённый не возвращается в звонок с прежним токеном. Настоящий LiveKit заменён имитацией его API.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');
process.env.CALL_GUARD_MS = '150';
process.env.CALL_GRACE_MS = '700';
const { startServer, sleep, until } = require('./helpers');

const SECRET = 'test-livekit-secret-0123456789abcdef';
const rooms = new Map();      // комната → Set(участники)
const removed = [];
const join = (room, id) => (rooms.get(room) || rooms.set(room, new Set()).get(room)).add(id);
let livekit, s, alice, bob, carol, group;

test.before(async () => {
  livekit = http.createServer((req, res) => {
    let body = ''; req.on('data', c => { body += c; });
    req.on('end', () => {
      const video = jwt.verify(String(req.headers.authorization).replace('Bearer ', ''), SECRET).video;
      const { room, identity } = JSON.parse(body || '{}');
      const method = req.url.split('/').pop();
      let out = { rooms: [] };
      if (method === 'ListParticipants') { assert.equal(video.roomAdmin, true); out = { participants: [...(rooms.get(room) || [])].map(x => ({ identity: x })) }; }
      if (method === 'RemoveParticipant') { rooms.get(room)?.delete(identity); removed.push(room + ' ' + identity); out = {}; }
      res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify(out));
    });
  });
  await new Promise(r => livekit.listen(0, '127.0.0.1', r));
  s = await startServer();
  alice = await s.user('alice'); bob = await s.user('bob'); carol = await s.user('carol');
  group = (await s.api(alice.token, 'POST', '/chats/group', { name: 'G', member_ids: [bob.id, carol.id] })).body.id;
  for (const [k, v] of [['calls_url', `ws://127.0.0.1:${livekit.address().port}`], ['calls_key', 'k'], ['calls_secret', SECRET], ['calls_enabled', '1']]) {
    s.db.prepare('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)').run(k, v);
  }
});
test.after(async () => { await s.stop(); livekit.close(); });

test('убранный из группы отключается от звонка и не может вернуться; остальных не трогают', async () => {
  const a = await s.api(alice.token, 'POST', '/calls/group/join', { chat_id: group, video: true });
  assert.equal(a.status, 200, JSON.stringify(a.body));
  const b = await s.api(bob.token, 'POST', '/calls/group/join', { chat_id: group, video: true });
  assert.equal(b.status, 200, JSON.stringify(b.body));
  const room = jwt.decode(b.body.token).video.room;
  join(room, 'u' + alice.id); join(room, 'u' + bob.id);
  await sleep(500);
  assert.deepEqual([...rooms.get(room)].sort(), ['u' + alice.id, 'u' + bob.id].sort(), 'законных участников не трогаем');
  await s.api(alice.token, 'DELETE', `/chats/${group}/members/${bob.id}`);
  assert.ok(await until(() => !rooms.get(room).has('u' + bob.id)), 'исключённый отключён');
  join(room, 'u' + bob.id);   // вернулся с прежним токеном
  assert.ok(await until(() => !rooms.get(room).has('u' + bob.id)), 'и снова отключён');
  assert.ok(rooms.get(room).has('u' + alice.id));
});

test('заблокированный отключается от идущего звонка', async () => {
  const c = await s.api(carol.token, 'POST', '/calls/group/join', { chat_id: group, video: true });
  assert.equal(c.status, 200, JSON.stringify(c.body));
  const room = jwt.decode(c.body.token).video.room;
  join(room, 'u' + carol.id);
  await s.api(s.admin, 'POST', `/admin/users/${carol.id}/ban`);
  assert.ok(await until(() => !rooms.get(room).has('u' + carol.id)), removed.join(', '));
});

test('исключённый из звонка по ссылке гость не возвращается, остальные участники на месте', async () => {
  await sleep(100);
  const link = await s.api(s.admin, 'POST', '/calllinks', { title: 't' });
  assert.equal(link.status, 200, JSON.stringify(link.body));
  const host = await s.api(s.admin, 'POST', '/calllinks/join', { token: link.body.token });
  assert.equal(host.status, 200, JSON.stringify(host.body));
  const room = jwt.decode(host.body.token).video.room, hostId = jwt.decode(host.body.token).sub;
  const asked = (await s.api(null, 'POST', '/calllink-guest/join', { token: link.body.token, name: 'Гость Тест' })).body;
  await s.api(s.admin, 'POST', `/calllinks/${link.body.id}/admit`, { guest_id: 'all' });
  const entered = await s.api(null, 'POST', '/calllink-guest/enter', { token: link.body.token, device_key: asked.device_key });
  assert.equal(entered.status, 200, JSON.stringify(entered.body));
  const guest = entered.body.identity;
  join(room, hostId); join(room, guest);
  await sleep(500);
  assert.ok(rooms.get(room).has(guest) && rooms.get(room).has(hostId), 'впущенного не трогаем');
  await s.api(s.admin, 'POST', `/calllinks/${link.body.id}/kick`, { key: guest });
  join(room, guest);
  assert.ok(await until(() => !rooms.get(room).has(guest)), 'отключён и после возврата');
  assert.ok(rooms.get(room).has(hostId));
});

test('обрыв связи не завершает звонок, если тот же клиент успел вернуться', async () => {
  const anna = await s.user('anna'), boris = await s.user('boris');
  const chat = (await s.api(anna.token, 'POST', '/chats/direct', { user_id: boris.id })).body.id;
  const open = (who, inst) => new Promise((resolve, reject) => {
    const ws = new (require('ws'))(`${s.base.replace('http', 'ws')}/ws?token=${who.token}${inst ? '&inst=' + inst : ''}`);
    ws.on('open', () => resolve(ws)); ws.on('error', reject);
  });
  const busy = async () => (await s.api(anna.token, 'GET', '/calls/config')).body.in_call;
  const start = async () => (await s.api(anna.token, 'POST', '/calls/start', { chat_id: chat, video: true })).body.call_id;
  const peer = await open(boris, 'peer');

  let ws = await open(anna, 'run1');
  const id = await start();
  assert.ok(id);
  ws.terminate();
  await sleep(100);
  assert.equal(await busy(), id, 'сразу не завершаем');
  ws = await open(anna, 'run1');
  await sleep(900);
  assert.equal(await busy(), id, 'вернулся тот же клиент: звонок на месте');

  ws.terminate();
  await sleep(100);
  ws = await open(anna, 'run2');   // клиент перезапустили: разговор ему не продолжить
  assert.ok(await until(async () => (await busy()) === null), 'после срока звонок завершён');

  const second = await start();
  assert.ok(second);
  ws.close();
  assert.ok(await until(async () => (await busy()) === null), 'не вернулся — завершён');

  ws = await open(anna);   // старый клиент без метки: как прежде, сразу
  assert.ok(await start());
  ws.close();
  assert.ok(await until(async () => (await busy()) === null, 400), 'без метки — сразу');
  peer.close();
});

test('обрыв связи у того, кому звонят, вызов не сбрасывает: свёрнутый телефон застаёт его, открывшись', async () => {
  const dina = await s.user('dina'), egor = await s.user('egor');
  const chat = (await s.api(dina.token, 'POST', '/chats/direct', { user_id: egor.id })).body.id;
  const open = (who, inst) => new Promise((resolve, reject) => {
    const ws = new (require('ws'))(`${s.base.replace('http', 'ws')}/ws?token=${who.token}&inst=${inst}`);
    ws.on('open', () => resolve(ws)); ws.on('error', reject);
  });
  const current = async () => (await s.api(egor.token, 'GET', '/calls/config')).body.current;
  const caller = await open(dina, 'desk');
  const asleep = await open(egor, 'phone1');
  const started = (await s.api(dina.token, 'POST', '/calls/start', { chat_id: chat, video: true })).body;
  const id = started.call_id;
  assert.ok(id, JSON.stringify(started));
  asleep.terminate();                 // система оборвала соединение уснувшего приложения
  await sleep(900);                   // дольше срока на переподключение
  const again = await open(egor, 'phone2');   // приложение запустилось заново по уведомлению
  const call = await current();
  assert.equal(call?.call_id, id, 'вызов ещё идёт');
  assert.equal(call.incoming, true);
  assert.equal(call.state, 'ringing');
  await s.api(dina.token, 'POST', `/calls/${id}/end`);
  assert.ok(!(await current()), 'звонивший отменил — вызова нет');
  again.close(); caller.close();
});
