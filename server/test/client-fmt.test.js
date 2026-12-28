'use strict';
// Очистка ботовой разметки в браузере (fmt.js веб- и мобильной версий) должна быть не слабее серверной.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

const FILES = ['../src/public/shared/fmt.js'];

function load(file) {
  const ctx = {};
  ctx.globalThis = ctx;
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, file), 'utf8'), ctx);
  return ctx.Fmt;
}

const ATTACKS = [
  '<img src=x data-on-error="api">',
  '<img src=x data-on-error="api"',
  '<div data-on-click="logout">нажми</div>',
  '<a href="javascript:alert(1)">x</a>',
  '<a href="https://ok.example" data-on-click="logout">x</a>',
  '<b data-on-mousemove="logout">x</b>',
  '<<img src=x>img src=x data-on-error=api>',
  '<svg/onload=1><iframe src=//e.x></iframe><style>*{display:none}</style>',
];

for (const file of FILES) {
  test(`${file}: из разметки бота не выживает ничего, кроме белого списка`, () => {
    const Fmt = load(file);
    for (const a of ATTACKS) {
      const out = Fmt.botHtml(a);
      for (const tag of out.match(/<[^>]*>/g) || []) {
        assert.match(tag, /^<\/?(b|i|u|blockquote|br|code|a)>$|^<a href="https?:\/\/[^"<>]*" target="_blank" rel="noopener noreferrer">$/, a + ' → ' + out);
      }
      assert.equal(out.replace(/<[^>]*>/g, '').includes('<'), false, a + ' → ' + out);
    }
    const att = Fmt.safeAttachment({ url: '/files/x"><img>/a', thumb: 'javascript:1', name: 'n', more: [{ url: '/files/../x' }, { url: '/files/ok.png' }] });
    assert.equal(att.url, undefined);
    assert.equal(att.thumb, undefined);
    assert.equal(att.more.length, 1);
    assert.equal(Fmt.botHtml('<b>а</b> <a href="https://e.x/?a=1&amp;b=2">б</a>'), '<b>а</b> <a href="https://e.x/?a=1&amp;b=2" target="_blank" rel="noopener noreferrer">б</a>');
  });
}

test('botText: разметка бота обычным текстом для превью и копирования', () => {
  const { botText } = load(FILES[0]);
  const html = 'Сбой<br>на <b>диске</b><blockquote>df -h &lt; 5%</blockquote><a href="https://ok.example">отчёт</a> <code>a&gt;b</code>';
  assert.equal(botText(html), 'Сбой на диске df -h < 5% отчёт a>b');
  assert.equal(botText(html, true), 'Сбой\nна диске\ndf -h < 5%\nотчёт a>b');
  assert.equal(botText('…t; диск заполнен &lt…'), '… диск заполнен …');   // обрезки снятого поиском куска
});
