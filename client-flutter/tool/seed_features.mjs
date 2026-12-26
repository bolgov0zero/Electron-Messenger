// Вторая эталонная группа «Разработка»: упоминания, блок кода, карточки ссылок, реакции для подсказки.
// Запуск после seed_design.mjs при работающем test_server.mjs:  node tool/seed_features.mjs
// Карточки ссылок задаются готовыми — сервер никуда во внешнюю сеть не ходит.
import { readFileSync, mkdirSync } from 'node:fs';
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
const pass = 'Design-check-1';
const token = { anna: await login('anna', acc.users.anna), olga: await login('olga', pass), pavel: await login('pavel', pass) };
const people = await api(token.anna, 'GET', '/users');
const id = u => people.find(p => p.username === u).id;

// Картинка для карточки ссылки: кладётся туда, где сервер хранит свои превью
const image = '/lp/a1b2c3d4e5f60718293a4b5c6d7e8f90.jpg';
const dir = join(root, '.testdata', 'linkprev');
mkdirSync(dir, { recursive: true });
execFileSync('sips', ['-s', 'format', 'jpeg', '-z', '315', '600', join(root, 'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png'), '--out', join(dir, image.slice(4))], { stdio: 'ignore' });

const socket = async who => {
  const ws = new WebSocket(`ws://${base}/ws?token=${token[who]}`);
  await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = () => fail(new Error('нет соединения')); });
  return ws;
};
const ws = { anna: await socket('anna'), olga: await socket('olga'), pavel: await socket('pavel') };
const pause = () => new Promise(ok => setTimeout(ok, 700));
const say = async (who, chat, text, extra = {}) => {
  const client_id = 'feature' + Math.round(performance.now() * 1000);
  const echo = new Promise(ok => ws[who].addEventListener('message', function f(e) {
    const m = JSON.parse(e.data);
    if (m.type === 'message' && m.message.client_id === client_id) { ws[who].removeEventListener('message', f); ok(m.message.id); }
  }));
  ws[who].send(JSON.stringify({ type: 'message', chat_id: chat, text, client_id, ...extra }));
  return echo;
};
const day = (h, m) => { const d = new Date(); d.setHours(h, m, 0, 0); return Math.floor(d / 1000); };
const times = [];
const at = (msg, when) => { times.push([msg, when]); return msg; };

const group = await api(token.anna, 'POST', '/chats/group', { name: 'Разработка', member_ids: [id('olga'), id('pavel')] });
const g = group.id ?? group.chat_id;
at(await say('olga', g, '@Анна посмотри, пожалуйста, и ты @pavel'), day(12, 0));
at(await say('pavel', g, 'Вот пример:\n```\nfor (const item of queue) {\n  await send(item);\n}\n```'), day(12, 5));
at(await say('olga', g, 'Новая статья https://example.com/article', { link_preview: { url: 'https://example.com/article', title: 'Как мы переписывали клиент и что из этого вышло', site: 'example.com', image } }), day(12, 10));
at(await say('anna', g, 'https://example.org/docs', { link_preview: { url: 'https://example.org/docs', title: 'Документация по обмену сообщениями', site: 'example.org' } }), day(12, 15));
const last = at(await say('olga', g, 'Прочитала, спасибо'), day(12, 20));
await pause();
for (const who of ['anna', 'pavel', 'olga']) ws[who].send(JSON.stringify({ type: 'react', message_id: last, reaction: '👍' }));
await pause();
ws.anna.send(JSON.stringify({ type: 'read', chat_id: g }));
await pause();
for (const s of Object.values(ws)) s.close();

const db = join(root, '.testdata', 'chat.db');
const sql = times.map(([m, t]) => `UPDATE messages SET sent_at = ${t} WHERE id = ${m};`).join('') +
  `UPDATE messages SET sent_at = ${day(11, 55)} WHERE chat_id = ${g} AND id NOT IN (${times.map(x => x[0]).join(',')});`;
execFileSync('sqlite3', [db, sql]);
console.log(`группа «Разработка»: ${g}`);
