// Локальный сервер чата и звонков для проб: временная база, выдуманные учётные записи, рабочие данные не трогаются.
// Запуск: node client-flutter-probe/tool/test_server.mjs   (остановка — Ctrl+C)
// Данные и пароли — в client-flutter-probe/.testdata/ (не попадает в git). База переживает перезапуск; чтобы начать заново, удалите папку.
import { spawn, execFileSync } from 'node:child_process';
import https from 'node:https';
import http from 'node:http';
import net from 'node:net';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const dir = join(here, '..', '.testdata');
const port = Number(process.env.PORT) || 3900;
const base = `http://127.0.0.1:${port}`;
mkdirSync(join(dir, 'conf'), { recursive: true });

// Сервер слушает все интерфейсы, поэтому пароли случайные, а не «test»
const secretsFile = join(dir, 'accounts.json');
const pass = () => randomBytes(9).toString('base64url');
const first = !existsSync(secretsFile);
const acc = first ? { server: `127.0.0.1:${port}`, admin: pass(), adminInitial: pass(), users: { anna: pass(), boris: pass() } } : JSON.parse(readFileSync(secretsFile, 'utf8'));
if (first) {
  writeFileSync(secretsFile, JSON.stringify(acc, null, 2) + '\n', { mode: 0o600 });
  writeFileSync(join(dir, 'conf', 'admin.pass'), acc.adminInitial, { mode: 0o600 });
}

const children = [];
function run(cmd, args, env) {
  const p = spawn(cmd, args, { env: { ...process.env, ...env }, stdio: ['ignore', 'inherit', 'inherit'] });
  p.on('exit', code => { console.log(`${cmd} завершился (${code})`); stop(1); });
  children.push(p);
}
function stop(code = 0) {
  for (const p of children) { p.removeAllListeners('exit'); p.kill(); }
  process.exit(code);
}
process.on('SIGINT', () => stop()); process.on('SIGTERM', () => stop());

// Тот же LiveKit по wss:// с самоподписанным сертификатом: так проверяется приём сертификата по отпечатку
const tls = join(dir, 'tls');
if (!existsSync(join(tls, 'cert.pem'))) {
  mkdirSync(tls, { recursive: true });
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '30', '-subj', '/CN=127.0.0.1',
    '-addext', 'subjectAltName=IP:127.0.0.1', '-keyout', join(tls, 'key.pem'), '-out', join(tls, 'cert.pem')], { stdio: 'ignore' });
}
const proxy = https.createServer({ key: readFileSync(join(tls, 'key.pem')), cert: readFileSync(join(tls, 'cert.pem')) }, (req, res) => {
  const up = http.request({ host: '127.0.0.1', port: 7880, method: req.method, path: req.url, headers: req.headers }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
  up.on('error', () => res.destroy());
  req.pipe(up);
});
proxy.on('upgrade', (req, socket, head) => {
  if (process.env.PROXY_LOG) console.log('PROXY upgrade', req.url.split('?')[0]);
  const up = net.connect(7880, '127.0.0.1', () => {
    up.write(`${req.method} ${req.url} HTTP/1.1\r\n` + req.rawHeaders.reduce((a, v, i) => a + v + (i % 2 ? '\r\n' : ': '), '') + '\r\n');
    up.write(head);
    if (process.env.PROXY_LOG) up.once('data', d => console.log('PROXY ответ', String(d).split('\r\n')[0]));
    up.pipe(socket).pipe(up);
  });
  up.on('error', () => socket.destroy()); socket.on('error', () => up.destroy());
});
proxy.on('tlsClientError', () => {});
proxy.listen(7443, '127.0.0.1');

// --dev: ключи devkey/secret, слушает только этот компьютер
run('livekit-server', ['--dev']);
run(process.execPath, [join(root, 'server/src/index.js')], { DB_PATH: join(dir, 'chat.db'), PORT: String(port), ELECTRON_CONF_DIR: join(dir, 'conf') });

async function api(token, method, url, body) {
  const res = await fetch(`${base}/api${url}`, {
    method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await res.json().catch(() => null);
  if (!res.ok) throw new Error(`${method} ${url}: ${res.status} ${json?.error || ''}`);
  return json;
}

const login = password => api(null, 'POST', '/auth/login', { username: 'admin', password }).then(r => r.token);
let admin;
for (let i = 0; !admin; i++) {
  try { admin = await login(first ? acc.adminInitial : acc.admin); }
  catch (e) { if (i > 100) { console.error('Сервер не поднялся:', e.message); stop(1); } await new Promise(r => setTimeout(r, 200)); }
}
if (first) {
  await api(admin, 'POST', '/users/me/password', { old_password: acc.adminInitial, new_password: acc.admin });
  admin = await login(acc.admin);
  for (const [username, password] of Object.entries(acc.users)) await api(admin, 'POST', '/users', { username, password, display_name: username === 'anna' ? 'Анна' : 'Борис' });
}
await api(admin, 'PUT', '/admin/calls', { url: 'ws://127.0.0.1:7880', key: 'devkey', secret: 'secret', enabled: true });
console.log(`\nГотово. Веб-клиент: ${base}/chat — учётные записи в ${secretsFile}`);
