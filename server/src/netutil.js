'use strict';
// Адрес клиента за reverse-proxy. X-Forwarded-For присылает кто угодно, поэтому верим ему, только когда запрос пришёл
// от прокси: с этой же машины или из внутренней сети. Прокси на внешнем адресе задаётся переменной TRUST_PROXY
// (адреса и подсети через запятую, число узлов или true)
const proxyaddr = require('proxy-addr');

const spec = String(process.env.TRUST_PROXY ?? 'loopback, linklocal, uniquelocal').trim();
const TRUST = /^\d+$/.test(spec) ? Number(spec) : spec === 'true' ? true : spec === 'false' ? false : spec.split(',').map(s => s.trim()).filter(Boolean);
const fn = typeof TRUST === 'number' ? (_, i) => i < TRUST : typeof TRUST === 'boolean' ? () => TRUST : proxyaddr.compile(TRUST);

// Сервер слушает и IPv4, и IPv6, поэтому адрес IPv4 приходит в виде «::ffff:192.168.1.1» — людям он нужен без приставки
const plain = ip => (ip ? String(ip).replace(/^::ffff:/i, '') : null);
// Для соединений вне Express (WebSocket): то же правило, что у req.ip
const clientIp = req => { try { return plain(proxyaddr(req, fn)); } catch { return plain(req.socket?.remoteAddress); } };

module.exports = { TRUST, clientIp };
