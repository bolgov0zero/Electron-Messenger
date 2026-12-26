// Один человек выглядит одинаково во всех клиентах: цвет аватарки и инициалы.
// Мобильный клиент и админка берут цвет из shared/avcolor.js, десктоп и веб — из app.js и style.css.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const read = f => fs.readFileSync(path.join(__dirname, f), 'utf8');
const CLIENTS = ['../../client/src', '../src/public/chat'];

function avColor() {
  const g = {};
  vm.runInNewContext(read('../src/public/shared/avcolor.js'), g);
  return g.AvColor;
}
const hex = rgb => '#' + rgb.split(',').map(n => Number(n).toString(16).padStart(2, '0')).join('');

test('номер цвета тега и палитра аватарок совпадают с десктопом и вебом', () => {
  const Av = avColor();
  for (const dir of CLIENTS) {
    const app = read(dir + '/app.js'), css = read(dir + '/style.css');
    const g = {};
    vm.runInNewContext(/const TAG_COLORS = \d+;\nfunction senderNameClass[\s\S]*?\n}/.exec(app)[0] + ';globalThis.f = senderNameClass', g);
    for (const tag of ['Dev', 'HR', 'Дизайн', 'Склад', '  Бухгалтерия ', 'QA 🚀']) {
      const n = Av.tagIndex(tag);
      assert.equal('tag-' + n, g.f(tag), tag);
      const rgb = new RegExp(`--tag-${n}-av:\\s*([\\d,]+);`).exec(css)[1];
      assert.ok(Av.person(1, tag).includes(hex(rgb)), `${dir}: цвет тега ${tag}`);
    }
    // без тега — те же четыре цвета по идентификатору
    ['blue', 'green', 'purple', 'orange'].forEach((name, i) => {
      const c = new RegExp(`\\.av-${name} \\{ background-image: linear-gradient\\(135deg, (#[0-9a-f]{6})`).exec(css)[1];
      assert.ok(Av.person(4 + i, '').includes(c), `${dir}: ${name}`);
    });
  }
});

test('инициалы берут буквы, а не кавычки и скобки, во всех клиентах', () => {
  const sources = [...CLIENTS.map(d => d + '/app.js'), '../src/public/admin/app.js', '../src/public/m/js/core/state.js'];
  for (const file of sources) {
    const src = read(file);
    const body = /(?:function initials\(n\)|initials: function \(n\)) \{ (const s = .*?; return .*?;) \}/.exec(src)[1];
    const initials = vm.runInNewContext(`(function (n) { ${body} })`);
    assert.equal(initials('Проект «Лента»'), 'ПЛ', file);
    assert.equal(initials('Анна  Смирнова'), 'АС', file);
    assert.equal(initials('(тест) 2 этаж'), 'Т2', file);
    assert.equal(initials('🔥'), '🔥', file);
    assert.equal(initials(''), '?', file);
  }
});
