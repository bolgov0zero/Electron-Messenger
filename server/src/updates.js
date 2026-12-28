'use strict';
// ── РАЗДАЧА ОБНОВЛЕНИЙ ПРИЛОЖЕНИЯ ──
//
// Сервер берёт релизы приложения с GitHub, проверяет подпись и раздаёт своим клиентам. Подписывает релиз
// GitHub при выпуске (scripts/sign-release.mjs): update.json с версией, каналом и суммами файлов и подпись к нему.
// Сервер секретного ключа не знает и подписать ничего не может; открытый ключ — update-key.pub рядом.
// Проверку подписи повторяют приложение и служба Windows: серверу они на слово не верят.
//
// Пока на сервере нет ни одной версии («не управляет обновлениями»), приложения берут их с GitHub сами.
// Раздаётся по одной версии на канал; скачанную, но не раздаваемую, админ ставит на отдельные компьютеры.
//
// Файлы лежат в <папка базы>/updates/<версия>/ и в резервные копии не входят: их всегда можно скачать заново.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { Readable } = require('stream');
const { pipeline } = require('stream/promises');
const dal = require('./dal');

const DB_PATH = process.env.DB_PATH || path.join(__dirname, '..', '..', 'chat_db', 'chat.db');
const DIR = path.join(path.dirname(DB_PATH), 'updates');
const REPO = 'bolgov0zero/Electron-Messenger';
// Подмена GitHub и ключа — для тестов; тому, кто задаёт окружение сервера, и так доступно всё
const API = process.env.UPDATES_GITHUB_API || 'https://api.github.com';
const PUBLIC_KEY = fs.readFileSync(process.env.UPDATES_PUBLIC_KEY || path.join(__dirname, 'update-key.pub'), 'utf8');

const PRODUCT = 'electron-desktop';
const SYSTEMS = ['win32', 'darwin', 'linux'];
const MAX_FILE = 500 * 1024 * 1024;
const MAX_TEXT = 64 * 1024;
const CHECK_EVERY = 6 * 3600_000;

class UpdatesError extends Error {
  constructor(message, status = 400) { super(message); this.status = status; }
}

/* ── версии ── */
const parts = v => String(v || '').split('.').map(x => parseInt(x, 10) || 0);
function compare(a, b) {
  const x = parts(a), y = parts(b);
  for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) - (y[i] || 0);
  return 0;
}
const isVersion = v => /^\d+\.\d+\.\d+$/.test(v || '');

/* ── подпись ── */
function verifySignature(manifest, signature) {
  try {
    return crypto.verify('sha256', manifest, { key: PUBLIC_KEY, dsaEncoding: 'ieee-p1363' }, Buffer.from(String(signature).trim(), 'base64'));
  } catch { return false; }
}

// Разбор подписанного описания релиза. Подпись проверена раньше; здесь — что в нём то, что ждали
function parseManifest(text, version, channel) {
  let m;
  try { m = JSON.parse(text); } catch { throw new UpdatesError('Описание релиза испорчено'); }
  if (m.product !== PRODUCT || m.version !== version || m.channel !== channel) throw new UpdatesError('Описание релиза не от этой версии');
  const files = {};
  for (const system of SYSTEMS) {
    const f = m.files?.[system];
    if (!f) continue;
    if (!/^[A-Za-z0-9._-]+$/.test(f.name || '') || f.name.startsWith('.') || !/^[0-9a-f]{64}$/.test(f.sha256 || '') || !(f.size > 0 && f.size <= MAX_FILE)) {
      throw new UpdatesError('Описание релиза испорчено');
    }
    files[system] = { name: f.name, size: f.size, sha256: f.sha256 };
  }
  if (!Object.keys(files).length) throw new UpdatesError('В релизе нет установщиков');
  return files;
}

