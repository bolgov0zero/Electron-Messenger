#!/usr/bin/env node
'use strict';
// Строит списки обработчиков, которые разрешено вызывать из разметки (act-allow.js, см. act.js), из самого кода клиентов.
// Запускать после добавления нового data-on-…: node scripts/build-act-allow.js. Тест server/test/act.test.js падает,
// если списки отстали или в разметке появилось имя, которое скрипт не может прочитать.
//
// Имя в атрибуте пишется буквально (data-on-click="openChat") либо, если вычисляется, через actName:
//   data-on-click="${actName('click', isDeleted ? 'ctxNoop' : 'showCtxMenu')}"
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const CLIENTS = {
  'client/src/act-allow.js': ['client/src'],
  'server/src/public/chat/act-allow.js': ['server/src/public/chat', 'server/src/public/shared', 'server/src/public/g'],
  'server/src/public/m/act-allow.js': ['server/src/public/m', 'server/src/public/shared'],
  'server/src/public/admin/act-allow.js': ['server/src/public/admin', 'server/src/public/shared'],
};
// Не шаблоны клиента: сторонние библиотеки, сам диспетчер и списки
const SKIP = /(^|\/)(vendor|node_modules)\/|(act|act-allow|emoji-data|video-prep)\.js$|\.umd\.js$| \d+\.\w+$/;

const walk = dir => fs.readdirSync(path.join(ROOT, dir), { withFileTypes: true })
  .flatMap(e => (e.isDirectory() ? walk(`${dir}/${e.name}`) : [`${dir}/${e.name}`]))
  .filter(f => /\.(js|html)$/.test(f) && !SKIP.test(f));

function scan(files) {
  const allow = {}, problems = [];
  const add = (ev, name) => (allow[ev] ||= new Set()).add(name);
  for (const file of files) {
    fs.readFileSync(path.join(ROOT, file), 'utf8').split('\n').forEach((line, i) => {
      const at = `${file}:${i + 1}`;
      // Атрибут в разметке
      for (const m of line.matchAll(/data-on-([a-z]+)=(\\?["'])/g)) {
        const rest = line.slice(m.index + m[0].length);
        const plain = /^([A-Za-z_$][\w$]*)\\?["']/.exec(rest);
        if (plain) add(m[1], plain[1]);
        else if (!rest.startsWith(`\${actName('${m[1]}', `)) problems.push(`${at}: имя обработчика ${m[1]} не читается — нужен actName('${m[1]}', …)`);
      }
      // Атрибут, поставленный из кода
      for (const m of line.matchAll(/setAttribute\(\s*'data-on-([a-z]+)'\s*,\s*/g)) {
        if (!line.slice(m.index + m[0].length).startsWith(`actName('${m[1]}', `)) problems.push(`${at}: setAttribute('data-on-${m[1]}') — нужен actName('${m[1]}', …)`);
      }
    });
  }
  return { allow, problems };
}

function render(allow) {
  const body = Object.keys(allow).sort().map(ev => `  ${ev}: ${JSON.stringify([...allow[ev]].sort())},`).join('\n');
  return `// Сгенерировано scripts/build-act-allow.js — не править руками.\n// Что разрешено вызывать из разметки по событиям (см. act.js).\nwindow.ACT_ALLOW = {\n${body}\n};\n`;
}

function build() {
  const out = {}, problems = [];
  for (const [target, dirs] of Object.entries(CLIENTS)) {
    const r = scan(dirs.flatMap(walk));
    out[target] = render(r.allow);
    problems.push(...r.problems);
  }
  return { out, problems: [...new Set(problems)] };
}

if (require.main === module) {
  const { out, problems } = build();
  if (problems.length) { console.error(problems.join('\n')); process.exit(1); }
  for (const [target, text] of Object.entries(out)) { fs.writeFileSync(path.join(ROOT, target), text); console.log('записан', target, text.length, 'байт'); }
}
module.exports = { build, ROOT };
