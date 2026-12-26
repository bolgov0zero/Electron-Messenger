'use strict';
// Из разметки выполняются только обработчики из списков act-allow.js. Списки должны соответствовать коду клиентов,
// а сам диспетчер — не выполнять ничего постороннего.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { build, ROOT } = require('../../scripts/build-act-allow');

test('списки разрешённых обработчиков соответствуют коду', () => {
  const { out, problems } = build();
  assert.deepEqual(problems, []);
  for (const [file, text] of Object.entries(out)) assert.equal(fs.readFileSync(path.join(ROOT, file), 'utf8'), text, file + ' отстал: node scripts/build-act-allow.js');
});

test('опасные функции не попали ни в один список', () => {
  for (const file of Object.keys(build().out)) {
    const ctx = { window: {} };
    vm.runInNewContext(fs.readFileSync(path.join(ROOT, file), 'utf8'), ctx);
    const all = Object.values(ctx.window.ACT_ALLOW).flat();
    for (const bad of ['api', 'fetch', 'eval', 'Function', 'setTimeout', 'open', 'actName']) assert.ok(!all.includes(bad), `${file}: ${bad}`);
    // без действия человека — только обработчики картинок, подсказок и прокрутки
    for (const ev of ['error']) assert.ok((ctx.window.ACT_ALLOW[ev] || []).every(n => n.startsWith('__h')), file);
  }
});

for (const file of ['client/src/act.js', 'server/src/public/shared/act.js', 'server/src/public/admin/act.js']) {
  test(`${file}: выполняет только перечисленное и только для своего события`, () => {
    const listeners = {}, calls = [];
    const document = { body: { parentElement: null }, addEventListener: (type, fn) => (listeners[type] ||= []).push(fn) };
    const window = { ACT_ALLOW: { click: ['known'], error: ['imgBroken'] }, known: x => calls.push(['known', x]), api: () => calls.push(['api']), imgBroken: () => calls.push(['img']), later: () => calls.push(['later']) };
    const ctx = { window, document, console: { error() {}, warn() {} }, Set, JSON, Object };
    vm.runInNewContext(fs.readFileSync(path.join(ROOT, file), 'utf8'), ctx);
    const fire = (type, attrs) => {
      const el = { nodeType: 1, parentElement: null, hasAttribute: n => n in attrs, getAttribute: n => attrs[n] ?? null };
      (listeners[type] || []).forEach(fn => fn({ target: el, type }));
    };
    fire('error', { 'data-on-error': 'api', 'data-a': '["DELETE","/x"]' });
    fire('click', { 'data-on-click': 'api' });
    fire('error', { 'data-on-error': 'known' });
    fire('click', { 'data-on-click': 'later' });
    assert.deepEqual(calls, []);
    fire('click', { 'data-on-click': 'known', 'data-a': '["ok"]' });
    fire('error', { 'data-on-error': 'imgBroken' });
    window.actName('click', 'later');
    fire('click', { 'data-on-click': 'later' });
    assert.deepEqual(calls, [['known', 'ok'], ['img'], ['later']]);
  });
}
