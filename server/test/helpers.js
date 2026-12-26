'use strict';
// Настоящий сервер на временной базе для тестов
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');
const WebSocket = require('ws');
const Database = require('better-sqlite3');

async function startServer() {
  const port = 4900 + Math.floor(Math.random() * 1000);
  const base = `http://127.0.0.1:${port}`;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'electron-test-'));
  const dbPath = path.join(dir, 'chat.db');
  fs.mkdirSync(path.join(dir, 'conf'));
  fs.writeFileSync(path.join(dir, 'conf', 'admin.pass'), 'test-admin-pass');
  const proc = spawn(process.execPath, [path.join(__dirname, '..', 'src', 'index.js')], {
    env: { ...process.env, DB_PATH: dbPath, PORT: String(port), ELECTRON_CONF_DIR: path.join(dir, 'conf') }, stdio: 'ignore',
  });

  async function api(token, method, url, body, headers = {}) {
    const res = await fetch(`${base}/api${url}`, {
      method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}), ...headers },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json().catch(() => null) };
  }
  let admin;
  for (let i = 0; ; i++) {
    try { admin = (await api(null, 'POST', '/auth/login', { username: 'admin', password: 'test-admin-pass' })).body?.token; if (admin) break; } catch {}
    if (i > 100) throw new Error('сервер не поднялся');
    await new Promise(r => setTimeout(r, 100));
  }
  await api(admin, 'POST', '/users/me/password', { old_password: 'test-admin-pass', new_password: 'test-admin-pass-2' });
  const db = new Database(dbPath);

  // Учётная запись и её вход
  async function user(name) {
    await api(admin, 'POST', '/users', { username: name, password: 'test-user-pass', display_name: name });
    const r = (await api(null, 'POST', '/auth/login', { username: name, password: 'test-user-pass' })).body;
    return { id: r.user.id, token: r.token, name };
  }
  const connect = token => new Promise((resolve, reject) => {
    const ws = new WebSocket(`${base.replace('http', 'ws')}/ws?token=${token}`);
    ws.on('open', () => resolve(ws));
    ws.on('error', reject);
  });
  async function stop() {
    db.close();
    if (proc.exitCode === null) await new Promise(r => { proc.once('exit', r); proc.kill(); });
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 });
  }
  return { base, port, dir, db, admin, api, user, connect, stop };
}

const sleep = ms => new Promise(r => setTimeout(r, ms));
// Ждём, пока проверка не даст правдивое значение
async function until(fn, ms = 5000) {
  for (const t0 = Date.now(); Date.now() - t0 < ms; await sleep(50)) { const v = await fn(); if (v) return v; }
  return null;
}
module.exports = { startServer, sleep, until };
