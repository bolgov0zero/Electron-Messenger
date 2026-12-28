'use strict';
// Админка: закрытие сеансов, последний администратор, журнал, боты вебхуков, проверка настроек и данных
const test = require('node:test');
const assert = require('node:assert/strict');
const { startServer, sleep, until } = require('./helpers');

let s, alice, bob, eve, group;
const A = () => s.admin;
const listen = async token => {
  const ws = await s.connect(token);
  ws.got = []; ws.gone = false;
  ws.on('message', raw => ws.got.push(JSON.parse(raw)));
  ws.on('close', () => { ws.gone = true; });
  return ws;
};
const audit = async () => (await s.api(A(), 'GET', '/admin/audit-log')).body;

test.before(async () => {
  s = await startServer();
  alice = await s.user('alice'); bob = await s.user('bob'); eve = await s.user('eve');
  group = (await s.api(alice.token, 'POST', '/chats/group', { name: 'G', member_ids: [bob.id, eve.id] })).body.id;
});
test.after(async () => { await s.stop(); });

test('блокировка и «завершить сеансы» рвут и соединение без ключа устройства', async () => {
  for (const [who, path] of [[bob, `/admin/users/${bob.id}/ban`], [eve, `/admin/users/${eve.id}/logout`]]) {
    const ws = await listen(who.token);
    await sleep(200);
    assert.equal((await s.api(A(), 'POST', path)).status, 200);
    assert.ok(await until(() => ws.gone), path);
    assert.ok(ws.got.some(d => d.type === 'force_logout'), 'сначала команда выхода, потом разрыв');
  }
});

test('единственный администратор не может снять права с себя, себя не блокируют', async () => {
  const me = (await s.api(A(), 'GET', '/auth/me')).body;
  const no = await s.api(A(), 'PATCH', `/users/${me.id}`, { is_admin: false });
  assert.equal(no.status, 400);
  assert.match(no.body.error, /единственный администратор/);
  assert.equal((await s.api(A(), 'PATCH', `/users/${me.id}`, { is_manager: false, display_name: me.display_name })).status, 200, 'остальное менять можно');
  assert.equal((await s.api(A(), 'POST', `/admin/users/${me.id}/ban`)).status, 400);
  // со вторым администратором права снимаются
  const second = (await s.api(A(), 'POST', '/users', { username: 'adm2', password: 'test-user-pass', display_name: 'adm2', is_admin: true })).body;
  assert.equal((await s.api(A(), 'PATCH', `/users/${second.id}`, { is_admin: false })).status, 200);
});

test('очистка истории пишется в журнал', async () => {
  const before = (await audit()).length;
  assert.equal((await s.api(A(), 'DELETE', `/chats/admin/${group}/messages`)).status, 200);
  const rows = await audit();
  assert.equal(rows.length, before + 1);
  assert.equal(rows[0].action, 'Очистка истории');
  assert.match(rows[0].target, /«G»/);
  assert.equal((await s.api(A(), 'DELETE', '/chats/admin/99999/messages')).status, 404);
});

test('бот удалённого вебхука уходит из комнаты и тем, сообщения остаются', async () => {
  const room = (await s.api(A(), 'POST', '/admin/rooms', { name: 'R', member_ids: [alice.id] })).body.id;
  const hook = (await s.api(A(), 'POST', '/admin/webhooks', { name: 'Бот', chat_id: room })).body;
  await s.api(A(), 'POST', '/admin/topics', { name: 'тема', room_id: room });
  assert.equal((await fetch(`${s.base}/api/webhooks/${hook.token}?text=привет`)).status, 200);
  assert.equal((await s.api(A(), 'DELETE', `/admin/webhooks/${hook.id}`)).status, 200);
  assert.equal(s.db.prepare('SELECT COUNT(*) c FROM chat_members WHERE user_id = ?').get(hook.user_id).c, 0);
  const page = (await s.api(alice.token, 'GET', `/messages/chat/${room}`)).body;
  assert.equal(page.messages.find(m => m.text === 'привет').sender_name, 'Бот');
});

test('неверные настройки не записываются, отрицательный срок ничего не стирает', async () => {
  const put = body => s.api(A(), 'PUT', '/admin/settings', body);
  for (const bad of [{ upload_file_max_size: 'abc' }, { upload_file_max_size: '0' }, { upload_file_lifetime: '-1' }, { backup_retention_days: '-5' },
    { backup_schedule_time: '25:00' }, { backup_schedule_days: '1,9' }, { upload_file_extensions: 'a b' }, { edit_time_limit: {} }]) {
    assert.equal((await put(bad)).status, 400, JSON.stringify(bad));
  }
  assert.equal((await put({ upload_image_max_size: '20', upload_file_max_size: 'abc' })).status, 400);
  assert.equal((await s.api(A(), 'GET', '/admin/settings')).body.upload_image_max_size, undefined, 'половина запроса не сохраняется');
  assert.equal((await put({ edit_time_limit: 60, upload_file_lifetime: '0', upload_file_extensions: 'pdf,zip', backup_schedule_days: '1,5', backup_schedule_time: '03:00' })).status, 200);
});

test('несуществующий человек — понятный отказ, а не внутренняя ошибка и комната наполовину', async () => {
  const room = (await s.api(A(), 'POST', '/admin/rooms', { name: 'R2' })).body.id;
  assert.equal((await s.api(A(), 'POST', `/admin/chats/${room}/members`, { user_id: 99999 })).status, 404);
  assert.equal((await s.api(A(), 'POST', '/admin/rooms', { name: 'Пусто', member_ids: [99999] })).status, 400);
  assert.ok(!(await s.api(A(), 'GET', '/admin/chats')).body.some(c => c.name === 'Пусто'));
  for (const path of ['logout', 'ban']) assert.equal((await s.api(A(), 'POST', `/admin/users/99999/${path}`)).status, 404, path);
});

test('счётчик файлов: считается, а после удаления из админки обновляется сразу', async () => {
  const form = new FormData(); form.append('file', new Blob([Buffer.alloc(100)], { type: 'application/pdf' }), 'a.pdf');
  s.db.prepare("INSERT OR REPLACE INTO settings (key, value) VALUES ('upload_file_extensions', 'pdf')").run();
  const file = await (await fetch(`${s.base}/api/upload`, { method: 'POST', headers: { Authorization: 'Bearer ' + alice.token }, body: form })).json();
  const stats = async () => (await s.api(A(), 'GET', '/admin/stats')).body;
  const list = (await s.api(A(), 'GET', '/admin/files')).body;
  assert.equal(list.length, 1, JSON.stringify(file));
  await s.api(A(), 'DELETE', `/admin/files/${list[0].filename}`);
  const after = await stats();
  assert.deepEqual([after.filesCount, after.filesBytes], [0, 0]);
});
