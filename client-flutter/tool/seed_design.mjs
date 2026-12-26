// Эталонная переписка для сверки дизайна на локальном тестовом сервере: все виды сообщений с постоянными временами.
//   node tool/test_server.mjs   (в другом окне)
//   node tool/seed_design.mjs
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const acc = JSON.parse(readFileSync(join(root, '.testdata', 'accounts.json'), 'utf8'));
const base = '127.0.0.1:3900';
const api = async (token, method, path, body) => {
  const r = await fetch(`http://${base}/api${path}`, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) }, body: body && JSON.stringify(body) });
  const json = await r.json().catch(() => ({}));
  if (!r.ok && r.status !== 409) throw new Error(`${method} ${path}: ${r.status} ${json.error || ''}`);
  return json;
};
const login = async (u, p) => (await api(null, 'POST', '/auth/login', { username: u, password: p })).token;
const admin = await login('admin', acc.admin);
const pass = 'Design-check-1';
const all = await api(admin, 'GET', '/users');
for (const [u, n] of [['olga', 'Ольга Петрова'], ['pavel', 'Павел']]) {
  if (!all.some(x => x.username === u)) await api(admin, 'POST', '/users', { username: u, password: pass, display_name: n });
}
const token = { anna: await login('anna', acc.users.anna), olga: await login('olga', pass), pavel: await login('pavel', pass) };
const people = await api(token.anna, 'GET', '/users');
const id = u => people.find(p => p.username === u).id;

const socket = async who => {
  const ws = new WebSocket(`ws://${base}/ws?token=${token[who]}`);
  await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = () => fail(new Error('нет соединения')); });
  return ws;
};
const ws = { anna: await socket('anna'), olga: await socket('olga'), pavel: await socket('pavel') };
const pause = () => new Promise(ok => setTimeout(ok, 700));
const say = async (who, chat, text, extra = {}) => {
  const client_id = 'design' + Math.round(performance.now() * 1000);
  const echo = new Promise(ok => ws[who].addEventListener('message', function f(e) {
    const m = JSON.parse(e.data);
    if (m.type === 'message' && m.message.client_id === client_id) { ws[who].removeEventListener('message', f); ok(m.message.id); }
  }));
  ws[who].send(JSON.stringify({ type: 'message', chat_id: chat, text, client_id, ...extra }));
  return echo;
};
const day = (offset, h, m) => { const d = new Date(); d.setDate(d.getDate() + offset); d.setHours(h, m, 0, 0); return Math.floor(d / 1000); };
const times = [];
const at = (msg, when) => times.push([msg, when]);

const direct = (await api(token.anna, 'POST', '/chats/direct', { user_id: id('olga') }));
const d = direct.id ?? direct.chat_id;
at(await say('olga', d, 'Привет! Посмотри отчёт за квартал, пожалуйста'), day(-1, 17, 40));
at(await say('olga', d, 'Там в конце есть **важное**, __курсив__, `код` и ||секрет||'), day(-1, 17, 40));
at(await say('anna', d, 'Посмотрела, спасибо'), day(-1, 17, 45));
at(await say('anna', d, 'Вот ссылка: https://example.com/report'), day(-1, 17, 45));
const long = await say('olga', d, 'Коллеги, напоминаю: в пятницу переносим созвон на половину четвёртого.\nПовестка та же: сроки, нагрузка и что делать с задачами, которые не успеваем закрыть до конца месяца.');
at(long, day(0, 9, 10));
at(await say('olga', d, '👍'), day(0, 9, 12));
at(await say('anna', d, 'Буду, перенесла встречу', { reply_to_id: long }), day(0, 9, 15));
const edited = await say('anna', d, 'Подключусь с дороги');
at(edited, day(0, 9, 16));
const gone = await say('olga', d, 'лишнее сообщение');
at(gone, day(0, 9, 20));
at(await say('anna', d, 'Договорились 🙂'), day(0, 9, 21));
await pause();
ws.anna.send(JSON.stringify({ type: 'edit_message', message_id: edited, text: 'Подключусь из дороги' }));
ws.olga.send(JSON.stringify({ type: 'delete_message', message_id: gone }));
ws.olga.send(JSON.stringify({ type: 'read', chat_id: d }));
ws.anna.send(JSON.stringify({ type: 'read', chat_id: d }));

const group = await api(token.anna, 'POST', '/chats/group', { name: 'Проект «Север»', member_ids: [id('olga')] });
const g = group.id ?? group.chat_id;
at(await say('olga', g, 'Выложила черновик в общий диск'), day(0, 10, 5));
at(await say('olga', g, 'Правки жду до вечера'), day(0, 10, 5));
await api(token.anna, 'POST', `/chats/${g}/members`, { user_id: id('pavel') });
at(await say('pavel', g, 'Всем привет, подключился'), day(0, 11, 0));
at(await say('anna', g, 'Павел, посмотри раздел про сроки'), day(0, 11, 2));
at(await say('pavel', g, 'Смотрю'), day(0, 11, 3));
await pause();
ws.anna.send(JSON.stringify({ type: 'read', chat_id: g }));
await pause();
// Реакции в личном чате и два закреплённых в группе
const react = (who, message_id, reaction) => ws[who].send(JSON.stringify({ type: 'react', message_id, reaction }));
react('anna', long, '👍');
react('olga', long, '👍');
react('olga', long, '🔥');
react('olga', times.find(([m]) => m === edited)[0], '❤️');
const inGroup = times.slice(-5).map(([m]) => m);
ws.anna.send(JSON.stringify({ type: 'pin_message', message_id: inGroup[1] }));
await pause();
ws.anna.send(JSON.stringify({ type: 'pin_message', message_id: inGroup[3] }));
await pause();
for (const s of Object.values(ws)) s.close();

const db = join(root, '.testdata', 'chat.db');
const sql = times.map(([m, t]) => `UPDATE messages SET sent_at = ${t} WHERE id = ${m};`).join('') +
  `UPDATE messages SET sent_at = ${day(0, 10, 30)} WHERE chat_id = ${g} AND id NOT IN (${times.map(x => x[0]).join(',')});` +
  `UPDATE messages SET edited_at = ${day(0, 9, 17)} WHERE id = ${edited};`;
execFileSync('sqlite3', [db, sql]);
console.log(`эталонные чаты: личный ${d}, группа ${g}`);