/* ── GitHub ── */
async function request(url, { token, signal, timeout = 20_000 } = {}) {
  const headers = { 'User-Agent': 'Electron-Server' };
  if (token) Object.assign(headers, { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github.v3+json' });
  const signals = [AbortSignal.timeout(timeout), ...(signal ? [signal] : [])];
  let res;
  try { res = await fetch(url, { headers, signal: AbortSignal.any(signals) }); }
  catch (e) {
    if (signal?.aborted) throw e;
    throw new UpdatesError('Нет связи с GitHub', 502);
  }
  if (!res.ok) throw new UpdatesError(res.status === 403 || res.status === 429 ? 'GitHub не отвечает: исчерпан лимит запросов' : `GitHub ответил ${res.status}`, 502);
  return res;
}

// Файлы релиза берём только с GitHub (в тестах — с подменного адреса)
function checkAssetUrl(url) {
  const u = new URL(url), api = new URL(API);
  if (api.hostname !== 'api.github.com') { if (u.origin === api.origin) return url; }
  else if (u.protocol === 'https:' && (u.hostname === 'github.com' || u.hostname.endsWith('.githubusercontent.com'))) return url;
  throw new UpdatesError('Недоверенный адрес файла релиза', 502);
}

async function githubReleases() {
  const token = (await dal.get("SELECT value FROM settings WHERE key = 'github_token'"))?.value;
  const res = await request(`${API}/repos/${REPO}/releases?per_page=30`, { token });
  const list = await res.json().catch(() => null);
  if (!Array.isArray(list)) throw new UpdatesError('GitHub вернул неожиданный ответ', 502);
  return list.flatMap(r => {
    const tag = /^([cb])(\d+\.\d+\.\d+)$/.exec(r.tag_name || '');
    if (!tag || r.draft || (tag[1] === 'b') !== !!r.prerelease) return [];
    const assets = Object.fromEntries((r.assets || []).map(a => [a.name, { url: a.browser_download_url, size: a.size }]));
    return [{
      version: tag[2], channel: tag[1] === 'b' ? 'beta' : 'stable', assets,
      notes: String(r.body || '').slice(0, 4000),
      releasedAt: Math.floor(Date.parse(r.published_at) / 1000) || null,
      signed: !!(assets['update.json'] && assets['update.json.sig']),
    }];
  });
}

let checked = { at: 0, releases: [], error: null }, checking = null;
function check() {
  checking ||= githubReleases()
    .then(releases => { checked = { at: Date.now(), releases, error: null }; })
    .catch(e => { checked = { ...checked, error: e.message, errorAt: Date.now() }; })
    .finally(() => { checking = null; });
  return checking;
}

let timer = null;
function startScheduler() {
  const tick = () => check().catch(() => {});
  setTimeout(tick, 30_000).unref();
  timer = setInterval(tick, CHECK_EVERY);
  timer.unref();
}

// Что предложить загрузить: самый новый подписанный релиз, которого здесь ещё нет
function available(loaded) {
  const have = new Set(loaded.map(v => v.version));
  const newest = channel => loaded.filter(v => v.channel === channel).map(v => v.version).sort(compare).pop();
  const stable = newest('stable'), beta = newest('beta');
  const fresh = checked.releases
    .filter(r => !have.has(r.version) && (!stable || compare(r.version, stable) > 0) && (r.channel === 'stable' || !beta || compare(r.version, beta) > 0))
    .sort((a, b) => (a.channel === b.channel ? compare(b.version, a.version) : a.channel === 'stable' ? -1 : 1));
  const ready = fresh.find(r => r.signed);
  // вышел новее, а подписи ещё нет: GitHub подписывает пару минут после выпуска
  const waiting = fresh.find(r => !r.signed && r.channel === 'stable' && (!ready || compare(r.version, ready.version) > 0));
  const view = r => ({
    version: r.version, channel: r.channel, notes: r.notes, releasedAt: r.releasedAt,
    files: Object.entries(r.assets).flatMap(([name, a]) => {
      const system = name.endsWith('.exe') ? 'win32' : name.endsWith('.dmg') ? 'darwin' : name.endsWith('.deb') ? 'linux' : null;
      return system ? [{ system, name, size: a.size }] : [];
    }).sort((a, b) => SYSTEMS.indexOf(a.system) - SYSTEMS.indexOf(b.system)),
  });
  return { ready: ready ? view(ready) : null, waiting: waiting ? waiting.version : null };
}

/* ── загруженные версии ── */
const dirOf = version => path.join(DIR, version);
function filesOf(row) {
  try { return JSON.parse(row.manifest).files || {}; } catch { return {}; }
}
const present = row => Object.values(filesOf(row)).every(f => {
  try { return fs.statSync(path.join(dirOf(row.version), f.name)).size === f.size; } catch { return false; }
});

async function rows() {
  const list = await dal.all('SELECT version, channel, released_at, notes, manifest, signature, added_at, added_by FROM client_versions');
  return list.sort((a, b) => compare(b.version, a.version));
}

const liveKey = channel => `client_live_${channel}`;
async function liveVersions() {
  const out = { stable: null, beta: null };
  for (const channel of ['stable', 'beta']) out[channel] = (await dal.get('SELECT value FROM settings WHERE key = ?', liveKey(channel)))?.value || null;
  return out;
}
async function setSetting(key, value) {
  if (value == null) await dal.run('DELETE FROM settings WHERE key = ?', key);
  else await dal.run('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value', key, value);
}

// Что раздаётся клиенту канала. managed: false — сервер обновлениями не занимается, клиент идёт на GitHub
async function offer(channel) {
  const list = await rows();
  if (!list.length) return { managed: false, row: null };
  const live = await liveVersions();
  const wanted = [live.stable, channel === 'beta' ? live.beta : null].filter(Boolean).sort(compare).pop();
  const row = list.find(r => r.version === wanted);
  return { managed: true, row: row && present(row) ? row : null };
}

// Версия, которую получит клиент этого канала, и список того, что можно поставить вручную
async function catalog() {
  const list = (await rows()).filter(present), live = await liveVersions();
  const has = v => list.some(r => r.version === v);
  return {
    fresh: available(list).ready?.version || null,
    managed: (await rows()).length > 0,
    live: has(live.stable) ? live.stable : null,
    liveBeta: has(live.beta) ? live.beta : null,
    versions: list.map(r => ({ version: r.version, channel: r.channel, systems: Object.keys(filesOf(r)) })),
  };
}

const find = async version => (await rows()).find(r => r.version === version) || null;

const publicRecord = row => ({
  version: row.version, channel: row.channel, notes: row.notes || '', releasedAt: row.released_at,
  manifest: row.manifest, signature: row.signature,
});

function filePath(row, system) {
  const f = filesOf(row)[system];
  if (!f) return null;
  const file = path.join(dirOf(row.version), f.name);
  return fs.existsSync(file) ? { file, ...f } : null;
}

const today = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
function countDownload(version, system) {
  return dal.run('INSERT INTO client_downloads (version, platform, day, n) VALUES (?, ?, ?, 1) ON CONFLICT (version, platform, day) DO UPDATE SET n = client_downloads.n + 1',
    version, system, today()).catch(e => console.warn('[Обновления] счётчик:', e.message));
}

async function diskFree() {
  try { fs.mkdirSync(DIR, { recursive: true }); const s = await fs.promises.statfs(DIR); return s.bavail * s.bsize; } catch { return null; }
}

// Всё для окна «Версии»
async function state() {
  const list = await rows(), live = await liveVersions();
  const counts = await dal.all('SELECT version, platform, day, n FROM client_downloads');
  const downloads = {};
  let total = 0, todayCount = 0;
  for (const c of counts) {
    downloads[c.version] ||= {};
    downloads[c.version][c.platform] = (downloads[c.version][c.platform] || 0) + Number(c.n);
    total += Number(c.n);
    if (c.day === today()) todayCount += Number(c.n);
  }
  const versions = list.map(r => {
    const files = Object.entries(filesOf(r)).map(([system, f]) => ({ system, name: f.name, size: f.size, downloads: downloads[r.version]?.[system] || 0 }))
      .sort((a, b) => SYSTEMS.indexOf(a.system) - SYSTEMS.indexOf(b.system));
    return {
      version: r.version, channel: r.channel, notes: r.notes || '', releasedAt: r.released_at, addedAt: r.added_at, addedBy: r.added_by,
      files, size: files.reduce((n, f) => n + f.size, 0), downloads: files.reduce((n, f) => n + f.downloads, 0),
      live: live[r.channel] === r.version, broken: !present(r),
    };
  });
  return {
    managed: list.length > 0, versions,
    live: versions.find(v => v.live && v.channel === 'stable' && !v.broken)?.version || null,
    liveBeta: versions.find(v => v.live && v.channel === 'beta' && !v.broken)?.version || null,
    downloads: { total, today: todayCount },
    disk: { used: versions.reduce((n, v) => n + (v.broken ? 0 : v.size), 0), free: await diskFree() },
    github: { checkedAt: checked.at || null, error: checked.error, checking: !!checking, ...available(list) },
    job: jobView(),
  };
}

/* ── загрузка версии с GitHub ── */
let job = null;
function jobView() {
  if (!job) return null;
  const { controller, ...rest } = job;
  return rest;
}

async function fetchText(url, signal) {
  const res = await request(checkAssetUrl(url), { signal });
  const data = Buffer.from(await res.arrayBuffer());
  if (data.length > MAX_TEXT) throw new UpdatesError('Описание релиза слишком большое');
  return data;
}

async function download(url, dest, file, signal) {
  const res = await request(checkAssetUrl(url), { signal, timeout: 20 * 60_000 });
  const hash = crypto.createHash('sha256');
  let received = 0;
  await pipeline(Readable.fromWeb(res.body), async function* (source) {
    for await (const chunk of source) {
      received += chunk.length;
      if (received > file.size) throw new UpdatesError('Файл больше заявленного в релизе');
      hash.update(chunk);
      file.received = received;
      yield chunk;
    }
  }, fs.createWriteStream(dest), { signal });
  file.state = 'check';
  if (received !== file.size || hash.digest('hex') !== file.sha256) throw new UpdatesError(`Файл «${file.name}» не совпал с подписанной суммой. Ничего не сохранено.`);
  file.state = 'done';
}

// mine — своя запись о загрузке: после отмены в job может стоять уже следующая, её не трогаем
async function run(mine, release, by, makeLive) {
  const { signal } = mine.controller;
  const finish = next => { if (job === mine) job = next; };
  const tmp = `${dirOf(release.version)}.tmp`;
  try {
    const manifest = await fetchText(release.assets['update.json'].url, signal);
    const signature = (await fetchText(release.assets['update.json.sig'].url, signal)).toString('utf8').trim();
    if (!verifySignature(manifest, signature)) throw new UpdatesError('Подпись релиза не прошла проверку. Ничего не сохранено.');
    const files = parseManifest(manifest.toString('utf8'), release.version, release.channel);
    mine.files = SYSTEMS.filter(s => files[s]).map(system => ({ system, ...files[system], received: 0, state: 'wait' }));
    const need = mine.files.reduce((n, f) => n + f.size, 0), free = await diskFree();
    if (free != null && free < need + 200 * 1024 * 1024) throw new UpdatesError('На диске сервера мало места для этой версии');
    fs.rmSync(tmp, { recursive: true, force: true });
    fs.mkdirSync(tmp, { recursive: true });
    for (const file of mine.files) {
      const asset = release.assets[file.name];
      if (!asset) throw new UpdatesError(`В релизе нет файла «${file.name}»`);
      file.state = 'load';
      await download(asset.url, path.join(tmp, file.name), file, signal);
    }
    fs.rmSync(dirOf(release.version), { recursive: true, force: true });
    fs.renameSync(tmp, dirOf(release.version));
    await dal.run(`INSERT INTO client_versions (version, channel, released_at, notes, manifest, signature, added_at, added_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (version) DO UPDATE SET channel = excluded.channel, released_at = excluded.released_at, notes = excluded.notes, manifest = excluded.manifest, signature = excluded.signature, added_at = excluded.added_at, added_by = excluded.added_by`,
      release.version, release.channel, release.releasedAt, release.notes, manifest.toString('utf8'), signature, Math.floor(Date.now() / 1000), by);
    if (makeLive) await setSetting(liveKey(release.channel), release.version);
    finish({ version: release.version, state: 'done', files: mine.files, live: !!makeLive });
  } catch (e) {
    fs.rmSync(tmp, { recursive: true, force: true });
    if (signal.aborted) finish(null);
    else {
      console.warn('[Обновления] загрузка', release.version, e.message);
      finish({ version: release.version, state: 'error', error: e instanceof UpdatesError ? e.message : 'Загрузка прервалась', files: mine.files });
    }
  }
}

async function load(version, by, makeLive) {
  if (job?.state === 'run') throw new UpdatesError('Уже идёт загрузка', 409);
  const claim = job = { version, state: 'run', files: [], controller: new AbortController() };
  try {
    await check();
    const release = checked.releases.find(r => r.version === version);
    if (!release) throw new UpdatesError(checked.error || 'Такого релиза на GitHub нет', 404);
    if (!release.signed) throw new UpdatesError('У релиза ещё нет подписи: GitHub ставит её через пару минут после выпуска', 409);
    run(claim, release, by, makeLive);   // дальше идёт само: окно можно закрыть
  } catch (e) {
    if (job === claim) job = null;
    throw e;
  }
}
function cancel() {
  if (job?.state === 'run') job.controller.abort();
  else job = null;   // прочитанный итог убирается из окна
}

async function setLive(version, on) {
  const row = await find(version);
  if (!row) throw new UpdatesError('Такой версии нет', 404);
  if (on && !present(row)) throw new UpdatesError('Файлов этой версии на диске нет: удалите её и загрузите снова', 409);
  const live = await liveVersions();
  if (on) await setSetting(liveKey(row.channel), version);
  else if (live[row.channel] === version) await setSetting(liveKey(row.channel), null);
}

async function remove(version) {
  const row = await find(version);
  if (!row) throw new UpdatesError('Такой версии нет', 404);
  await setLive(version, false);
  await dal.run('DELETE FROM client_versions WHERE version = ?', version);
  await dal.run('DELETE FROM client_downloads WHERE version = ?', version);
  if (isVersion(version)) fs.rmSync(dirOf(version), { recursive: true, force: true });
}

// «Удалить старые»: остаются раздаваемые и две последние стабильные
async function clean() {
  const list = await rows(), live = await liveVersions();
  const keep = new Set([live.stable, live.beta, ...list.filter(r => r.channel === 'stable').slice(0, 2).map(r => r.version)]);
  const old = list.filter(r => !keep.has(r.version)).map(r => r.version);
  for (const v of old) await remove(v);
  return old;
}

module.exports = {
  UpdatesError, DIR, REPO, SYSTEMS, compare, isVersion, verifySignature,
  check, startScheduler, offer, catalog, find, publicRecord, filePath, filesOf, countDownload,
  state, load, cancel, setLive, remove, clean,
};
