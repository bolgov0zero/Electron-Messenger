'use strict';
// Звонок между серверами и добавление в него человека с третьего сервера. Три настоящих сервера, соединённых каждый с каждым;
// комната живёт на LiveKit сервера A (он заменён имитацией его API), B и C — без своего.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const { startServer, sleep, until } = require('./helpers');

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
let livekit, a, b, c, alice, bob, carol, boris;

// Человек с открытым приложением: всё, что ему присылает сервер, складывается в got
async function online(s, name) {
  const u = await s.user(name), got = [];
  const ws = await s.connect(u.token);
  ws.on('message', raw => got.push(JSON.parse(raw)));
  return { ...u, s, ws, got, next: (match, ms = 8000) => until(() => { const i = got.findIndex(match); return i < 0 ? null : got.splice(i, 1)[0]; }, ms) };
}
// «Теневая» запись человека другого сервера: появляется, когда его добавляют в контакты
async function contact(who, address) {
  const r = await who.s.api(who.token, 'POST', '/contacts', { username: address });
  if (r.body?.code !== 'already') ok(r);
  return who.s.db.prepare('SELECT id FROM users WHERE username = ?').get(address).id;
}
const post = (who, url, body) => who.s.api(who.token, 'POST', '/calls' + url, body);

// alice звонит человеку сервера B, тот отвечает
async function call(to, address) {
  const chat = ok(await a.api(alice.token, 'POST', '/chats/direct', { user_id: await contact(alice, address) })).id;
  const id = ok(await post(alice, '/start', { chat_id: chat, video: true })).call_id;
  assert.ok(await to.next(d => d.type === 'call_incoming' && d.call_id === id), 'вызов не дошёл');
  ok(await post(to, `/${id}/accept`));
  assert.ok(await alice.next(d => d.type === 'call_accepted' && d.call_id === id), 'ответ не дошёл');
  return id;
}
async function hangUp(id, ...people) {
  for (const p of people) await post(p, `/${id}/end`);
  await sleep(600);
  for (const p of [alice, bob, carol, boris]) p.got.length = 0;
}
const inRoom = (who, id, n) => who.next(d => d.type === 'call_conf' && d.call_id === id && d.participants?.length === n);

test.before(async () => {
  livekit = http.createServer((req, res) => { req.resume(); req.on('end', () => { res.setHeader('Content-Type', 'application/json'); res.end('{"rooms":[],"participants":[]}'); }); });
  await new Promise(r => livekit.listen(0, '127.0.0.1', r));
  a = await startServer(); b = await startServer(); c = await startServer();
  for (const [s, id] of [[a, 'aaa'], [b, 'bbb'], [c, 'ccc']]) ok(await s.api(s.admin, 'PUT', '/admin/federation/identity', { id, name: id.toUpperCase(), url: s.base }));
  for (const [from, to] of [[a, b], [a, c], [b, c]]) {
    const { key } = ok(await from.api(from.admin, 'POST', '/admin/federation/invites'));
    ok(await to.api(to.admin, 'POST', '/admin/federation/connect', { key }));
  }
  for (const s of [a, b, c]) assert.ok(await until(async () => (await s.api(s.admin, 'GET', '/admin/federation')).body.peers?.filter(p => p.online).length === 2, 20000), 'серверы не связались');
  const set = (s, o) => { for (const [k, v] of Object.entries(o)) s.db.prepare('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)').run(k, v); };
  set(a, { calls_url: `ws://127.0.0.1:${livekit.address().port}`, calls_key: 'k', calls_secret: 'test-livekit-secret-0123456789abcdef', calls_public: '1', calls_fed_allow: '["bbb","ccc"]', calls_enabled: '1' });
  set(b, { calls_enabled: '1' });
  set(c, { calls_enabled: '1' });
  alice = await online(a, 'alice'); bob = await online(b, 'bob'); boris = await online(b, 'boris'); carol = await online(c, 'carol');
});
test.after(async () => {
  for (const p of [alice, bob, carol, boris]) p?.ws.close();
  await a?.stop(); await b?.stop(); await c?.stop(); livekit.close();
});

