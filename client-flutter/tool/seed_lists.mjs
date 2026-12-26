// Данные для сверки списка чатов: комната с темами, комната без тем, закреплённый и «без звука».
// Запуск после seed_design.mjs и seed_features.mjs при работающем test_server.mjs:  node tool/seed_lists.mjs
// Комнаты и темы создаёт администратор тестового сервера; повторный запуск ничего не добавляет.
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const acc = JSON.parse(readFileSync(join(root, '.testdata', 'accounts.json'), 'utf8'));
const seed = readFileSync(join(root, 'tool', 'seed_features.mjs'), 'utf8').match(/const pass = '([^']+)'/)[1];
const base = '127.0.0.1:3900';
const api = async (token, method, path, body) => {
  const r = await fetch(`http://${base}/api${path}`, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) }, body: body && JSON.stringify(body) });
  const json = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${json.error || ''}`);
  return json;
};
const ids = {};
const login = async (u, p) => {
  const r = await api(null, 'POST', '/auth/login', { username: u, password: p });
  ids[u] = r.user.id;
  return r.token;
};
const token = { anna: await login('anna', acc.users.anna), olga: await login('olga', seed), pavel: await login('pavel', seed), admin: await login('admin', acc.admin) };
const mine = await api(token.anna, 'GET', '/chats');
// Право отправлять объявления — чтобы проверить окно объявления
await api(token.admin, 'PATCH', `/admin/users/${ids.anna}/announce`, { allowed: true });

// Две папки с чатами — для полосы слева, меню «В папку» и настроек
if (!(await api(token.anna, 'GET', '/folders')).length) {
  for (const [name, icon, color, chats] of [['Работа', 'briefcase', '#30b46c', ['Разработка', 'Отдел разработки']], ['Семья', 'heart', '#ec5b8f', ['Ольга Петрова']]]) {
    const folder = (await api(token.anna, 'POST', '/folders', { name, icon, color })).id;
    for (const chat of mine) {
      const title = chat.name ?? chat.members?.find(m => m.id !== ids.anna)?.display_name;
      if (chats.includes(title)) await api(token.anna, 'PUT', `/folders/chat/${chat.id}`, { folder_ids: [folder] });
    }
  }
}
if (mine.some(c => c.type === 'room' && c.name === 'Проект')) {
  console.log('комнаты уже есть');
  process.exit(0);
}

const member_ids = [ids.anna, ids.olga, ids.pavel];
const room = (await api(token.admin, 'POST', '/admin/rooms', { name: 'Проект', member_ids })).id;
await api(token.admin, 'POST', '/admin/rooms', { name: 'Бухгалтерия', member_ids });
const topics = {};
for (const name of ['Общее', 'Дизайн', 'Сборка', 'Отпуска']) topics[name] = (await api(token.admin, 'POST', '/admin/topics', { name, room_id: room })).id;

const socket = async who => {
  const ws = new WebSocket(`ws://${base}/ws?token=${token[who]}`);
  await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = () => fail(new Error('нет соединения')); });
  return ws;
};
const ws = { anna: await socket('anna'), olga: await socket('olga'), pavel: await socket('pavel') };
const pause = () => new Promise(ok => setTimeout(ok, 700));
const say = async (who, chat, text) => {
  const client_id = 'list' + Math.round(performance.now() * 1000);
  const echo = new Promise(ok => ws[who].addEventListener('message', function f(e) {
    const m = JSON.parse(e.data);
    if (m.type === 'message' && m.message.client_id === client_id) { ws[who].removeEventListener('message', f); ok(m.message.id); }
  }));
  ws[who].send(JSON.stringify({ type: 'message', chat_id: chat, text, client_id }));
  return echo;
};
// Вчера: в начале ночи сегодняшние часы ещё не наступили
const day = (h, m) => { const d = new Date(); d.setDate(d.getDate() - 1); d.setHours(h, m, 0, 0); return Math.floor(d / 1000); };
const times = [];
const at = (msg, when) => times.push([msg, when]);

at(await say('pavel', topics['Общее'], 'Коллеги, отчёт за квартал в общей папке'), day(9, 30));
at(await say('anna', topics['Общее'], 'Спасибо, посмотрю после обеда'), day(9, 40));
at(await say('olga', topics['Дизайн'], '@Анна новые макеты готовы, глянь, пожалуйста'), day(10, 15));
at(await say('pavel', topics['Сборка'], 'Сборка под три системы прошла'), day(8, 50));
await pause();
for (const s of Object.values(ws)) s.close();

const groups = mine.filter(c => c.type === 'group').map(c => c.name);
const pinned = mine.find(c => c.name === 'Отдел разработки') ?? mine.find(c => c.type === 'group');
if (pinned) await api(token.anna, 'POST', `/chats/${pinned.id}/pin`);
const quiet = mine.find(c => c.type === 'group' && c.id !== pinned?.id && c.name !== 'Разработка');
if (quiet) await api(token.anna, 'POST', `/chats/${quiet.id}/mute`, {});

const sql = times.map(([m, t]) => `UPDATE messages SET sent_at = ${t} WHERE id = ${m};`).join('');
execFileSync('sqlite3', [join(root, '.testdata', 'chat.db'), sql]);
console.log(`комната «Проект»: ${room}, темы: ${Object.values(topics).join(', ')}; групп у Анны: ${groups.length}`);
