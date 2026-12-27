// Подмена релизов GitHub для проверки обновления: node tool/fake_releases.mjs [порт] [файл установщика]
// Отдаёт один релиз c4.1.0 с тремя «установщиками» и их настоящими SHA-256.
import { createHash, randomBytes } from 'node:crypto';
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';

const port = Number(process.argv[2] || 3911);
const body = process.argv[3] ? readFileSync(process.argv[3]) : randomBytes(8 * 1024 * 1024);
const digest = 'sha256:' + createHash('sha256').update(body).digest('hex');

createServer((req, res) => {
  const base = `http://${req.headers.host}`;
  const release = (tag_name, prerelease) => ({
    tag_name,
    prerelease,
    body: 'Новые звонки и быстрый запуск.\nИсправлены уведомления.',
    published_at: '2026-12-20T10:00:00Z',
    assets: ['exe', 'dmg', 'deb'].map(x => ({ name: `Electron.${x}`, browser_download_url: `${base}/file.${x}`, digest })),
  });
  if (req.url === '/releases/latest' || req.url.startsWith('/releases?')) {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(req.url === '/releases/latest' ? release('c4.1.0', false) : [release('b4.2.0', true), release('c4.1.0', false)]));
  } else if (req.url.startsWith('/file.')) {
    // Отдаём частями, чтобы был виден ход загрузки
    res.setHeader('Content-Length', body.length);
    let at = 0;
    const step = () => {
      if (at >= body.length) return res.end();
      res.write(body.subarray(at, at += body.length >> 5));
      setTimeout(step, Number(process.env.SLOW || 40));
    };
    step();
  } else { res.statusCode = 404; res.end('{"message":"Not Found"}'); }
}).listen(port, '127.0.0.1', () => console.log('релизы на', port));
