'use strict';
// Общее пространство на трёх серверах: дальние серверы говорят сквозь хозяина, а принятый ключ хозяин подменить не может.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const { startServer, sleep, until } = require('./helpers');

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const say = (ws, chat_id, text) => ws.send(JSON.stringify({ type: 'message', chat_id, text, client_id: 't-' + Math.random().toString(36).slice(2, 12) }));
let a, b, c;
test.before(async () => { a = await startServer(); b = await startServer(); c = await startServer(); });
test.after(async () => { await a?.stop(); await b?.stop(); await c?.stop(); });

test('пространство на трёх серверах: сквозная переписка и закреплённый ключ', async () => {
  for (const [s, id] of [[a, 'aaa'], [b, 'bbb'], [c, 'ccc']]) ok(await s.api(s.admin, 'PUT', '/admin/federation/identity', { id, name: id.toUpperCase(), url: s.base }));
  for (const s of [b, c]) {
    const { key } = ok(await a.api(a.admin, 'POST', '/admin/federation/invites'));
    ok(await s.api(s.admin, 'POST', '/admin/federation/connect', { key }));
  }
  assert.ok(await until(async () => (await a.api(a.admin, 'GET', '/admin/federation')).body.peers?.filter(p => p.online).length === 2, 20000), 'серверы не связались');
  await sleep(800);

  const ws = ok(await a.api(a.admin, 'POST', '/admin/workspaces', { name: 'Общее' })).id;
  ok(await a.api(a.admin, 'POST', `/admin/workspaces/${ws}/shared`, { on: true }));
  for (const [s, id] of [[b, 'bbb'], [c, 'ccc']]) {
    ok(await a.api(a.admin, 'POST', `/admin/workspaces/${ws}/servers`, { instance: id }));
    const offer = await until(async () => (await s.api(s.admin, 'GET', '/admin/workspaces/fed/offers')).body?.[0], 10000);
    assert.ok(offer, id + ': приглашение не дошло');
    ok(await s.api(s.admin, 'POST', `/admin/workspaces/fed/offers/${encodeURIComponent(offer.uid)}/accept`, {}));
  }
  const join = async (s, name) => {
    const u = await s.user(name);
    const id = s === a ? ws : s.db.prepare('SELECT id FROM workspaces WHERE fed_uid IS NOT NULL').get().id;
    ok(await s.api(s.admin, 'PATCH', `/users/${u.id}`, { workspace_ids: [id] }));
    return u;
  };
  const bob = await join(b, 'bob'), carol = await join(c, 'carol');
  const shadow = await until(() => b.db.prepare("SELECT id FROM users WHERE username = 'ccc:carol'").get(), 20000);
  assert.ok(shadow, 'человек третьего сервера не появился');
  const virtual = () => b.db.prepare("SELECT pub FROM fed_peers WHERE instance_id = 'ccc' AND virt = 1").get();
  assert.ok(await until(virtual, 20000), 'нет сквозной записи');
  const genuine = virtual().pub;

  const wb = await b.connect(bob.token), wc = await c.connect(carol.token);
  const chat = ok(await b.api(bob.token, 'POST', '/chats/direct', { user_id: shadow.id })).id;
  const arrived = text => () => c.db.prepare('SELECT 1 FROM messages WHERE text = ?').get(text);
  await sleep(6000);   // сквозной канал поднимается при очередном обходе
  say(wb, chat, 'сквозь хозяина');
  assert.ok(await until(arrived('сквозь хозяина'), 25000), 'сквозное сообщение не дошло');

  // Хозяин подменяет ключ третьего сервера и рассылает дерево заново
  const fake = crypto.generateKeyPairSync('ed25519').publicKey.export({ type: 'spki', format: 'der' });
  const like = genuine.length === 44 ? fake.subarray(fake.length - 32).toString('base64') : genuine.includes('BEGIN') ? crypto.createPublicKey({ key: fake, type: 'spki', format: 'der' }).export({ type: 'spki', format: 'pem' }) : fake.toString('base64');
  a.db.prepare("UPDATE fed_space_servers SET pub = ? WHERE instance_id = 'ccc'").run(like);
  ok(await a.api(a.admin, 'PATCH', `/admin/workspaces/${ws}`, { name: 'Общее 2' }));
  assert.ok(await until(() => b.db.prepare("SELECT 1 FROM fed_space_servers WHERE instance_id = 'ccc' AND pub = ?").get(like), 15000), 'дерево с другим ключом не дошло');
  await sleep(1000);
  assert.equal(virtual().pub, genuine, 'принятый ключ заменён чужим словом');
  say(wb, chat, 'после подмены');
  assert.ok(await until(arrived('после подмены'), 25000), 'связь по прежнему ключу пропала');
  const node = ok(await b.api(b.admin, 'GET', '/admin/federation/map')).nodes.find(n => n.id === 'ccc');
  assert.deepEqual([node.changed, node.verified], [true, false], 'администратор не видит смену ключа');
  wb.close(); wc.close();
});
