'use strict';
// Доверенные прокси из админки: без них адрес из X-Forwarded-For не принимается, с ними — принимается сразу, без перезапуска.
const test = require('node:test');
const assert = require('node:assert/strict');
const { startServer } = require('./helpers');

let s;
test.before(async () => { s = await startServer(); });
test.after(async () => { await s.stop(); });

const state = async (headers = {}) => {
  const r = await fetch(`${s.base}/api/admin/proxy`, { headers: { Authorization: 'Bearer ' + s.admin, ...headers } });
  return { status: r.status, body: await r.json() };
};
const save = list => s.api(s.admin, 'PUT', '/admin/proxy', { list });

test('прокси на этой же машине доверен сразу, список из админки пуст', async () => {
  const { body } = await state({ 'X-Forwarded-For': '203.0.113.7' });
  assert.equal(body.you.ip, '203.0.113.7');
  assert.equal(body.you.trusted, true);
  assert.deepEqual(body.list, []);
});

test('добавление и удаление прокси записывается в аудит-лог понятной строкой на каждый адрес', async () => {
  let r = await save(['172.20.1.4', '10.1.0.0/16', '172.20.1.4']);
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.deepEqual(r.body.list, ['172.20.1.4', '10.1.0.0/16']);
  assert.equal(s.db.prepare("SELECT value FROM settings WHERE key = 'trusted_proxies'").get().value, '172.20.1.4,10.1.0.0/16');
  r = await save(['10.1.0.0/16']);
  assert.equal(r.status, 200);
  const log = s.db.prepare("SELECT action, target FROM admin_audit_log WHERE action LIKE '%доверенный прокси' ORDER BY id").all();
  assert.deepEqual(log.map(x => [x.action, x.target]), [
    ['Добавлен доверенный прокси', '172.20.1.4'], ['Добавлен доверенный прокси', '10.1.0.0/16'], ['Убран доверенный прокси', '172.20.1.4'],
  ]);
});

test('не адрес и слишком широкая подсеть не принимаются, список остаётся прежним', async () => {
  for (const bad of ['nginx', '0.0.0.0/0', '10.0.0.0/4', '1.2.3.4/33', 'true', 5]) {
    const r = await save([bad]);
    assert.equal(r.status, 400, String(bad));
  }
  assert.deepEqual((await state()).body.list, ['10.1.0.0/16']);
});

test('правило доверия: добавленный адрес вправе называть клиента, остальные — нет', () => {
  const netutil = require('../src/netutil');
  const from = remote => netutil.clientIp({ headers: { 'x-forwarded-for': '198.51.100.9' }, socket: { remoteAddress: remote } });
  assert.equal(from('172.20.1.4'), '172.20.1.4');
  netutil.setTrusted(['172.20.1.4']);
  assert.equal(from('172.20.1.4'), '198.51.100.9');
  assert.equal(from('::ffff:172.20.1.4'), '198.51.100.9');
  assert.equal(from('172.20.1.5'), '172.20.1.5');
  netutil.setTrusted([]);
  assert.equal(from('172.20.1.4'), '172.20.1.4');
});
