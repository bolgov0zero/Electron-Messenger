'use strict';
// Адрес клиента за reverse-proxy. X-Forwarded-For присылает кто угодно, поэтому верим ему, только когда запрос пришёл
// от прокси на этой же машине: иначе любой компьютер из локальной сети выдавал бы себя за другой адрес. Прокси на другой
// машине задаётся переменной TRUST_PROXY (адреса и подсети через запятую, число узлов или true)
const proxyaddr = require('proxy-addr');

const spec = String(process.env.TRUST_PROXY ?? 'loopback').trim();
const TRUST = /^\d+$/.test(spec) ? Number(spec) : spec === 'true' ? true : spec === 'false' ? false : spec.split(',').map(s => s.trim()).filter(Boolean);
const fn = typeof TRUST === 'number' ? (_, i) => i < TRUST : typeof TRUST === 'boolean' ? () => TRUST : proxyaddr.compile(TRUST);

// Сервер слушает и IPv4, и IPv6, поэтому адрес IPv4 приходит в виде «::ffff:192.168.1.1» — людям он нужен без приставки
const plain = ip => (ip ? String(ip).replace(/^::ffff:/i, '') : null);
// Для соединений вне Express (WebSocket): то же правило, что у req.ip
const clientIp = req => { try { return plain(proxyaddr(req, fn)); } catch { return plain(req.socket?.remoteAddress); } };

// Прокси в локальной сети без TRUST_PROXY: все люди видны под его адресом. Подсказываем в журнале один раз
const inner = proxyaddr.compile(['linklocal', 'uniquelocal']);
let hinted = false;
function proxyHint(req) {
  if (hinted || !req.headers['x-forwarded-for']) return;
  const from = req.socket?.remoteAddress;
  if (!from || !inner(from, 0) || fn(from, 0)) return;
  hinted = true;
  console.warn(`[Прокси] запрос с X-Forwarded-For от ${plain(from)} — заголовку не верим. Если это ваш прокси, задайте TRUST_PROXY=${plain(from)}, иначе все люди видны под одним адресом`);
}

module.exports = { TRUST, clientIp, proxyHint };
