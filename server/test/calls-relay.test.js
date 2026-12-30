'use strict';
// Звонки между серверами общего пространства, не соединёнными напрямую. Цепочка А — Б — В: «aaa» (Б) посередине и хозяин
// пространства, «bbb» (А) и «ccc» (В) видят друг друга только через него. Сервер звонков заменён имитацией его API.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const { startServer, sleep, until } = require('./helpers');

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
let livekit, mid, a, c, ann, bea, vic;

async function join(s, name, space) {
  const u = await s.user(name), got = [];
  ok(await s.api(s.admin, 'PATCH', `/users/${u.id}`, { workspace_ids: [space] }));
  return { ...u, s, got, next: (match, ms = 8000) => until(() => { const i = got.findIndex(match); return i < 0 ? null : got.splice(i, 1)[0]; }, ms) };
}
const listen = async who => { who.ws = await who.s.connect(who.token); who.ws.on('message', raw => who.got.push(JSON.parse(raw))); };
const shadow = (who, address) => until(() => who.s.db.prepare('SELECT id FROM users WHERE username = ?').get(address)?.id, 25000);
const post = (who, url, body) => who.s.api(who.token, 'POST', '/calls' + url, body);
const servers = async s => ok(await s.api(s.admin, 'GET', '/admin/calls/fed')).peers;
const allow = async (s, list) => ok(await s.api(s.admin, 'PUT', '/admin/calls/fed', { allow: list }));
// Свой сервер звонков: настройки пишем в базу, разрешения — через админку
function lk(s) {
  for (const [k, v] of Object.entries({ calls_url: `ws://127.0.0.1:${livekit.address().port}`, calls_key: 'k', calls_secret: 'test-livekit-secret-0123456789abcdef', calls_public: '1', calls_enabled: '1' })) {
    s.db.prepare('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)').run(k, v);
  }
}
async function call(from, to, address) {
  const chat = ok(await from.s.api(from.token, 'POST', '/chats/direct', { user_id: await shadow(from, address) })).id;
  const r = await post(from, '/start', { chat_id: chat, video: true });
  if (r.status !== 200) return r;
  const id = r.body.call_id;
  assert.ok(await to.next(d => d.type === 'call_incoming' && d.call_id === id), 'вызов не дошёл');
  ok(await post(to, `/${id}/accept`));
  assert.ok(await from.next(d => d.type === 'call_accepted' && d.call_id === id), 'ответ не дошёл');
  return r;
}
async function hangUp(id, ...people) {
  for (const p of people) await post(p, `/${id}/end`);
  await sleep(700);
  for (const p of [ann, bea, vic]) p.got.length = 0;
}
const inRoom = (who, id, n) => who.next(d => d.type === 'call_conf' && d.call_id === id && d.participants?.length === n);

test.before(async () => {
  livekit = http.createServer((req, res) => { req.resume(); req.on('end', () => { res.setHeader('Content-Type', 'application/json'); res.end('{"rooms":[],"participants":[]}'); }); });
  await new Promise(r => livekit.listen(0, '127.0.0.1', r));
  mid = await startServer(); a = await startServer(); c = await startServer();
  for (const [s, id, name] of [[mid, 'aaa', 'Центр'], [a, 'bbb', 'Восток'], [c, 'ccc', 'Запад']]) ok(await s.api(s.admin, 'PUT', '/admin/federation/identity', { id, name, url: s.base }));
  for (const s of [a, c]) {
    const { key } = ok(await mid.api(mid.admin, 'POST', '/admin/federation/invites'));
    ok(await s.api(s.admin, 'POST', '/admin/federation/connect', { key }));
  }
  assert.ok(await until(async () => (await mid.api(mid.admin, 'GET', '/admin/federation')).body.peers?.filter(p => p.online).length === 2, 20000), 'серверы не связались');
  await sleep(800);
  const space = ok(await mid.api(mid.admin, 'POST', '/admin/workspaces', { name: 'Общее' })).id;
  ok(await mid.api(mid.admin, 'POST', `/admin/workspaces/${space}/shared`, { on: true }));
  for (const [s, id] of [[a, 'bbb'], [c, 'ccc']]) {
    ok(await mid.api(mid.admin, 'POST', `/admin/workspaces/${space}/servers`, { instance: id }));
    const offer = await until(async () => (await s.api(s.admin, 'GET', '/admin/workspaces/fed/offers')).body?.[0], 10000);
    ok(await s.api(s.admin, 'POST', `/admin/workspaces/fed/offers/${encodeURIComponent(offer.uid)}/accept`, {}));
  }
  const mirror = s => s.db.prepare('SELECT id FROM workspaces WHERE fed_uid IS NOT NULL').get().id;
  bea = await join(mid, 'bea', space); ann = await join(a, 'ann', mirror(a)); vic = await join(c, 'vic', mirror(c));
  // сквозной канал поднимается при очередном обходе
  assert.ok(await until(async () => (await servers(a)).find(p => p.instance_id === 'ccc')?.online, 30000), 'нет сквозного канала');
  for (const p of [ann, bea, vic]) await listen(p);
  lk(a); lk(mid);
  c.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('calls_enabled', '1')").run();   // у В звонки включены, своего сервера звонков нет
});
test.after(async () => { for (const p of [ann, bea, vic]) p?.ws?.close(); await a?.stop(); await mid?.stop(); await c?.stop(); livekit.close(); });

test('сервер через соседа виден в списке и по умолчанию не разрешён', async () => {
  const far = (await servers(a)).find(p => p.instance_id === 'ccc');
  assert.deepEqual([far.name, far.far, far.via, far.allowed], ['Запад', true, 'Центр', false]);
  assert.equal((await servers(a)).find(p => p.instance_id === 'aaa').far, false);
  await allow(a, ['aaa']); await allow(mid, ['bbb', 'ccc']);
  const r = await call(ann, vic, 'ccc:vic');
  assert.equal(r.body.code, 'no_public', 'без отметки звонок не проходит');
});

test('после отметки звонят напрямую, и сосед видит разрешение', async () => {
  await allow(a, ['aaa', 'ccc']);
  assert.equal((await servers(a)).find(p => p.instance_id === 'ccc').allowed, true);
  const seen = ok(await c.api(c.admin, 'GET', '/admin/calls/access')).peers.find(p => p.instance_id === 'bbb');
  assert.deepEqual([seen.allowed, seen.far, seen.via], [true, true, 'Центр']);
  const r = await call(ann, vic, 'ccc:vic');
  assert.equal(r.status, 200, JSON.stringify(r.body));
  await hangUp(r.body.call_id, ann, vic);
});

test('комната на крайнем сервере: добавляют и хозяин, и гость', async () => {
  for (const who of ['host', 'guest']) {
    const id = (await call(ann, bea, 'aaa:bea')).body.call_id;
    const add = who === 'host' ? await post(ann, `/${id}/add`, { user_id: await shadow(ann, 'ccc:vic') }) : await post(bea, `/${id}/add`, { user_id: await shadow(bea, 'ccc:vic') });
    ok(add);
    assert.ok(await vic.next(d => d.type === 'call_incoming' && d.call_id === id), who + ': вызов не дошёл');
    ok(await post(vic, `/${id}/accept`));
    assert.ok(await inRoom(ann, id, 3), who + ': в комнате должно стать трое');
    await hangUp(id, vic, bea, ann);
  }
});
