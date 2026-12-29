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

test('отказ другого сервера не стирает сообщение: оно остаётся, и его можно отправить снова', async () => {
  const shadow = a.db.prepare("SELECT id FROM users WHERE username = 'bbb:bob'").get().id;
  const chat = ok(await a.api(alice.token, 'POST', '/chats/direct', { user_id: shadow })).id;
  const alicesShadow = b.db.prepare("SELECT id FROM users WHERE username = 'aaa:alice'").get().id;
  ok(await b.api(bob.token, 'POST', '/blocks', { user_id: alicesShadow }));
  const got = [];
  const watch = raw => got.push(JSON.parse(raw));
  wa.on('message', watch);
  say(wa, chat, 'жалко потерять');
  const no = await until(() => got.find(d => d.type === 'send_rejected'), 8000);
  assert.equal(no?.reason, 'blocked');
  const row = rowOf(a, 'жалко потерять');
  assert.equal(no.message_id, row?.id, 'отказ называет сообщение');
  assert.deepEqual([row.deleted, row.undelivered], [0, 'blocked']);
  assert.ok(got.some(d => d.type === 'message_edited' && d.message.id === row.id && d.message.undelivered === 'blocked'));
  const page = ok(await a.api(alice.token, 'GET', `/messages/chat/${chat}`));
  assert.equal(page.messages.find(m => m.id === row.id).undelivered, 'blocked');
  // сняли блокировку — «Повторить» доставляет то же самое сообщение
  ok(await b.api(bob.token, 'DELETE', `/blocks/${alicesShadow}`));
  // пометка записи о звонке уходит вместе с сообщением (повторная отправка читает строку заново)
  a.db.prepare('UPDATE messages SET call_info = ? WHERE id = ?').run(JSON.stringify({ video: true, group: false, result: 'ok', duration: 65, чужое: 1 }), row.id);
  wa.send(JSON.stringify({ type: 'resend_message', message_id: row.id }));
  assert.ok(await until(() => rowOf(b, 'жалко потерять'), 8000), 'повтор не дошёл');
  assert.deepEqual(JSON.parse(rowOf(b, 'жалко потерять').call_info), { video: true, group: false, result: 'ok', duration: 65 });
  assert.equal(rowOf(a, 'жалко потерять').undelivered, null);
  assert.equal(a.db.prepare("SELECT COUNT(*) c FROM messages WHERE text = 'жалко потерять'").get().c, 1, 'без копий');
  wa.off('message', watch);
});

test('кадр больше предела не роняет сервер', async () => {
  const WebSocket = require('ws');
  for (const [path, size] of [['/ws', 300 * 1024], ['/fed', 1100 * 1024]]) {
    const ws = new WebSocket(a.base.replace('http', 'ws') + path);
    ws.on('error', () => {});
    await new Promise(r => ws.on('open', r));
    const closed = new Promise(r => ws.on('close', r));
    ws.send('x'.repeat(size));
    await closed;
    assert.equal((await a.api(a.admin, 'GET', '/admin/stats')).status, 200, path);
  }
});

test('группа из трёх серверов: альбом и голосовое доходят до участника третьего сервера, гость виден с меткой', async () => {
  const c = await startServer();
  try {
    const carol = await c.user('carol');
    ok(await c.api(c.admin, 'PUT', '/admin/federation/identity', { id: 'ccc', name: 'C', url: c.base }));
    const { key } = ok(await a.api(a.admin, 'POST', '/admin/federation/invites'));
    ok(await c.api(c.admin, 'POST', '/admin/federation/connect', { key }));
    assert.ok(await until(async () => (await a.api(a.admin, 'GET', '/admin/federation')).body.peers?.filter(p => p.online).length === 2, 20000), 'третий сервер не связался');
    await sleep(800);
    ok(await a.api(alice.token, 'POST', '/contacts', { username: 'ccc:carol' }));
    const shadow = name => a.db.prepare('SELECT id FROM users WHERE username = ?').get(name).id;
    const g = ok(await a.api(alice.token, 'POST', '/chats/group', { name: 'Три сервера', member_ids: [] })).id;
    const mirrors = {};
    for (const [s, who, name] of [[b, bob, 'bbb:bob'], [c, carol, 'ccc:carol']]) {
      ok(await a.api(alice.token, 'POST', `/chats/${g}/members`, { user_id: shadow(name) }));
      const m = await until(() => s.db.prepare("SELECT id FROM chats WHERE fed_instance = 'aaa' AND name = 'Три сервера'").get(), 10000);
      await s.api(who.token, 'POST', `/chats/${m.id}/invite/accept`);
      assert.ok(await until(() => a.db.prepare('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?').get(g, shadow(name)), 10000), name + ' не вступил');
      mirrors[name] = m.id;
    }
    const upload = async (data, name, type, query = '') => {
      const f = new FormData(); f.append('file', new Blob([data], { type }), name);
      return (await fetch(`${b.base}/api/upload${query}`, { method: 'POST', headers: { Authorization: 'Bearer ' + bob.token }, body: f })).json();
    };
    const png = await require('sharp')({ create: { width: 8, height: 8, channels: 3, background: '#c00' } }).png().toBuffer();
    const one = await upload(png, 'раз.png', 'image/png'), two = await upload(png, 'два.png', 'image/png');
    const voice = await upload(Buffer.concat([Buffer.from([0x1A, 0x45, 0xDF, 0xA3]), Buffer.alloc(2000, 1)]), 'voice.webm', 'audio/webm', '?voice=1&dur=3');
    const send = (text, attachment) => wb.send(JSON.stringify({ type: 'message', chat_id: mirrors['bbb:bob'], text, attachment, client_id: 't-' + Math.random().toString(36).slice(2, 12) }));
    send('альбом', { ...one, more: [two] });
    send('голос', { url: voice.url, mime: voice.mime, size: voice.size, voice: voice.voice });
    const att = text => JSON.parse(rowOf(c, text)?.attachment || 'null');
    assert.ok(await until(() => att('альбом') && att('голос'), 15000), 'не дошли до третьего сервера');
    assert.equal(att('альбом').more?.length, 1, 'второй файл альбома');
    assert.ok(att('альбом').url && att('альбом').more[0].url, 'файлы альбома: ' + JSON.stringify(att('альбом')));
    assert.ok(att('голос').voice && att('голос').url, JSON.stringify(att('голос')));
    // гость по ссылке бывает только у хозяина группы: на других серверах он с меткой
    const link = ok(await a.api(alice.token, 'POST', '/guest/links', { chat_id: g, ttl_sec: 3600 }));
    const guest = ok(await a.api(null, 'POST', '/guest/open', { token: link.token, name: 'Гость Пётр' }));
    const wg = await a.connect(guest.token);
    say(wg, g, 'я гость');
    assert.ok(await until(() => rowOf(c, 'я гость'), 10000), 'сообщение гостя не дошло');
    assert.equal(c.db.prepare('SELECT u.tag FROM messages m JOIN users u ON u.id = m.sender_id WHERE m.text = ?').get('я гость').tag, 'Гость');
    wg.close();
  } finally { await c.stop(); }
});