test('хозяин комнаты добавляет человека с третьего сервера', async () => {
  const id = await call(bob, 'bbb:bob');
  ok(await post(alice, `/${id}/add`, { user_id: await contact(alice, 'ccc:carol') }));
  const ring = await carol.next(d => d.type === 'call_incoming' && d.call_id === id);
  assert.equal(ring?.from.name, 'alice');
  assert.ok(ok(await post(carol, `/${id}/accept`)).token, 'нет пропуска в комнату');
  assert.ok(await inRoom(alice, id, 3), 'в комнате должно стать трое');
  assert.ok(await inRoom(bob, id, 3), 'второй сервер не узнал о третьем участнике');
  await hangUp(id, carol, bob, alice);
});

test('гость добавляет человека с третьего сервера', async () => {
  const id = await call(bob, 'bbb:bob');
  ok(await post(bob, `/${id}/add`, { user_id: await contact(bob, 'ccc:carol') }));
  const ring = await carol.next(d => d.type === 'call_incoming' && d.call_id === id);
  // о человеке третьего сервера известно только со слов хозяина: имя без чужой учётной записи и без чата
  assert.deepEqual([ring?.from, ring?.chat_id], [{ id: 0, name: 'bob' }, 0]);
  ok(await post(carol, `/${id}/accept`));
  assert.ok(await inRoom(alice, id, 3), 'в комнате должно стать трое');
  assert.ok(await inRoom(bob, id, 3));
  assert.equal(c.db.prepare("SELECT COUNT(*) n FROM users WHERE username IN ('aaa:', 'aaa:bob')").get().n, 0, 'на третьем сервере не должно появиться ложных записей');
  // ушёл добавленный — остальные двое разговаривают дальше
  ok(await post(carol, `/${id}/end`));
  assert.ok(await inRoom(alice, id, 2));
  await hangUp(id, bob, alice);
});

test('гость добавляет человека своего сервера — как и раньше', async () => {
  const id = await call(bob, 'bbb:bob');
  ok(await post(bob, `/${id}/add`, { user_id: boris.id }));
  const ring = await boris.next(d => d.type === 'call_incoming' && d.call_id === id);
  assert.equal(ring?.from.name, 'bob');
  ok(await post(boris, `/${id}/accept`));
  assert.ok(await inRoom(alice, id, 3));
  await hangUp(id, boris, bob, alice);
});

test('блокировка действует и на приглашение с третьего сервера, звонок двоих остаётся', async () => {
  const bobOnC = await contact(carol, 'bbb:bob');
  ok(await c.api(carol.token, 'POST', '/blocks', { user_id: bobOnC }));
  const id = await call(bob, 'bbb:bob');
  const no = await post(bob, `/${id}/add`, { user_id: await contact(bob, 'ccc:carol') });
  assert.equal(no.body.code, 'blocked', JSON.stringify(no.body));
  assert.equal(await carol.next(d => d.type === 'call_incoming', 500), null);
  assert.equal((await alice.s.api(alice.token, 'GET', '/calls/config')).body.in_call, id);
  await hangUp(id, bob, alice);
  ok(await c.api(carol.token, 'DELETE', `/blocks/${bobOnC}`));
});

test('без связи хозяина с третьим сервером добавить нельзя', async () => {
  const id = await call(bob, 'bbb:bob');
  const carolOnB = await contact(bob, 'ccc:carol');
  const peer = a.db.prepare("SELECT id FROM fed_peers WHERE instance_id = 'ccc'").get().id;
  ok(await a.api(a.admin, 'POST', `/admin/federation/peers/${peer}/pause`));
  const no = await post(bob, `/${id}/add`, { user_id: carolOnB });
  assert.equal(no.body.code, 'offline_link', JSON.stringify(no.body));
  await hangUp(id, bob, alice);
});
