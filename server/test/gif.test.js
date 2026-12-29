'use strict';
// «GIF через сервер»: пересылка поиска и картинок Klipy. Вместо Klipy — подставной сервер
const test = require('node:test');
const assert = require('node:assert');
const http = require('http');
const { startServer, until } = require('./helpers');

const MEDIA = Buffer.from('0123456789abcdef');
const seen = [];
let klipy, srv;

test.before(async () => {
  klipy = http.createServer((req, res) => {
    let body = '';
    req.on('data', c => { body += c; });
    req.on('end', () => {
      seen.push({ method: req.method, url: req.url, headers: req.headers, body });
      if (req.url.startsWith('/api/')) return res.setHeader('Content-Type', 'application/json').end(JSON.stringify({ data: { data: [], has_next: false } }));
      if (req.url === '/moved.webp') return res.writeHead(302, { Location: 'https://elsewhere.example/x.webp' }).end();
      if (req.url === '/page.webp') return res.setHeader('Content-Type', 'text/html').end('<script></script>');
      if (req.url !== '/a.mp4') return res.writeHead(404).end();
      const m = /^bytes=(\d+)-(\d+)$/.exec(req.headers.range || '');
      const part = m ? MEDIA.subarray(+m[1], +m[2] + 1) : MEDIA;
      res.writeHead(m ? 206 : 200, { 'Content-Type': 'video/mp4', 'Content-Length': part.length, 'Accept-Ranges': 'bytes', 'Set-Cookie': 'klipy=1',
        ...(m ? { 'Content-Range': `bytes ${m[1]}-${m[2]}/${MEDIA.length}` } : {}) });
      res.end(part);
    });
  });
  await new Promise(r => klipy.listen(0, '127.0.0.1', r));
  process.env.KLIPY_TEST_ORIGIN = `http://127.0.0.1:${klipy.address().port}`;
  srv = await startServer();
});
test.after(async () => { await srv.stop(); klipy.close(); });

const config = async token => (await srv.api(token, 'GET', '/gif/config')).body;
const media = (ticket, u, headers) => fetch(`${srv.base}/api/gif/media?t=${encodeURIComponent(ticket)}&u=${encodeURIComponent(u)}`, { headers });
const admin = (method, url, body) => srv.api(srv.admin, method, '/admin/modules' + url, body);
const A = 'https://static.klipy.com/a.mp4';

test('пока переключатель выключен, сервер ничего не пересылает', async () => {
  assert.deepStrictEqual(await config(srv.admin), { via: false, ticket: '' });
  await admin('PUT', '/gif/key', { key: 'test-key-12345' });
  await admin('PUT', '/gif', { enabled: true });
  assert.strictEqual((await srv.api(srv.admin, 'GET', '/gif/klipy/gifs/trending')).status, 409);
  assert.strictEqual(seen.length, 0);
});

test('переключает только администратор', async () => {
  const u = await srv.user('plain');
  assert.strictEqual((await srv.api(u.token, 'PUT', '/admin/modules/gif/via', { enabled: true })).status, 403);
  assert.strictEqual((await admin('PUT', '/gif/via', { enabled: true })).body.viaServer, true);
  assert.strictEqual((await admin('GET', '')).body[0].config.viaServer, true);
  assert.match((await srv.api(u.token, 'GET', '/modules')).body[0].note, /через сервер чата/);
});

test('поиск: ключ подставляет сервер, заголовки приложения уходят, вход и адрес — нет', async () => {
  seen.length = 0;
  const r = await srv.api(srv.admin, 'GET', '/gif/klipy/gifs/search?q=%D0%BA%D0%BE%D1%82&customer_id=c1', null,
    { 'User-Agent': 'Probe/1.0', 'Accept-Language': 'ru', Cookie: 'x=1', Referer: 'https://chat.example/', 'X-Forwarded-For': '10.0.0.7' });
  assert.strictEqual(r.status, 200);
  const q = seen[0];
  assert.strictEqual(q.url, '/api/v1/test-key-12345/gifs/search?q=%D0%BA%D0%BE%D1%82&customer_id=c1');
  assert.strictEqual(q.headers['user-agent'], 'Probe/1.0');
  assert.strictEqual(q.headers['accept-language'], 'ru');
  for (const h of ['authorization', 'cookie', 'referer', 'x-forwarded-for', 'via']) assert.strictEqual(q.headers[h], undefined, h);

  await srv.api(srv.admin, 'POST', '/gif/klipy/gifs/share/slug-1', { customer_id: 'c1', q: 'кот' });
  assert.strictEqual(seen[1].method, 'POST');
  assert.deepStrictEqual(JSON.parse(seen[1].body), { customer_id: 'c1', q: 'кот' });
  assert.strictEqual((await srv.api(null, 'GET', '/gif/klipy/gifs/trending')).status, 401);
  assert.strictEqual((await admin('GET', '/gif/check')).body.status, 'ok');
});

