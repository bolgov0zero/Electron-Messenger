// Борис пишет Анне на локальном тестовом сервере (tool/test_server.mjs): для проверки живых событий.
//   node tool/send_test_message.mjs "текст"
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const accounts = JSON.parse(readFileSync(join(here, '..', '.testdata', 'accounts.json'), 'utf8'));
const base = `127.0.0.1:${process.env.PORT || 3900}`;
const api = async (token, method, path, body) => (await fetch(`http://${base}/api${path}`, {
  method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
  body: body && JSON.stringify(body),
})).json();

const { token } = await api(null, 'POST', '/auth/login', { username: 'boris', password: accounts.users.boris });
const anna = (await api(token, 'GET', '/users')).find(u => u.username === 'anna');
const chat = await api(token, 'POST', '/chats/direct', { user_id: anna.id });
const ws = new WebSocket(`ws://${base}/ws?token=${token}`);
await new Promise((ok, fail) => { ws.onopen = ok; ws.onerror = () => fail(new Error('нет соединения')); });
ws.send(JSON.stringify({ type: 'message', chat_id: chat.id ?? chat.chat_id, text: process.argv[2] || 'проверка связи', client_id: 'tool' + Date.now() }));
await new Promise(ok => setTimeout(ok, 500));
ws.close();
