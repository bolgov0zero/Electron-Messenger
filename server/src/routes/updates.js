'use strict';
// Раздача обновлений приложения (см. updates.js): /api/client-update — для приложений,
// /api/admin/client-versions — окно «Версии» в разделе «Клиенты» (только полный администратор).
const express = require('express');
const updates = require('../updates');
const { authMiddleware, adminMiddleware } = require('../auth');
const { logAudit } = require('../audit');
const { getConnMeta, initUpdateProgress, sendToConn } = require('../ws');

const handle = fn => async (req, res) => {
  try { await fn(req, res); }
  catch (e) {
    if (!(e instanceof updates.UpdatesError)) console.error('[Обновления]', e);
    if (!res.headersSent) res.status(e.status || 500).json({ error: e instanceof updates.UpdatesError ? e.message : 'Ошибка сервера' });
  }
};

/* ── приложению ── */
const client = express.Router();
client.use(authMiddleware);

// Что раздаётся этому каналу
client.get('/', handle(async (req, res) => {
  const { managed, row } = await updates.offer(req.query.channel === 'beta' ? 'beta' : 'stable');
  res.json({ managed, ...(row ? updates.publicRecord(row) : { version: null }) });
}));

// Определённая версия — когда админ ставит её на этот компьютер, не раздавая всем
client.get('/v/:version', handle(async (req, res) => {
  const row = await updates.find(req.params.version);
  if (!row) return res.status(404).json({ error: 'Такой версии нет' });
  res.json({ managed: true, ...updates.publicRecord(row) });
}));

client.get('/v/:version/file/:system', handle(async (req, res) => {
  const row = await updates.find(req.params.version);
  const found = row && updates.filePath(row, req.params.system);
  if (!found) return res.status(404).json({ error: 'Файла нет' });
  res.setHeader('X-Content-Type-Options', 'nosniff');
  // Скачиванием считается файл, отданный целиком: докачка частями счётчик не крутит
  res.download(found.file, found.name, { dotfiles: 'allow' }, err => {
    if (!err && !req.headers.range && req.method === 'GET') updates.countDownload(row.version, req.params.system);
  });
}));

/* ── админу ── */
const admin = express.Router();
admin.use(authMiddleware, adminMiddleware);

const state = async res => res.json(await updates.state());

admin.get('/', handle(async (req, res) => state(res)));
admin.post('/check', handle(async (req, res) => { await updates.check(); await state(res); }));

admin.post('/load', handle(async (req, res) => {
  const version = String(req.body?.version || ''), live = !!req.body?.live;
  if (!updates.isVersion(version)) throw new updates.UpdatesError('Неверная версия');
  await updates.load(version, req.user.username, live);
  logAudit(req, 'server', 'Загрузка версии приложения', live ? `${version}, сразу раздавать` : version);
  await state(res);
}));
admin.post('/load/cancel', handle(async (req, res) => { updates.cancel(); await state(res); }));

admin.post('/clean', handle(async (req, res) => {
  const removed = await updates.clean();
  if (removed.length) logAudit(req, 'server', 'Удаление старых версий приложения', removed.join(', '));
  res.json({ removed, ...(await updates.state()) });
}));

// Поставить загруженную версию на выбранные компьютеры (не обязательно раздаваемую, но не ниже установленной)
admin.post('/install', handle(async (req, res) => {
  const version = String(req.body?.version || '');
  const row = await updates.find(version);
  if (!row) throw new updates.UpdatesError('Такой версии нет', 404);
  const files = updates.filesOf(row), sent = [], skipped = [];
  for (const connId of [].concat(req.body?.connIds || []).map(Number).slice(0, 1000)) {
    const meta = getConnMeta(connId);
    const reason = !meta ? 'не в сети'
      : !meta.updates ? 'приложение пока обновляется только с GitHub'
      : !updates.filePath(row, meta.osPlatform) || !files[meta.osPlatform] ? 'нет файла для этой системы'
      : updates.compare(version, meta.clientVersion) <= 0 ? `уже стоит ${meta.clientVersion}`
      : null;
    if (reason) { skipped.push({ connId, reason }); continue; }
    initUpdateProgress(connId, version);
    sendToConn(connId, { type: 'force_update', version });
    sent.push(connId);
    logAudit(req, 'server', 'Принудительное обновление клиента', `${meta.hostname || `conn #${connId}`} → ${version}`);
  }
  res.json({ sent, skipped });
}));

admin.get('/:version/file/:system', handle(async (req, res) => {
  const row = await updates.find(req.params.version);
  const found = row && updates.filePath(row, req.params.system);
  if (!found) return res.status(404).json({ error: 'Файла нет' });
  res.download(found.file, found.name, { dotfiles: 'allow' });
}));

admin.post('/:version/live', handle(async (req, res) => {
  const on = !!req.body?.on;
  await updates.setLive(req.params.version, on);
  logAudit(req, 'server', on ? 'Раздача версии приложения' : 'Версия приложения снята с раздачи', req.params.version);
  await state(res);
}));
admin.delete('/:version', handle(async (req, res) => {
  await updates.remove(req.params.version);
  logAudit(req, 'server', 'Удаление версии приложения', req.params.version);
  await state(res);
}));

module.exports = { client, admin };
