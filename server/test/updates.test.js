'use strict';
// Раздача обновлений приложения: настоящий сервер, подменный GitHub и релизы, подписанные тем же сценарием, что на GitHub
const test = require('node:test');
const assert = require('node:assert');
const { execFileSync } = require('child_process');
const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { startServer, until } = require('./helpers');

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'electron-updates-'));
const PASS = 'test-key-pass';
const keys = () => crypto.generateKeyPairSync('ec', {
  namedCurve: 'prime256v1', publicKeyEncoding: { type: 'spki', format: 'pem' },
  privateKeyEncoding: { type: 'pkcs8', format: 'pem', cipher: 'aes-256-cbc', passphrase: PASS },
});
const ours = keys(), foreign = keys();
const releases = [], assets = new Map();
let github, githubUrl, srv;

// Релиз на подменном GitHub. key: чем подписать (null — без подписи); broken: файл, который отдать испорченным
function publish(tag, { key = ours.privateKey, broken, notes = 'что нового' } = {}) {
  const version = tag.slice(1), beta = tag[0] === 'b';
  const dir = fs.mkdtempSync(path.join(work, tag + '-'));
  const names = [`Electron-Setup-${version}.exe`, `Electron-${version}.dmg`, `electron_${version}_amd64.deb`];
  for (const n of names) fs.writeFileSync(path.join(dir, n), crypto.randomBytes(3000));
  if (key) {
    execFileSync(process.execPath, [path.join(__dirname, '..', '..', 'scripts', 'sign-release.mjs'), dir, tag, String(beta)],
      { env: { ...process.env, UPDATE_SIGN_KEY: key, UPDATE_SIGN_PASSWORD: PASS }, stdio: 'ignore' });
    names.push('update.json', 'update.json.sig');
  }
  const list = names.map(name => {
    let data = fs.readFileSync(path.join(dir, name));
    if (name === broken) data = Buffer.concat([data.subarray(1), Buffer.from([0])]);
    assets.set(`/dl/${tag}/${name}`, data);
    return { name, size: data.length, browser_download_url: `${githubUrl}/dl/${tag}/${name}` };
  });
  releases.unshift({ tag_name: tag, prerelease: beta, draft: false, body: notes, published_at: '2026-12-29T10:00:00Z', assets: list });
}

test.before(async () => {
  github = http.createServer((req, res) => {
    if (req.url.startsWith('/repos/')) return res.end(JSON.stringify(releases));
    const data = assets.get(req.url);
    if (!data) { res.statusCode = 404; return res.end(); }
    res.setHeader('Content-Length', data.length);
    res.end(data);
  });
  await new Promise(r => github.listen(0, '127.0.0.1', r));
  githubUrl = `http://127.0.0.1:${github.address().port}`;
  const pub = path.join(work, 'key.pub');
  fs.writeFileSync(pub, ours.publicKey);
  process.env.UPDATES_GITHUB_API = githubUrl;
  process.env.UPDATES_PUBLIC_KEY = pub;
  srv = await startServer();
});
test.after(async () => { await srv.stop(); github.close(); fs.rmSync(work, { recursive: true, force: true }); });

const admin = (method, url, body) => srv.api(srv.admin, method, '/admin/client-versions' + url, body);
const settled = () => until(async () => { const s = (await admin('GET', '')).body; return s.job?.state !== 'run' && s; });
async function load(version, live = false) {
  const r = await admin('POST', '/load', { version, live });
  assert.strictEqual(r.status, 200, JSON.stringify(r.body));
  return settled();
}

test('без загруженных версий сервер обновлениями не занимается', async () => {
  const r = await srv.api(srv.admin, 'GET', '/client-update');
  assert.deepStrictEqual(r.body, { managed: false, version: null });
});

test('раздел закрыт для обычного пользователя и для постороннего', async () => {
  const user = await srv.user('plain');
  assert.strictEqual((await srv.api(user.token, 'GET', '/admin/client-versions')).status, 403);
  assert.strictEqual((await srv.api(user.token, 'POST', '/admin/client-versions/load', { version: '4.3.0' })).status, 403);
  assert.strictEqual((await srv.api(null, 'GET', '/client-update')).status, 401);
});

test('релиз без подписи и с чужой подписью не принимается', async () => {
  publish('c4.2.5', { key: null });
  publish('c4.3.0', { key: foreign.privateKey });
  const s = (await admin('POST', '/check')).body;
  assert.strictEqual(s.github.ready.version, '4.3.0');
  const done = await load('4.3.0');
  assert.strictEqual(done.job.state, 'error');
  assert.match(done.job.error, /Подпись/);
  assert.strictEqual(done.versions.length, 0);
  assert.strictEqual((await admin('POST', '/load', { version: '4.2.5' })).status, 409);
  assert.ok(!fs.existsSync(path.join(srv.dir, 'updates', '4.3.0')));
});

