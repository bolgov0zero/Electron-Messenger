// Данные для сверки вложений: группа «Вложения» с фото, сеткой, видео, файлами и голосовыми.
// Запуск после seed_lists.mjs при работающем test_server.mjs (нужен ffmpeg):  node tool/seed_files.mjs
import { readFileSync, mkdtempSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const acc = JSON.parse(readFileSync(join(root, '.testdata', 'accounts.json'), 'utf8'));
const seed = readFileSync(join(root, 'tool', 'seed_features.mjs'), 'utf8').match(/const pass = '([^']+)'/)[1];
const base = '127.0.0.1:3900';
const api = async (token, method, path, body) => {
  const form = body instanceof FormData;
  const r = await fetch(`http://${base}/api${path}`, { method, headers: { ...(form ? {} : { 'Content-Type': 'application/json' }), ...(token ? { Authorization: 'Bearer ' + token } : {}) }, body: body && (form ? body : JSON.stringify(body)) });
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
const token = { anna: await login('anna', acc.users.anna), olga: await login('olga', seed), pavel: await login('pavel', seed) };
const existing = (await api(token.anna, 'GET', '/chats')).find(c => c.name === 'Вложения');
if (existing && !process.argv.includes('--files')) { console.log('вложения уже есть'); process.exit(0); }

const dir = mkdtempSync(join(tmpdir(), 'seed-files-'));
const ffmpeg = (...args) => execFileSync('ffmpeg', ['-nostdin', '-v', 'error', ...args]);
const picture = (name, size, a, b) => { ffmpeg('-f', 'lavfi', '-i', `gradients=s=${size}:c0=${a}:c1=${b}:d=1:speed=0.00001`, '-frames:v', '1', join(dir, name)); return name; };
const upload = async (who, name, mime, query = '') => {
  const form = new FormData();
  form.append('file', new Blob([readFileSync(join(dir, name))], { type: mime }), name);
  return api(token[who], 'POST', '/upload' + query, form);
};
const photo = async (who, name, size, a, b) => upload(who, picture(name, size, a, b), 'image/jpeg');

const chat = existing ?? (await api(token.anna, 'POST', '/chats/group', { name: 'Вложения', member_ids: [ids.olga, ids.pavel] }));
const chatId = chat.id ?? chat.chat_id;
const ws = {};
for (const who of Object.keys(token)) {
  ws[who] = new WebSocket(`ws://${base}/ws?token=${token[who]}`);
  await new Promise((ok, fail) => { ws[who].onopen = ok; ws[who].onerror = () => fail(new Error('нет соединения')); });
}
const say = async (who, text, attachment) => {
  const client_id = 'files' + Math.round(performance.now() * 1000);
  const echo = new Promise(ok => ws[who].addEventListener('message', function f(e) {
    const m = JSON.parse(e.data);
    if (m.type === 'message' && m.message.client_id === client_id) { ws[who].removeEventListener('message', f); ok(m.message.id); }
  }));
  ws[who].send(JSON.stringify({ type: 'message', chat_id: chatId, text, client_id, attachment }));
  return echo;
};

const onlyFiles = process.argv.includes('--files');
if (!onlyFiles) {
await say('olga', 'Фото с площадки', await photo('olga', 'site.jpg', '1600x1000', '0x2a7fb8', '0xf2c14e'));
await say('olga', '', { ...await photo('olga', 'a.jpg', '1200x900', '0x1f6f54', '0x9ad1b4'), more: [await photo('olga', 'b.jpg', '900x900', '0x7b4ea3', '0xe9a6c8'), await photo('olga', 'c.jpg', '1200x800', '0xb5452f', '0xf0b27a')] });
await say('anna', '', await photo('anna', 'portrait.jpg', '900x1400', '0x273469', '0x7fb7be'));

ffmpeg('-f', 'lavfi', '-i', 'testsrc2=s=1280x720:r=25:d=4', '-f', 'lavfi', '-i', 'sine=f=440:d=4', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', join(dir, 'clip.mp4'));
await say('olga', 'Запись с камеры', await upload('olga', 'clip.mp4', 'video/mp4'));

}
execFileSync('sh', ['-c', `printf '%%PDF-1.4\\n%%test\\n' > "${join(dir, 'Отчёт за квартал.pdf')}"; head -c 1600000 /dev/urandom >> "${join(dir, 'Отчёт за квартал.pdf')}"; head -c 48000 /dev/urandom > "${join(dir, 'Смета.xlsx')}"`]);
// Расширения файлов по умолчанию не разрешены никакие: разрешаем на тестовом сервере
const admin = await login('admin', acc.admin);
await api(admin, 'PUT', '/admin/settings', { upload_file_extensions: 'pdf,xlsx,zip,txt' });
const file = async (who, name) => upload(who, name, 'application/octet-stream');
try {
  await say('anna', 'Документы', { ...await file('anna', 'Отчёт за квартал.pdf'), more: [await file('anna', 'Смета.xlsx')] });
} catch (e) { console.log('файлы не загружены:', e.message); }

for (const [who, name, freq, sec] of onlyFiles ? [] : [['olga', 'v1.webm', 330, 7], ['anna', 'v2.webm', 520, 23]]) {
  ffmpeg('-f', 'lavfi', '-i', `sine=f=${freq}:d=${sec}`, '-af', `volume='0.2+0.8*abs(sin(2.1*t))':eval=frame`, '-c:a', 'libopus', '-b:a', '20k', '-ac', '1', join(dir, name));
  const v = await upload(who, name, 'audio/webm', `?voice=1&dur=${sec}`);
  const wave = Array.from({ length: 48 }, (_, i) => Math.round(4 + 24 * Math.abs(Math.sin(i * 0.37 + freq))));
  await say(who, '', { url: v.url, name: 'voice', size: v.size, mime: v.mime, voice: { dur: v.voice.dur, wave } });
}
await new Promise(ok => setTimeout(ok, 700));
for (const s of Object.values(ws)) s.close();
console.log('вложения добавлены в чат', chatId);
