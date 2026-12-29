'use strict';
// Пометка записи о звонке: новая запись, отдача приложениям, запрет правки и пометка прежних записей по журналу звонков.
const test = require('node:test');
const assert = require('node:assert/strict');
const { startServer, sleep, until } = require('./helpers');
const callNote = require('../src/callnote');

let s, anna, boris, chat, wa, wb;
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
test.before(async () => {
  s = await startServer();
  anna = await s.user('anna'); boris = await s.user('boris');
  chat = ok(await s.api(anna.token, 'POST', '/chats/direct', { user_id: boris.id })).id;
  // LiveKit для начала звонка не нужен: достаточно настроек
  for (const [k, v] of [['calls_url', 'ws://127.0.0.1:1'], ['calls_key', 'k'], ['calls_secret', 'test-livekit-secret-0123456789abcdef'], ['calls_enabled', '1']]) {
    s.db.prepare('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)').run(k, v);
  }
  wa = await s.connect(anna.token); wb = await s.connect(boris.token);
});
test.after(async () => { wa?.close(); wb?.close(); await s?.stop(); });

test('текст и пометка: только известные поля', () => {
  assert.equal(callNote.textOf({ video: true, result: 'ok', duration: 65 }), 'Видеозвонок · 1:05');
  assert.equal(callNote.textOf({ video: false, group: true, result: 'ok', duration: 3600 }), 'Групповой аудиозвонок · 1:00:00');
  assert.equal(callNote.textOf({ result: 'cancelled' }), 'Звонок отменён');
  assert.equal(callNote.clean({ result: 'что-то' }), null);
  assert.deepEqual(callNote.clean({ result: 'ok', video: 1, duration: -5, x: 1 }), { video: true, group: false, result: 'ok', duration: 0 });
  assert.equal(callNote.parse('не json'), null);
});

test('отменённый звонок: сообщение с пометкой, в истории — call, правка не принимается', async () => {
  const id = ok(await s.api(anna.token, 'POST', '/calls/start', { chat_id: chat, video: true })).call_id;
  ok(await s.api(anna.token, 'POST', `/calls/${id}/end`));
  const row = await until(() => s.db.prepare('SELECT * FROM messages WHERE chat_id = ? AND call_info IS NOT NULL', chat).get(chat));
  assert.ok(row, 'записи нет');
  assert.equal(row.text, 'Звонок отменён');
  const note = { video: true, group: false, result: 'cancelled', duration: 0 };
  const seen = ok(await s.api(boris.token, 'GET', `/messages/chat/${chat}`)).messages.find(m => m.id === row.id);
  assert.deepEqual(seen.call, note);
  assert.equal(seen.call_info, undefined);
  wa.send(JSON.stringify({ type: 'edit_message', message_id: row.id, text: 'подменено' }));
  await sleep(300);
  assert.equal(s.db.prepare('SELECT text FROM messages WHERE id = ?').get(row.id).text, 'Звонок отменён');
});

test('прежние записи помечаются по журналу звонков, похожий текст — нет', async () => {
  const t = 1700000000;
  const msg = (text, at, from = anna.id) => s.db.prepare('INSERT INTO messages (chat_id, sender_id, text, sent_at) VALUES (?, ?, ?, ?)').run(chat, from, text, at).lastInsertRowid;
  const call = (at, answered, duration, reason, kind = 'direct') => s.db.prepare('INSERT INTO call_log (caller_id, callee_id, video, started_at, answered, duration, reason, chat_id, kind) VALUES (?, ?, 1, ?, ?, ?, ?, ?, ?)')
    .run(anna.id, boris.id, at, answered, duration, reason, chat, kind);
  call(t, 1, 65, 'ended'); const talked = msg('Видеозвонок · 1:05', t + 80);
  call(t + 500, 0, 0, 'missed'); const missed = msg('Звонок без ответа', t + 545);
  call(t + 900, 1, 40, 'group', 'group'); const grouped = msg('Групповой видеозвонок · 0:40', t + 1000);
  const typed = msg('Видеозвонок · 1:05', t + 5000);            // написано руками, в журнале такого звонка нет
  const other = msg('Звонок без ответа', t + 546, boris.id);    // не от звонившего
  s.db.prepare("DELETE FROM settings WHERE key = 'call_notes_marked'").run();
  const dal = {
    get: async (q, ...a) => s.db.prepare(q).get(...a),
    all: async (q, ...a) => s.db.prepare(q).all(...a),
    run: async (q, ...a) => s.db.prepare(q).run(...a),
  };
  assert.equal(await callNote.markOld(dal), 3);
  const info = id => callNote.parse(s.db.prepare('SELECT call_info FROM messages WHERE id = ?').get(id).call_info);
  assert.deepEqual(info(talked), { video: true, group: false, result: 'ok', duration: 65 });
  assert.equal(info(missed).result, 'missed');
  assert.equal(info(grouped).group, true);
  assert.equal(info(typed), null);
  assert.equal(info(other), null);
  assert.equal(await callNote.markOld(dal), 0, 'второй раз не проходит');
});