test('испорченный файл: ничего не сохраняется', async () => {
  releases.shift();
  publish('c4.3.0', { broken: 'electron_4.3.0_amd64.deb' });
  const done = await load('4.3.0');
  assert.strictEqual(done.job.state, 'error');
  assert.match(done.job.error, /не совпал/);
  assert.strictEqual(done.versions.length, 0);
  assert.deepStrictEqual(fs.readdirSync(path.join(srv.dir, 'updates')), []);
});

test('загрузка, раздача, скачивание и счётчик', async () => {
  releases.shift();
  publish('c4.3.0');
  let s = await load('4.3.0');
  assert.strictEqual(s.job.state, 'done');
  assert.strictEqual(s.versions[0].addedBy, 'admin');
  assert.strictEqual(s.versions[0].live, false);
  // загружена, но не раздаётся
  assert.deepStrictEqual((await srv.api(srv.admin, 'GET', '/client-update')).body, { managed: true, version: null });

  s = (await admin('POST', '/4.3.0/live', { on: true })).body;
  assert.strictEqual(s.live, '4.3.0');
  const offer = (await srv.api(srv.admin, 'GET', '/client-update')).body;
  assert.strictEqual(offer.version, '4.3.0');
  assert.ok(crypto.verify('sha256', Buffer.from(offer.manifest), { key: ours.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(offer.signature, 'base64')));

  const url = `${srv.base}/api/client-update/v/4.3.0/file/win32`;
  assert.strictEqual((await fetch(url)).status, 401);
  const auth = { Authorization: 'Bearer ' + srv.admin };
  const data = Buffer.from(await (await fetch(url, { headers: auth })).arrayBuffer());
  assert.strictEqual(crypto.createHash('sha256').update(data).digest('hex'), JSON.parse(offer.manifest).files.win32.sha256);
  await (await fetch(url, { headers: { ...auth, Range: 'bytes=0-9' } })).arrayBuffer();   // часть файла не считается
  s = await until(async () => { const x = (await admin('GET', '')).body; return x.downloads.total && x; });
  assert.deepStrictEqual(s.downloads, { total: 1, today: 1 });
  assert.strictEqual(s.versions[0].files.find(f => f.system === 'win32').downloads, 1);
});

test('бета — своим каналом, стабильная новее перевешивает', async () => {
  publish('b4.4.0');
  await load('4.4.0', true);
  const get = async channel => (await srv.api(srv.admin, 'GET', `/client-update?channel=${channel}`)).body.version;
  assert.strictEqual(await get('stable'), '4.3.0');
  assert.strictEqual(await get('beta'), '4.4.0');
});

test('на отдельный компьютер ставится загруженная версия новее установленной', async () => {
  publish('c4.5.0');
  await load('4.5.0');
  const ws = await srv.connect(srv.admin), old = await srv.connect(srv.admin), got = [];
  ws.on('message', m => { const e = JSON.parse(m); if (e.type === 'force_update') got.push(e); });
  ws.send(JSON.stringify({ type: 'client_info', clientVersion: '4.3.0', osPlatform: 'win32', updates: 1 }));
  old.send(JSON.stringify({ type: 'client_info', clientVersion: '4.2.5', osPlatform: 'win32' }));
  const clients = await until(async () => {
    const r = (await srv.api(srv.admin, 'GET', '/admin/clients')).body;
    return r.clients.filter(c => c.clientVersion !== '—').length === 2 && r;
  }, 20_000);
  assert.strictEqual(clients.live, '4.3.0');
  const fresh = clients.clients.find(c => c.updates), legacy = clients.clients.find(c => !c.updates);

  const r = (await admin('POST', '/install', { version: '4.5.0', connIds: [fresh.connId, legacy.connId] })).body;
  assert.deepStrictEqual(r.sent, [fresh.connId]);
  assert.strictEqual(r.skipped[0].connId, legacy.connId);
  assert.ok(await until(() => got.length));
  assert.strictEqual(got[0].version, '4.5.0');
  const again = (await admin('POST', '/install', { version: '4.3.0', connIds: [fresh.connId] })).body;
  assert.match(again.skipped[0].reason, /уже стоит/);
  ws.close(); old.close();
});

test('удаление старых и раздаваемой версии', async () => {
  const cleaned = (await admin('POST', '/clean')).body;
  // остаются раздаваемые (4.3.0, бета 4.4.0) и две последние стабильные
  assert.deepStrictEqual(cleaned.removed, []);
  const s = (await admin('DELETE', '/4.3.0')).body;
  assert.strictEqual(s.live, null);
  assert.ok(!s.versions.some(v => v.version === '4.3.0'));
  assert.ok(!fs.existsSync(path.join(srv.dir, 'updates', '4.3.0')));
  assert.strictEqual((await srv.api(srv.admin, 'GET', '/client-update')).body.version, null);
  assert.strictEqual(s.downloads.total, 0);
});
