'use strict';
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const { startServer } = require('./helpers');

let s;
before(async () => { s = await startServer(); });
after(() => s.stop());

test('получатели объявления: у комнат виден признак тем, даже у чужих', async () => {
  const add = (name, parent = null) => Number(s.db.prepare("INSERT INTO chats (type, name, parent_id) VALUES ('room', ?, ?)").run(name, parent).lastInsertRowid);
  const withTopics = add('С темами'), plain = add('Без тем');
  add('Тема', withTopics);
  const { status, body } = await s.api(s.admin, 'GET', '/announcements/targets');
  assert.equal(status, 200);
  const flag = id => body.chats.find(c => c.id === id).has_topics;
  assert.deepEqual([flag(withTopics), flag(plain)], [true, false]);
});
