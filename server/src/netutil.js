'use strict';
// Адрес клиента за reverse-proxy. X-Forwarded-For присылает кто угодно, поэтому верим ему, только когда запрос пришёл
// от доверенного прокси: иначе любой компьютер из локальной сети выдавал бы себя за другой адрес. Прокси на этой же
// машине доверен сразу; прокси на другой машине добавляют в админке («Настройки → Сеть и прокси») или переменной
// TRUST_PROXY (адреса и подсети через запятую, число узлов или true)
const net = require('net');
const proxyaddr = require('proxy-addr');

const env = process.env.TRUST_PROXY === undefined ? null : String(process.env.TRUST_PROXY).trim();
// Число узлов и true/false задают правило целиком: список из админки тогда не действует
const fixed = env !== null && /^(\d+|true|false)$/.test(env);
const list = v => String(v || '').split(',').map(s => s.trim()).filter(Boolean);
const base = env === null ? ['loopback'] : fixed ? [] : list(env);
let added = [];
let rule = build();

function build() {
  if (!fixed) return proxyaddr.compile([...base, ...added]);
  return env === 'true' ? () => true : env === 'false' ? () => false : (_, i) => i < Number(env);
}
// Одна функция на всё время работы: её получают и Express, и соединения вне него, а список меняется без перезапуска
const trust = (addr, i) => !!addr && rule(addr, i);

// Адрес или подсеть из админки. Слишком широкие подсети не принимаются: «доверять всем» значит верить любому адресу
function checkEntry(entry) {
  const [ip, bits, rest] = String(entry || '').trim().split('/');
  const v = net.isIP(ip);
  if (!v || rest !== undefined || ip.includes('%')) return null;
  if (bits === undefined) return ip;
  if (!/^\d{1,3}$/.test(bits) || Number(bits) < 8 || Number(bits) > (v === 4 ? 32 : 128)) return null;
  return `${ip}/${Number(bits)}`;
}
function setTrusted(entries) {
  added = [...new Set((Array.isArray(entries) ? entries : list(entries)).map(checkEntry).filter(Boolean))];
  rule = build();
  for (const from of seen.keys()) if (trust(from, 0)) seen.delete(from);
  return added;
}

// Сервер слушает и IPv4, и IPv6, поэтому адрес IPv4 приходит в виде «::ffff:192.168.1.1» — людям он нужен без приставки
const plain = ip => (ip ? String(ip).replace(/^::ffff:/i, '') : null);
// Для соединений вне Express (WebSocket): то же правило, что у req.ip
const clientIp = req => { try { return plain(proxyaddr(req, trust)); } catch { return plain(req.socket?.remoteAddress); } };

// Прокси в локальной сети, которому пока не доверяют: все люди видны под его адресом. Подсказываем в журнале и в админке
const inner = proxyaddr.compile(['linklocal', 'uniquelocal']);
const seen = new Map();   // адрес → когда видели
function proxyHint(req) {
  if (fixed || !req.headers['x-forwarded-for']) return;
  const from = req.socket?.remoteAddress;
  if (!from || !inner(from, 0) || trust(from, 0)) return;
  const ip = plain(from), first = !seen.has(ip);
  if (first && seen.size >= 5) return;
  seen.set(ip, Date.now());
  if (first) console.warn(`[Прокси] запрос с X-Forwarded-For от ${ip} — заголовку не верим. Если это ваш прокси, добавьте его в админке («Настройки → Сеть и прокси»), иначе все люди видны под одним адресом`);
}

// Что показать администратору: заданное службой, добавленное им и кого ещё стоит добавить
const info = () => ({ fixed: fixed ? env : null, env: env === null ? [] : base, list: added, seen: [...seen.keys()] });

module.exports = { trust, fixed, setTrusted, checkEntry, clientIp, plain, proxyHint, info };