test('картинка: целиком и куском; копия не остаётся чужими заголовками', async () => {
  const { ticket } = await config(srv.admin);
  const all = await media(ticket, A);
  assert.strictEqual(all.status, 200);
  assert.strictEqual(all.headers.get('content-type'), 'video/mp4');
  assert.strictEqual(all.headers.get('set-cookie'), null);
  assert.deepStrictEqual(Buffer.from(await all.arrayBuffer()), MEDIA);

  const part = await media(ticket, A, { Range: 'bytes=2-5' });
  assert.strictEqual(part.status, 206);
  assert.strictEqual(part.headers.get('content-range'), 'bytes 2-5/16');
  assert.strictEqual(await part.text(), '2345');
});

test('чужие адреса, страницы, увод в сторону и чужой пропуск не проходят', async () => {
  const { ticket } = await config(srv.admin);
  seen.length = 0;
  for (const u of ['https://example.com/a.mp4', 'http://static.klipy.com/a.mp4', 'https://klipy.com.evil.example/a.mp4',
    'https://static.klipy.com:8443/a.mp4', 'https://u:p@static.klipy.com/a.mp4', ''])
    assert.strictEqual((await media(ticket, u)).status, 400, u);
  assert.strictEqual(seen.length, 0);
  assert.strictEqual((await media(ticket, 'https://static.klipy.com/page.webp')).status, 502);
  assert.strictEqual((await media(ticket, 'https://static.klipy.com/moved.webp')).status, 502);
  assert.strictEqual((await media(ticket, 'https://static.klipy.com/gone.webp')).status, 404);
  assert.strictEqual((await media('', A)).status, 401);
  assert.strictEqual((await media(srv.admin, A)).status, 401, 'обычный вход — не пропуск');
  assert.strictEqual((await srv.api(ticket, 'GET', '/users')).status, 401, 'пропуск — не вход');
});

test('доступность с сервера: оба адреса, только администратору', async () => {
  const r = await admin('GET', '/gif/reach');
  for (const part of [r.body.api, r.body.media]) assert.deepStrictEqual([part.ok, part.status], [true, 404]);
  const u = await srv.user('plain2');
  assert.strictEqual((await srv.api(u.token, 'GET', '/admin/modules/gif/reach')).status, 403);
});

test('статистика: считаются только пересланные запросы и отданные байты', async () => {
  const stats = async () => (await admin('GET', '')).body[0].config.stats;
  const before = await stats();
  const { ticket } = await config(srv.admin);
  await (await media(ticket, A)).arrayBuffer();
  await media(ticket, 'https://example.com/a.mp4');   // отказано до пересылки — не в счёт
  await admin('GET', '/gif/reach');
  const after = await until(async () => { const x = await stats(); return x.all.requests > before.all.requests && x; });
  assert.strictEqual(after.all.requests, before.all.requests + 1);
  assert.strictEqual(after.all.bytes, before.all.bytes + MEDIA.length);
  assert.deepStrictEqual(after.today, after.all);
  assert.deepStrictEqual(after.month, after.all);
});

test('модуль выключен — присланные GIF открываются, поиск закрыт; переключатель выключен — всё напрямую', async () => {
  const { ticket } = await config(srv.admin);
  await admin('PUT', '/gif', { enabled: false });
  assert.strictEqual((await media(ticket, A)).status, 200);
  assert.strictEqual((await srv.api(srv.admin, 'GET', '/gif/klipy/gifs/trending')).status, 409);
  await admin('PUT', '/gif/via', { enabled: false });
  assert.strictEqual((await media(ticket, A)).status, 404);
  assert.deepStrictEqual(await config(srv.admin), { via: false, ticket: '' });
});
