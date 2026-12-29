'use strict';
// Аудит-лог и журнал клиента: у каждого действия есть раздел и название, записи прежних версий показываются по тому же правилу.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const { startServer } = require('./helpers');

const SRC = path.join(__dirname, '..', 'src');
const PAGE = fs.readFileSync(path.join(SRC, 'public/admin/journal.js'), 'utf8');
// Страница в песочнице: берём из неё разделы и разбор журнала
const page = vm.runInNewContext(PAGE + ';({ AL_CATS, LG_CATS, lgParse })', { document: { addEventListener() {} } });

// Третий аргумент каждого вызова logAudit — название действия (бывает условием из двух строк)
function actions() {
  const found = [];
  for (const file of fs.readdirSync(SRC, { recursive: true })) {
    if (!file.endsWith('.js') || file.startsWith('public') || file.startsWith('audit')) continue;
    const text = fs.readFileSync(path.join(SRC, file), 'utf8');
    for (const m of text.matchAll(/logAudit\(/g)) {
      const args = [''];
      let depth = 0, quote = '';
      for (let i = m.index + m[0].length; i < text.length; i++) {
        const c = text[i];
        if (quote) { if (c === quote && text[i - 1] !== '\\') quote = ''; }
        else if (`'"\``.includes(c)) quote = c;
        else if ('([{'.includes(c)) depth++;
        else if (')]}'.includes(c)) { if (!depth) break; depth--; }
        else if (c === ',' && !depth) { args.push(''); continue; }
        args[args.length - 1] += c;
      }
      for (const s of (args[2] || '').matchAll(/['`]([А-ЯЁ][^'`]*)['`]/g)) found.push([file, s[1]]);
    }
  }
  return found;
}

test('у каждого действия в коде есть раздел и название', () => {
  const { CATALOG, describe } = require('../src/auditcatalog');
  const all = actions();
  assert.ok(all.length > 90, 'поиск вызовов перестал их находить: ' + all.length);
  const missing = all.filter(([, a]) => !CATALOG[a] && !a.startsWith('Модуль «')).map(([f, a]) => `${f}: ${a}`);
  assert.deepEqual(missing, []);
  for (const action of Object.keys(CATALOG)) {
    const { section, title, level } = describe({ category: 'server', action });
    assert.ok(Object.hasOwn(page.AL_CATS, section), `${action}: раздела «${section}» нет на странице`);
    assert.match(title, /^([А-ЯЁ0-9]|PostgreSQL)/, action);
    assert.ok(['', 'ok', 'risk', 'alarm'].includes(level), action);
  }
});

test('записи раскладываются по разделам, цель пишется с заглавной', () => {
  const { describe } = require('../src/auditcatalog');
  assert.deepEqual(describe({ category: 'server', action: 'Модуль «GIF»', target: 'включён' }),
    { section: 'integrations', title: 'Настройки модуля «GIF» изменены', level: '', target: 'Включён' });
  assert.equal(describe({ category: 'security', action: 'Изменён пользователь', target: 'Анна' }).section, 'access');
  assert.equal(describe({ category: 'moderation', action: 'Изменён пользователь', target: 'Анна' }).section, 'users');
  assert.equal(describe({ category: 'security', action: 'Что-то из давней версии', target: 'call.example.ru' }).section, 'access');
  assert.equal(describe({ category: 'server', action: 'x', target: 'call.example.ru' }).target, 'call.example.ru');
});

test('сервер отдаёт раздел и название, прежние поля не меняются', async () => {
  const s = await startServer();
  try {
    await s.api(s.admin, 'POST', '/admin/rooms', { name: 'Доска' });
    const [row] = (await s.api(s.admin, 'GET', '/admin/audit-log')).body;
    assert.deepEqual([row.action, row.title, row.section, row.level, row.category], ['Создание комнаты', 'Комната создана', 'rooms', 'ok', 'rooms']);
  } finally { await s.stop(); }
});

test('журнал клиента: разделы по новому правилу и записи прежних приложений с заглавной', () => {
  const rows = page.lgParse([
    '29.12, 10:00:00  Запись «Анна» (http://chat.example.ru:3000): ОШИБКА · Соединение: Разорвано (код 1006)',
    '29.12, 10:00:01  Запись «Анна» (chat.example.ru): соединение с сервером chat.example.ru установлено',
    '29.12, 10:00:02  звонок: этап: live',
    '29.12, 10:00:03  Звонок: Микрофон: USB из 1',
    '29.12, 10:00:04  Диск: Ключ профиля перезаписан',
    '29.12, 10:00:05  выполнен вход на сервере chat.example.ru',
    '29.12, 10:00:06  Секретные чаты: Вложение не загрузилось',
    '29.12, 10:00:07  ОШИБКА необработанная ошибка: x',
    '    #0 main',
  ].join('\n'), new Date(2026, 11, 29, 12));
  assert.deepEqual(Array.from(rows, r => r.cat), ['error', 'net', 'call', 'call', 'app', 'login', 'app', 'error']);
  assert.equal(rows[1].text, 'Запись «Анна» (chat.example.ru): Соединение с сервером chat.example.ru установлено');
  assert.equal(rows[2].text, 'Звонок: Этап: live');
  assert.equal(rows[5].text, 'Выполнен вход на сервере chat.example.ru');
  assert.equal(rows[7].text, 'ОШИБКА Необработанная ошибка: x');
  assert.equal(rows[7].stack, '#0 main');
  for (const r of rows) assert.ok(page.LG_CATS[r.cat], r.cat);
});
