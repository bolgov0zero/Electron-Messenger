'use strict';
// Журнал приложения по запросу из админки: кому отдаётся, что отвечает сервер и что в аудит-лог это не пишется.
const test = require('node:test');
const assert = require('node:assert/strict');
const WebSocket = require('ws');
const { startServer, until } = require('./helpers');

let s, mgr, alice;
test.before(async () => {
  s = await startServer();
  alice = await s.user('alice'); mgr = await s.user('mgr');
  s.db.prepare('UPDATE users SET is_manager = 1 WHERE id = ?').run(mgr.id);
});
test.after(() => s.stop());

// Приложение: соединение, сведения о себе и ответ на запрос журнала
async function app(token, info, answer) {
  const ws = new WebSocket(s.base.replace('http', 'ws') + '/ws', { headers: { Authorization: 'Bearer ' + token } });
  ws.on('message', raw => { const m = JSON.parse(raw); if (m.type === 'get_log') answer?.(ws, m.req); });
  await new Promise((res, rej) => { ws.once('message', res); ws.once('error', rej); });
  ws.send(JSON.stringify({ type: 'client_info', clientVersion: '4.7.0', hostname: info.host, osPlatform: 'win32', journal: info.journal }));
  const found = await until(async () => (await s.api(s.admin, 'GET', '/admin/clients')).body.clients.find(c => c.hostname === info.host));
  return { ws, connId: found.connId, journal: found.journal };
}
const audit = () => s.db.prepare('SELECT COUNT(*) AS c FROM admin_audit_log').get().c;

test('журнал отдаётся администратору, в аудит-лог запрос не пишется', async () => {
  const pc = await app(alice.token, { host: 'PC-1', journal: true }, (ws, req) => ws.send(JSON.stringify({ type: 'client_log', req, text: '29.12, 10:00:00  строка' })));
  assert.equal(pc.journal, true);
  const before = audit();
  const r = await s.api(s.admin, 'GET', `/admin/clients/${pc.connId}/log`);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.text, '29.12, 10:00:00  строка');
  assert.equal(audit(), before);
  for (const [token, status] of [[mgr.token, 403], [alice.token, 403], [null, 401]]) {
    assert.equal((await s.api(token, 'GET', `/admin/clients/${pc.connId}/log`)).status, status);
  }
  pc.ws.close();
});

test('чужое соединение не может ответить за спрошенное', async () => {
  let asked;
  const quiet = await app(alice.token, { host: 'PC-2', journal: true }, (ws, req) => { asked = req; });
  const other = await app(mgr.token, { host: 'PC-3', journal: true });
  const reply = s.api(s.admin, 'GET', `/admin/clients/${quiet.connId}/log`);
  await until(() => asked);
  other.ws.send(JSON.stringify({ type: 'client_log', req: asked, text: 'подделка' }));
  setTimeout(() => quiet.ws.send(JSON.stringify({ type: 'client_log', req: asked, text: 'настоящий' })), 200);
  assert.equal((await reply).body.text, 'настоящий');
  quiet.ws.close(); other.ws.close();
});

test('прежнее приложение и отключившееся — понятный отказ', async () => {
  const old = await app(alice.token, { host: 'PC-OLD' });
  assert.equal(old.journal, false);
  assert.equal((await s.api(s.admin, 'GET', `/admin/clients/${old.connId}/log`)).status, 400);
  assert.equal((await s.api(s.admin, 'GET', '/admin/clients/999999/log')).status, 404);
  old.ws.close();
});
