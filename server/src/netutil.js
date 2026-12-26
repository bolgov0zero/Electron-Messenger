'use strict';
// Адрес клиента за reverse-proxy. X-Forwarded-For присылает кто угодно, поэтому верим ему, только когда запрос пришёл
// от прокси: с этой же машины или из внутренней сети. Прокси на внешнем адресе задаётся переменной TRUST_PROXY
// (адреса и подсети через запятую, число узлов или true)
const proxyaddr = require('proxy-addr');

const spec = String(process.env.TRUST_PROXY ?? 'loopback, linklocal, uniquelocal').trim();
const TRUST = /^\d+$/.test(spec) ? Number(spec) : spec === 'true' ? true : spec === 'false' ? false : spec.split(',').map(s => s.trim()).filter(Boolean);
const fn = typeof TRUST === 'number' ? (_, i) => i < TRUST : typeof TRUST === 'boolean' ? () => TRUST : proxyaddr.compile(TRUST);

// Для соединений вне Express (WebSocket): то же правило, что у req.ip
const clientIp = req => { try { return proxyaddr(req, fn) || null; } catch { return req.socket?.remoteAddress || null; } };

module.exports = { TRUST, clientIp };
