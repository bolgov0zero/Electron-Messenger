'use strict';
/* Песочница связи: схема сети мессенджера и имитация того, что по ней идёт.
   Правила повторяют сервер: клиент сам держит соединение со своим сервером, серверы соединяются туннелем /fed
   (звонить внутрь не нужно тому, кто за NAT), звук и видео идут через LiveKit мимо сервера чата. */

const $ = s => document.querySelector(s);
const NS = 'http://www.w3.org/2000/svg';
const el = (tag, cls, html) => { const e = document.createElement(tag); if (cls) e.className = cls; if (html !== undefined) e.innerHTML = html; return e; };
const sv = (tag, attrs = {}, parent) => { const e = document.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); if (parent) parent.appendChild(e); return e; };
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));

const ICON = {
  server: '<rect x="4" y="3" width="16" height="7" rx="2"/><rect x="4" y="14" width="16" height="7" rx="2"/><path d="M8 6.5h.01M8 17.5h.01M12 6.5h4M12 17.5h4M12 10v4"/>',
  lk: '<rect x="2.5" y="6" width="13" height="12" rx="3"/><path d="M15.5 10.5 21.5 7v10l-6-3.5"/>',
  desktop: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8.5 20h7M12 16v4"/>',
  web: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.2 3 14.8 0 18M12 3c-3 3.2-3 14.8 0 18"/>',
  phone: '<rect x="7" y="2.5" width="10" height="19" rx="3"/><path d="M10.5 18.5h3"/>',
  msg: '<path d="M21 12a8 8 0 0 1-8 8H4l2.3-2.9A8 8 0 1 1 21 12Z"/><path d="M8.5 10.5h8M8.5 14h5"/>',
  file: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8Z"/><path d="M14 3v5h5"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  video: '<rect x="2.5" y="6" width="13" height="12" rx="3"/><path d="M15.5 10.5 21.5 7v10l-6-3.5"/>',
  users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0M16 4.8a3.5 3.5 0 0 1 0 6.4M18 14.4A6.5 6.5 0 0 1 21.5 20"/>',
  hangup: '<path d="M3 14c5-5 13-5 18 0l-2.2 2.6-3.6-1.6v-2.6a12 12 0 0 0-6.4 0V15l-3.6 1.6Z"/>',
  power: '<path d="M12 3v9"/><path d="M6.6 7.4a8 8 0 1 0 10.8 0"/>',
  link: '<path d="M10 14a4.5 4.5 0 0 0 6.4 0l3-3a4.5 4.5 0 0 0-6.4-6.4l-1.2 1.2"/><path d="M14 10a4.5 4.5 0 0 0-6.4 0l-3 3A4.5 4.5 0 0 0 11 19.4l1.2-1.2"/>',
  shield: '<path d="M12 3 4.5 6v5.5c0 4.6 3.2 8 7.5 9.5 4.3-1.5 7.5-4.9 7.5-9.5V6Z"/><path d="m9 12 2.2 2.2L15.5 10"/>',
  office: '<path d="M4 21V5a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v16M16 9h2a2 2 0 0 1 2 2v10M2.5 21h19M8 7h4M8 11h4M8 15h4"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6.5 7l1 13h9l1-13M10 11v5M14 11v5"/>',
  check: '<path d="m4 12.5 5 5L20 6.5"/>',
  chev: '<path d="m9 6 6 6-6 6"/>',
  back: '<path d="m15 6-6 6 6 6"/>',
};
const svgIcon = n => `<svg viewBox="0 0 24 24" aria-hidden="true">${ICON[n]}</svg>`;
const KIND = { desktop: 'компьютер', web: 'браузер', phone: 'телефон' };
const isClient = n => !!n && n.type in KIND;

/* ───────────── готовые схемы ───────────── */
const srv = (id, name, x, y, o = {}) => ({ id, type: 'server', name, x, y, proxy: true, exposed: false, lk: null, space: true, allow: {}, ...o });
const lkn = (id, x, y, o = {}) => ({ id, type: 'lk', name: 'Сервер звонков', x, y, mode: 'wss', exposed: false, ...o });
const cli = (id, type, name, server, x, y, open = true) => ({ id, type, name, server, x, y, open });
const zone = (id, name, x, y, w, h) => ({ id, name, x, y, w, h, net: true });

const SCENES = {
  blank: () => ({ zones: [], nodes: [], links: [], push: { x: 600, y: 90 } }),
  two: () => ({
    zones: [zone('z1', 'Офис «Север»', 20, 90, 500, 600)],
    nodes: [
      srv('s1', 'Сервер «Север»', 390, 320, { exposed: true, lk: 'k1' }),
      lkn('k1', 390, 590, { exposed: true }),
      cli('c1', 'desktop', 'Анна', 's1', 115, 220), cli('c2', 'desktop', 'Борис', 's1', 115, 390), cli('c3', 'web', 'Вера', 's1', 115, 560),
      cli('c4', 'phone', 'Глеб', 's1', 660, 600),
      srv('s2', 'Сервер «Вектор»', 850, 330),
      cli('c5', 'desktop', 'Дина', 's2', 1110, 200), cli('c6', 'phone', 'Егор', 's2', 1110, 480, false),
    ],
    links: [['s1', 's2']], push: { x: 700, y: 80 },
  }),
  office: () => ({
    zones: [zone('z1', 'Офис', 60, 80, 680, 580)],
    nodes: [
      srv('s1', 'Сервер', 550, 260, { proxy: false, lk: 'k1' }),
      lkn('k1', 550, 520, { mode: 'lan' }),
      cli('c1', 'desktop', 'Анна', 's1', 170, 190), cli('c2', 'desktop', 'Борис', 's1', 170, 370), cli('c3', 'web', 'Вера', 's1', 170, 550),
      cli('c4', 'phone', 'Глеб', 's1', 940, 400),
    ],
    links: [], push: { x: 940, y: 130 },
  }),
  chain: () => ({
    zones: [zone('z1', 'Филиал «Восток»', 10, 170, 360, 500), zone('z2', 'Филиал «Запад»', 850, 170, 360, 500)],
    nodes: [
      srv('s1', 'Сервер «Восток»', 260, 310, { proxy: false }),
      cli('c1', 'desktop', 'Анна', 's1', 100, 540), cli('c2', 'web', 'Борис', 's1', 270, 570),
      srv('s2', 'Центр', 610, 250, { lk: 'k1' }),
      lkn('k1', 610, 460),
      cli('c4', 'phone', 'Глеб', 's2', 610, 640),
      srv('s3', 'Сервер «Запад»', 960, 310),
      cli('c3', 'desktop', 'Вера', 's3', 1110, 540),
    ],
    links: [['s1', 's2'], ['s2', 's3']], push: { x: 610, y: 70 },
  }),
};

const STORE = 'playground-v1';
let S, sceneName = 'two', selected = null;
try {
  const saved = JSON.parse(localStorage.getItem(STORE) || 'null');
  if (saved && saved.S && Array.isArray(saved.S.nodes)) { S = saved.S; sceneName = saved.scene; }
} catch { /* хранилище закрыто */ }
if (!S) S = SCENES.two();
const save = () => { try { localStorage.setItem(STORE, JSON.stringify({ S, scene: sceneName })); } catch { /* не страшно */ } };

/* ───────────── топология ───────────── */
const node = id => S.nodes.find(n => n.id === id);
const nodesOf = type => S.nodes.filter(n => n.type === type);
const inside = (z, p) => p.x >= z.x && p.x <= z.x + z.w && p.y >= z.y && p.y <= z.y + z.h;
const zoneOf = n => [...S.zones].reverse().find(z => inside(z, n)) || null;
const hasProxy = n => (n.type === 'server' ? n.proxy : n.type === 'lk' && n.mode === 'proxy');
const isSecure = n => (n.type === 'server' ? n.proxy : n.mode !== 'lan');

/** Почему из этой сети нельзя открыть соединение с узлом; null — можно. */
function blockReason(fromZone, target) {
  const tz = zoneOf(target);
  if (fromZone === tz) return null;
  if (fromZone && !fromZone.net) return `нет выхода в интернет (${fromZone.name})`;
  if (!tz) return null;
  if (!tz.net) return `нет выхода в интернет (${tz.name})`;
  if (!target.exposed) return `${target.name} стоит в локальной сети и не открыт из интернета`;
  return null;
}
function clientBlock(c) {
  const s = node(c.server);
  if (!s) return 'учётная запись ни на одном сервере: выберите сервер';
  return blockReason(zoneOf(c), s);
}
const online = c => c.open && !clientBlock(c);

function proxyPos(n) {
  const near = S.nodes.filter(m => (isClient(m) && m.server === n.id) || (n.type === 'lk' && m.type === 'server' && m.lk === n.id)
    || (n.type === 'server' && m.type === 'server' && linked(n.id, m.id)));
  // сторона, с которой линии меньше всего пришлось бы проходить сквозь карточку сервера
  const score = ([sx, sy]) => {
    const dots = near.map(m => ((m.x - n.x) * sx + (m.y - n.y) * sy) / (Math.hypot(m.x - n.x, m.y - n.y) || 1));
    return dots.length ? Math.min(...dots) + .1 * dots.reduce((a, b) => a + b, 0) / dots.length : -sx;
  };
  const [dx, dy] = [[0, 1], [0, -1], [-1, 0], [1, 0]].reduce((best, side) => (score(side) > score(best) + .01 ? side : best));
  let x = n.x + dx * 132, y = n.y + dy * 92;
  const z = zoneOf(n);
  if (z) { x = clamp(x, z.x + 48, z.x + z.w - 48); y = clamp(y, z.y + 52, z.y + z.h - 30); }
  return { x, y };
}
/* Линии — плавные кривые: отходят от узла вдоль той оси, по которой до цели дальше. Кривая монотонна по обеим осям,
   поэтому границу офиса пересекает один раз, и кривая в обратную сторону — та же самая. */
function cubic(a, b) {
  const dx = b.x - a.x, dy = b.y - a.y;
  const r = Math.abs(dx) / (Math.abs(dx) + Math.abs(dy) || 1), u = clamp((r - .34) / .1, 0, 1), w = u * u * (3 - 2 * u);
  return [{ x: a.x, y: a.y }, { x: a.x + dx * .5 * w, y: a.y + dy * .5 * (1 - w) }, { x: b.x - dx * .5 * w, y: b.y - dy * .5 * (1 - w) }, { x: b.x, y: b.y }];
}
const mix = (c, f) => ({ x: f(c[0].x, c[1].x, c[2].x, c[3].x), y: f(c[0].y, c[1].y, c[2].y, c[3].y) });
const pointOn = (c, t) => { const m = 1 - t; return mix(c, (a, b, d, e) => m * m * m * a + 3 * m * m * t * b + 3 * m * t * t * d + t * t * t * e); };
const slope = (c, t) => { const m = 1 - t; return mix(c, (a, b, d, e) => 3 * m * m * (b - a) + 6 * m * t * (d - b) + 3 * t * t * (e - d)); };
/** Кусок кривой от t0 до t1 — тоже кубическая кривая. */
function part(c, t0, t1) {
  const p = pointOn(c, t0), q = pointOn(c, t1), a = slope(c, t0), b = slope(c, t1), k = (t1 - t0) / 3;
  return [p, { x: p.x + a.x * k, y: p.y + a.y * k }, { x: q.x - b.x * k, y: q.y - b.y * k }, q];
}
/** Где кривая пересекает границу офиса — там роутер. */
function borderT(z, c) {
  const from = inside(z, c[0]);
  if (inside(z, c[3]) === from) return .5;
  let lo = 0, hi = 1;
  for (let i = 0; i < 22; i++) { const m = (lo + hi) / 2; if (inside(z, pointOn(c, m)) === from) lo = m; else hi = m; }
  return lo;
}
/** Отрезок i пути: кусок кривой между соседними узлами; роутеры лежат на ней же. */
function segCurve(path, i) {
  let j = i, k = i + 1;
  while (path.pts[j].t === 'gate') j--;
  while (path.pts[k].t === 'gate') k++;
  const c = cubic(path.pts[j].at(), path.pts[k].at());
  const t = q => borderT(q.zone, c);
  return part(c, path.pts[i].t === 'gate' ? t(path.pts[i]) : 0, path.pts[i + 1].t === 'gate' ? t(path.pts[i + 1]) : 1);
}
const curves = path => path.segs.map((_, i) => segCurve(path, i));
const xy = p => `${p.x.toFixed(1)} ${p.y.toFixed(1)}`;
const dCurve = (...cs) => cs.map((c, i) => `${i ? '' : `M${xy(c[0])}`}C${xy(c[1])} ${xy(c[2])} ${xy(c[3])}`).join('');
const lengthOf = c => { let len = 0, a = c[0]; for (let i = 1; i <= 12; i++) { const b = pointOn(c, i / 12); len += Math.hypot(b.x - a.x, b.y - a.y); a = b; } return len; };

const ptNode = id => ({ t: 'node', id, name: () => node(id)?.name || '…', at: () => node(id) || { x: 0, y: 0 } });
const ptProxy = id => ({ t: 'proxy', id, name: () => 'прокси', at: () => proxyPos(node(id)) });
const ptPush = () => ({ t: 'push', name: () => 'Apple / Google', at: () => S.push });
const ptGate = (z, inner, outer) => ({ t: 'gate', zone: z, name: () => 'роутер', at: () => { const c = cubic(inner.at(), outer.at()); return pointOn(c, borderT(z, c)); } });

/** Соединение, которое открывает `from` к серверу или серверу звонков `to`. */
function makePath(from, to, style, { direct = false } = {}) {
  const A = ptNode(from.id), B = ptNode(to.id), P = !direct && hasProxy(to) ? ptProxy(to.id) : null;
  const next = P || B, fz = zoneOf(from), tz = zoneOf(to);
  const pts = [A];
  if (fz !== tz) {
    if (fz) pts.push(ptGate(fz, A, next));
    if (tz) pts.push(ptGate(tz, next, A));
  }
  if (P) pts.push(P);
  pts.push(B);
  const main = style || (isSecure(to) ? 'tls' : 'open');
  const segs = pts.slice(1).map((p, i) => (P && i === pts.length - 2 && !style ? 'inner' : main));
  return { pts, segs };
}
const reverse = p => ({ pts: [...p.pts].reverse(), segs: [...p.segs].reverse() });
const concat = (a, b) => ({ pts: [...a.pts, ...b.pts.slice(1)], segs: [...a.segs, ...b.segs] });

const linked = (a, b) => S.links.some(([x, y]) => (x === a && y === b) || (x === b && y === a));
/** Кто к кому подключается: тот, кто может дотянуться. Если никто — соединения нет. */
function linkInfo(a, b) {
  const A = node(a), B = node(b);
  const ab = blockReason(zoneOf(A), B), ba = blockReason(zoneOf(B), A);
  if (!ab && !(zoneOf(B) && !ba && !zoneOf(A))) return { dialer: A, target: B };
  if (!ba) return { dialer: B, target: A };
  return { broken: true, why: ab };
}
/** Маршрут между серверами: прямой туннель или сквозной канал через соседей. */
function serverChain(a, b, onlyAlive = true) {
  if (a === b) return [a];
  if (linked(a, b) && (!onlyAlive || !linkInfo(a, b).broken)) return [a, b];
  // через соседа — только если все по пути состоят в общем пространстве
  const shared = id => node(id)?.space !== false;
  if (!shared(a) || !shared(b)) return null;
  const prev = { [a]: null }, queue = [a];
  while (queue.length) {
    const cur = queue.shift();
    for (const [x, y] of S.links) {
      const nx = x === cur ? y : y === cur ? x : null;
      if (!nx || nx in prev || !shared(nx) || (onlyAlive && linkInfo(cur, nx).broken)) continue;
      prev[nx] = cur;
      if (nx === b) { const out = [b]; while (prev[out[0]]) out.unshift(prev[out[0]]); return out; }
      queue.push(nx);
    }
  }
  return null;
}
function linkPath(a, b) {
  const i = linkInfo(a, b);
  const p = makePath(i.dialer, i.target, 'tunnel');
  return i.dialer.id === a ? p : reverse(p);
}
const chainPath = ids => ids.slice(1).map((id, i) => linkPath(ids[i], id)).reduce(concat);

function pushPath(server, client) {
  const sz = zoneOf(server), cz = zoneOf(client), A = ptNode(server.id), P = ptPush(), B = ptNode(client.id);
  const pts = [A];
  if (sz) pts.push(ptGate(sz, A, P));
  pts.push(P);
  if (cz) pts.push(ptGate(cz, B, P));
  pts.push(B);
  return { pts, segs: pts.slice(1).map(() => 'push') };
}
/** null — уведомление дойдёт; иначе причина, по которой его не будет. */
function pushBlock(server, client) {
  if (client.type === 'desktop') return 'приложение на компьютере закрыто — сообщение подождёт на сервере';
  if (!server.proxy) return 'без HTTPS браузер и телефон не могут подписаться на уведомления';
  if (zoneOf(server) && !zoneOf(server).net) return 'сервер без выхода в интернет и не достанет до службы уведомлений';
  if (zoneOf(client) && !zoneOf(client).net) return 'у устройства нет интернета';
  return null;
}

/* ───────────── отрисовка ───────────── */
const stage = $('#stage'), layers = document.querySelectorAll('.layer'), linksSvg = $('#links'), fxSvg = $('#fx');   // linksSvg и fxSvg — группы внутри SVG
const view = { x: 0, y: 0, k: 1 };
const applyView = () => {
  for (const l of layers) l.style.transform = `translate(${view.x}px,${view.y}px) scale(${view.k})`;
  for (const g of [linksSvg, fxSvg]) g.setAttribute('transform', `translate(${view.x} ${view.y}) scale(${view.k})`);
  stage.style.backgroundPosition = `${view.x}px ${view.y}px`;
  stage.style.backgroundSize = `${22 * view.k}px ${22 * view.k}px`;
};
function fit() {
  const xs = [], ys = [];
  for (const z of S.zones) { xs.push(z.x, z.x + z.w); ys.push(z.y, z.y + z.h); }
  for (const n of S.nodes) { xs.push(n.x - 80, n.x + 80); ys.push(n.y - 60, n.y + 55); }
  if (hasPushNode()) { xs.push(S.push.x - 80, S.push.x + 80); ys.push(S.push.y - 40, S.push.y + 40); }
  if (!xs.length) {   // пустой лист: масштаб один к одному, рабочая середина по центру
    view.k = 1; view.x = stage.clientWidth / 2 - 600; view.y = stage.clientHeight / 2 - 350;
    return applyView();
  }
  const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
  const W = stage.clientWidth, H = stage.clientHeight;
  view.k = clamp(Math.min((W - 24) / (x1 - x0), (H - 90) / (y1 - y0)), .3, 1.25);
  view.x = (W - (x1 - x0) * view.k) / 2 - x0 * view.k;
  view.y = (H - (y1 - y0) * view.k) / 2 - y0 * view.k + 8;
  applyView();
}
const hasPushNode = () => S.nodes.some(n => n.type === 'phone' || n.type === 'web');
const toWorld = (cx, cy) => { const r = stage.getBoundingClientRect(); return { x: (cx - r.left - view.x) / view.k, y: (cy - r.top - view.y) / view.k }; };

const nodeEls = new Map();
const pending = [];   // то, что ждёт связи
function nodeSub(n) {
  if (n.type === 'server') return `${zoneOf(n) ? 'локальная сеть' : 'в интернете'} · ${n.proxy ? 'HTTPS' : 'HTTP'}`;
  if (n.type === 'lk') {
    const rooms = calls.filter(c => c.k === n.id && activeIn(c).length);
    if (rooms.length) return `комнат: ${rooms.length} · людей: ${rooms.reduce((a, c) => a + activeIn(c).length, 0)}`;
    return `${n.mode === 'lan' ? 'ws://' : 'wss://'} · ${zoneOf(n) ? 'локальная сеть' : 'в интернете'}`;
  }
  return KIND[n.type] + (n.open ? '' : ' · закрыто');
}
function renderNodes() {
  const box = $('#nodes');
  box.textContent = '';
  nodeEls.clear();
  for (const n of S.nodes) {
    const d = el('div', `pg-node ${n.type}${selected === n.id ? ' sel' : ''}${isClient(n) && !n.open ? ' sleep' : ''}`,
      `${svgIcon(n.type)}<b>${esc(n.name)}</b><small>${esc(nodeSub(n))}</small>`);
    d.dataset.id = n.id;
    d.tabIndex = 0;
    d.setAttribute('role', 'button');
    d.setAttribute('aria-label', `${n.name}, ${nodeSub(n)}`);
    d.style.left = n.x + 'px'; d.style.top = n.y + 'px';
    if (isClient(n)) {
      const b = clientBlock(n);
      d.appendChild(el('span', 'dot' + (b ? ' off' : n.open ? '' : ' sleep')));
      d.title = b ? 'Нет связи: ' + b : '';
      const waits = pending.filter(p => p.to === n.id || p.from === n.id).length;
      if (waits) d.appendChild(el('span', 'count', String(waits)));
    }
    const mine = isClient(n) && callOf(n.id), room = n.type === 'lk' && calls.find(c => c.k === n.id && activeIn(c).length);
    if (mine) { const st = mine.parts.get(n.id).state; if (st === 'ringing') d.classList.add('ringing'); if (st === 'active') d.classList.add('incall'); d.style.setProperty('--cc', mine.color); }
    if (room) { d.classList.add('incall'); d.style.setProperty('--cc', room.color); }
    box.appendChild(d);
    nodeEls.set(n.id, d);
  }
  for (const n of S.nodes.filter(hasProxy)) {
    const p = proxyPos(n), d = el('div', 'proxy', '<b>Прокси</b><small>nginx · TLS</small>');
    d.dataset.proxy = n.id;
    d.style.left = p.x + 'px'; d.style.top = p.y + 'px';
    box.appendChild(d);
  }
  if (hasPushNode()) {
    const d = el('div', 'push', '<b>Служба уведомлений</b><small>Apple и Google</small>');
    d.style.left = S.push.x + 'px'; d.style.top = S.push.y + 'px';
    box.appendChild(d);
  }
}
function renderZones() {
  const box = $('#zones');
  box.textContent = '';
  for (const z of S.zones) {
    const d = el('div', 'zone' + (z.net ? '' : ' nonet'), `<div class="zone-head"><b>${esc(z.name)}</b><span>локальная сеть${z.net ? '' : ' · без интернета'}</span></div><div class="grip"></div>`);
    d.dataset.zone = z.id;
    Object.assign(d.style, { left: z.x + 'px', top: z.y + 'px', width: z.w + 'px', height: z.h + 'px' });
    box.appendChild(d);
  }
}

function chip(x, y, text, cls = '') {
  const g = sv('g', { class: 'chip ' + cls, transform: `translate(${x} ${y})` }, linksSvg);
  const w = text.length * 5.9 + 10;
  sv('rect', { x: -w / 2, y: -8, width: w, height: 16, rx: 8 }, g);
  sv('text', {}, g).textContent = text;
}
function longestMid(cs, segs) {
  let best = cs[0], len = -1;
  cs.forEach((c, i) => {
    if (segs[i] === 'inner') return;
    const l = lengthOf(c);
    if (l > len) { len = l; best = c; }
  });
  return pointOn(best, .5);
}
/** Оборванная линия с крестом посередине. */
function brokenLine(c, size = 6) {
  const m = pointOn(c, .5);
  sv('path', { class: 'l-bad', d: dCurve(c) }, linksSvg);
  sv('path', { class: 'l-x', d: `M${m.x - size} ${m.y - size}l${size * 2} ${size * 2}M${m.x + size} ${m.y - size}l${-size * 2} ${size * 2}` }, linksSvg);
}
/** Кусок пути до первой преграды: роутера или, если его нет, следующего узла. */
const uptoGate = path => segCurve(path, 0);

function renderLinks() {
  linksSvg.textContent = '';
  const gates = new Map(), chips = [];
  const markGates = p => p.pts.filter(q => q.t === 'gate').forEach(q => { const a = q.at(); gates.set(`${Math.round(a.x / 6)}:${Math.round(a.y / 6)}`, a); });
  const styled = p => { const cs = curves(p); cs.forEach((c, i) => sv('path', { class: 'l-' + p.segs[i], d: dCurve(c) }, linksSvg)); return cs; };

  // сквозные каналы: серверы без прямого соединения, но связанные через соседа
  const ss = nodesOf('server');
  ss.forEach((a, i) => ss.slice(i + 1).forEach(b => {
    if (linked(a.id, b.id)) return;
    if (!serverChain(a.id, b.id)) return;
    const mx = (a.x + b.x) / 2, my = Math.min(a.y, b.y) - 150;
    sv('path', { class: 'l-virt', d: `M${a.x} ${a.y - 40}Q${mx} ${my} ${b.x} ${b.y - 40}` }, linksSvg);
    chips.push([mx, (my + (a.y + b.y) / 2 - 40) / 2, 'сквозной канал', 'tunnel']);
  }));
  // туннели
  for (const [a, b] of S.links) {
    const info = linkInfo(a, b);
    if (info.broken) { const c = cubic(node(a), node(b)), m = pointOn(c, .5); brokenLine(c); chips.push([m.x, m.y + 20, 'нет связи', 'bad']); continue; }
    const p = makePath(info.dialer, info.target, 'tunnel');
    const cs = curves(p), d = dCurve(...cs);
    for (const c of ['l-tube-o', 'l-tube-i', 'l-tube-c']) sv('path', { class: c, d, 'stroke-linejoin': 'round' }, linksSvg);
    const m = longestMid(cs, p.segs.map(() => 'tunnel'));
    chips.push([m.x, m.y - 18, 'туннель /fed', 'tunnel']);
    markGates(p);
  }
  // сервер чата → его сервер звонков
  for (const s of ss) {
    const k = node(s.lk);
    if (k) sv('path', { class: 'l-ctl', d: dCurve(cubic(s, k)) }, linksSvg);
  }
  // клиенты
  for (const c of S.nodes.filter(isClient)) {
    const s = node(c.server);
    if (!s) continue;
    const p = makePath(c, s);
    if (clientBlock(c)) {
      brokenLine(uptoGate(p));
      markGates(p);
      continue;
    }
    const cs = styled(p);
    markGates(p);
    const m = longestMid(cs, p.segs);
    chips.push([m.x, m.y, s.proxy ? 'HTTPS' : 'HTTP', s.proxy ? '' : 'open']);
  }
  for (const a of gates.values()) {
    sv('circle', { class: 'l-gate', cx: a.x, cy: a.y, r: 8 }, linksSvg);
    sv('path', { class: 'l-gate-in', d: `M${a.x - 4} ${a.y}h8M${a.x + 1} ${a.y - 3}l3 3-3 3` }, linksSvg);
  }
  chips.forEach(c => chip(...c));
  drawMedia();
}
const HINT = 'Правый щелчок: по устройству — отправить или позвонить, по полю — добавить. Всё можно перетаскивать.';
const HINT_EMPTY = 'Лист пуст. Правый щелчок по полю (на телефоне — долгое нажатие) добавляет серверы, офисы и людей.';
function render() { renderZones(); renderNodes(); renderLinks(); renderInspector(); placeBubbles(); $('.hint').textContent = S.nodes.length ? HINT : HINT_EMPTY; $('.empty-card').hidden = !!(S.nodes.length || S.zones.length); }
function changed() { render(); save(); checkCalls(); flushPending(); }

/* ───────────── время ───────────── */
const clock = { speed: 1, paused: false };
let epoch = 0, last = 0;
const tickers = new Set();
const CANCEL = Symbol('cancel');
function tick(fn) {
  const born = epoch;
  return new Promise((res, rej) => {
    tickers.add(dt => { if (born !== epoch) { rej(CANCEL); return true; } if (fn(dt)) { res(); return true; } return false; });
  });
}
const wait = ms => { let t = 0; return tick(dt => (t += dt) >= ms); };
function frame(now) {
  const dt = Math.min(48, now - (last || now)) * (clock.paused ? 0 : clock.speed);
  last = now;
  for (const t of [...tickers]) if (t(dt)) tickers.delete(t);
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
const run = fn => fn().catch(e => { if (e !== CANCEL) console.error(e); });

/* ───────────── летящие пакеты ───────────── */
const COLOR = { tls: 'var(--tls)', open: 'var(--open)', inner: 'var(--inner)', tunnel: 'var(--tunnel)', push: 'var(--push)', media: 'var(--media)' };
function pulse(p) {
  const e = p.t === 'node' ? nodeEls.get(p.id) : p.t === 'proxy' ? $(`[data-proxy="${p.id}"]`) : p.t === 'push' ? $('.push') : null;
  if (!e) return;
  e.classList.remove('hit'); void e.offsetWidth; e.classList.add('hit');
}
function packet(label, big) {
  const g = sv('g', { class: 'pkt' }, fxSvg);
  const halo = sv('circle', { class: 'halo', r: big ? 17 : 12 }, g);
  const dot = sv('circle', { r: big ? 8.5 : 5.5 }, g);
  let rect, lock;
  if (label) {
    const tag = sv('g', { class: 'pkt-tag', transform: 'translate(0 -25)' }, g);
    rect = sv('rect', { y: -11, height: 22, rx: 11 }, tag);
    const t = sv('text', {}, tag); t.textContent = label;
    const w = (t.getComputedTextLength?.() || label.length * 6.5) + 20;
    lock = sv('path', { class: 'lock', d: 'M0 0h9v7h-9zM2 0v-2.5a2.5 2.5 0 0 1 5 0V0' }, tag);
    const lw = 15;
    t.setAttribute('x', -(w + lw) / 2 + 10);
    rect.setAttribute('x', -(w + lw) / 2); rect.setAttribute('width', w + lw);
    lock.setAttribute('transform', `translate(${(w + lw) / 2 - 18} -2)`);
  }
  return {
    g,
    style(s, secret) {
      const c = COLOR[s];
      halo.style.fill = c; dot.style.fill = c;
      if (rect) { rect.style.stroke = c; lock.style.display = secret || s === 'tls' || s === 'tunnel' || s === 'push' ? '' : 'none'; }
    },
    move(p) { g.setAttribute('transform', `translate(${p.x} ${p.y})`); },
  };
}
/** Пакет идёт по пути отрезок за отрезком; hop(i) отмечает пройденные точки в журнале. */
async function travel(path, { label = '', secret = false, big = false, hop = () => {}, quick = false } = {}) {
  const pk = packet(label, big);
  const trail = sv('path', { class: 'seg-on' }, fxSvg);
  fxSvg.appendChild(pk.g);
  try {
    hop(0);
    for (let i = 0; i < path.segs.length; i++) {
      const b = path.pts[i + 1], style = path.segs[i];
      pk.style(style, secret);
      trail.style.stroke = COLOR[style];
      const dur = clamp(lengthOf(segCurve(path, i)) * (quick ? 1.6 : 2.9), quick ? 200 : 380, quick ? 700 : 1300);
      let t = 0;
      await tick(dt => {
        t = Math.min(1, t + dt / dur);
        const e = t < .5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2;
        const c = segCurve(path, i);
        pk.move(pointOn(c, e));
        trail.setAttribute('d', dCurve(part(c, 0, e)));
        return t >= 1;
      });
      hop(i + 1);
      pulse(b);
      if (b.t !== 'node' && !quick) await wait(140);
    }
  } finally { pk.g.remove(); trail.remove(); }
}

/* ───────────── пузыри и подсказки ───────────── */
const bubbles = new Map();
function placeBubbles() {
  for (const [id, b] of bubbles) {
    const n = node(id);
    if (!n) { b.remove(); bubbles.delete(id); continue; }
    b.style.left = n.x + 'px'; b.style.top = (n.y - 52) + 'px';
  }
}
function bubble(id, html, cls = '', ms = 4200) {
  if (bubbles.get(id)?.classList.contains('ask') && cls !== 'ask') return null;
  bubbles.get(id)?.remove();
  const b = el('div', 'bubble ' + cls, html);
  $('#bubbles').appendChild(b);
  bubbles.set(id, b);
  placeBubbles();
  if (ms) run(async () => { await wait(ms); if (bubbles.get(id) === b) { b.remove(); bubbles.delete(id); } });
  return b;
}
let toastTimer;
function toast(text) {
  const t = $('#toast');
  t.textContent = text; t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, Math.max(4500, text.length * 70));
}
function shake(id) { const e = nodeEls.get(id); if (!e) return; e.classList.remove('shake'); void e.offsetWidth; e.classList.add('shake'); }

/* ───────────── журнал маршрута ───────────── */
const log = $('#log');
const emptyLog = () => { log.innerHTML = '<p class="pg-empty">Пока ничего не отправлено. Нажмите правой кнопкой по устройству и выберите, что и кому отправить.</p>'; };
const BADGE = { tls: 'HTTPS / WSS', open: 'без шифрования', tunnel: 'туннель', push: 'push', media: 'WebRTC' };
function trip(title, style = 'tls') {
  log.querySelector('.pg-empty')?.remove();
  const box = el('article', 'trip', `<h4><i style="background:${COLOR[style]}"></i>${esc(title)}</h4><ol></ol>`);
  log.prepend(box);
  log.scrollTop = 0;
  if ($('.pg').classList.contains('no-side')) $('#side').classList.add('has-new');
  while (log.children.length > 8) log.lastChild.remove();
  const ol = box.querySelector('ol');
  return {
    /** Шаг журнала; возвращает функцию, подсвечивающую пройденные точки пути. */
    step(text, { path, bad, seen, badges } = {}) {
      const li = el('li', bad ? 'bad' : '', esc(text));
      const set = badges || [...new Set((path?.segs || []).filter(s => s !== 'inner'))];
      li.insertAdjacentHTML('beforeend', set.map(s => `<span class="badge ${s}">${BADGE[s]}</span>`).join(''));
      let spans = [];
      if (path) {
        const c = el('div', 'pg-crumbs', path.pts.map(p => `<span>${esc(p.name())}</span>`).join('<u>›</u>'));
        li.appendChild(c);
        spans = [...c.querySelectorAll('span')];
      }
      if (seen) li.appendChild(el('div', 'seen', esc(seen)));
      ol.appendChild(li);
      return i => spans[i]?.classList.add('on');
    },
  };
}
async function go(t, text, path, opts = {}) {
  const hop = t.step(text, { path, seen: opts.seen });
  await travel(path, { ...opts, hop });
}

/* ───────────── сообщения ───────────── */
const TEXTS = ['Привет!', 'Макет готов', 'Созвон в 15:00?', 'Выкатили релиз', 'Я в дороге'];
let textNo = 0, msgNo = 0;
const WHAT = { text: 'Сообщение', file: 'Файл', secret: 'Секретное сообщение' };

function send(kind, fromId, toId) {
  const m = { id: ++msgNo, kind, from: fromId, to: toId, text: kind === 'file' ? 'смета.pdf · 4 МБ' : TEXTS[textNo++ % TEXTS.length] };
  run(() => upload(m));
}
const shown = m => (m.kind === 'secret' ? '••••••' : m.kind === 'file' ? 'смета.pdf' : m.text);
function hold(item) { pending.push(item); renderNodes(); placeBubbles(); }

async function upload(m) {
  const A = node(m.from), B = m.to === 'all' ? null : node(m.to);
  if (!A || (m.to !== 'all' && !B)) return;
  if (!A.open) { A.open = true; changed(); }
  const t = m.trip || (m.trip = trip(`${WHAT[m.kind]}: ${A.name} → ${B ? B.name : 'общая группа'}`, m.kind === 'secret' ? 'tunnel' : 'tls'));
  const why = clientBlock(A);
  if (why) {
    t.step(`Нет связи с сервером: ${why}. Сообщение ждёт на устройстве и уйдёт само.`, { bad: true });
    shake(A.id);
    bubble(A.id, `${esc(shown(m))}<em>ждёт сети</em>`, 'mine');
    hold({ stage: 'upload', m, from: A.id });
    return;
  }
  const SA = node(A.server), up = makePath(A, SA);
  const secret = m.kind === 'secret';
  if (m.kind === 'file') {
    await go(t, 'Файл уходит отдельным запросом и остаётся на сервере', up, { label: 'смета.pdf', big: true });
  } else {
    await go(t, secret ? 'Устройство шифрует текст и отправляет только шифр' : 'Сообщение уходит по постоянному соединению WebSocket', up,
      { label: shown(m), secret, seen: secret ? 'Сервер видит: кто, кому, когда. Текст ему не прочитать.' : SA.proxy ? 'Прокси расшифровывает TLS и передаёт серверу внутри машины или сети.' : 'Внимание: без прокси текст идёт открытым и виден в сети.' });
  }
  t.step(`${SA.name} сохраняет ${secret ? 'шифр' : m.kind === 'file' ? 'файл и сообщение о нём' : 'сообщение'} в своей базе`);
  bubble(A.id, `${esc(shown(m))}<em>✓</em>`, 'mine');
  if (m.to === 'all') await toGroup(m, t, A, SA); else await toPeer(m, t, SA, B);
}

/** Между серверами: по туннелю, при обрыве — в очередь на сервере-отправителе. */
async function fedHop(m, t, from, to, resume) {
  const ids = serverChain(from.id, to.id);
  if (!ids) {
    if (serverChain(from.id, to.id, false)) {
      t.step(`Туннеля сейчас нет. Сообщение ждёт в очереди на своём сервере (${from.name}) до 14 дней.`, { bad: true });
      hold({ ...resume, from: m.from, to: m.to });
    } else t.step(`${from.name} и ${to.name} не соединены. Правый щелчок по серверу → «Соединить с сервером».`, { bad: true });
    shake(from.id);
    return false;
  }
  for (let i = 1; i < ids.length; i++) {
    const a = node(ids[i - 1]), b = node(ids[i]);
    await go(t, i === 1 ? `${a.name} передаёт по туннелю` : `${a.name} пересылает дальше`, linkPath(a.id, b.id),
      { label: shown(m), secret: true, big: m.kind === 'file', seen: ids.length > 2 && i === 1 ? `Сквозной канал: ${b.name} видит только кто с кем, размер и время.` : undefined });
  }
  return true;
}
async function toPeer(m, t, SA, B) {
  const SB = node(B.server);
  if (!SB) { t.step(`${B.name}: не выбран сервер`, { bad: true }); return; }
  if (SB !== SA && !await fedHop(m, t, SA, SB, { stage: 'fed', m, sa: SA.id })) return;
  await deliver(m, t, SB, B);
}
async function deliver(m, t, SB, B, { receipt = true } = {}) {
  if (!node(B.id)) return;
  if (online(B)) {
    const down = reverse(makePath(B, SB));
    await go(t, `Доставка по уже открытому соединению: ${B.name}`, down, { label: m.kind === 'file' ? 'новый файл' : shown(m), secret: m.kind === 'secret' });
    if (m.kind === 'file') await go(t, `${B.name}: файл скачивается с сервера`, down, { label: 'смета.pdf', big: true });
    bubble(B.id, `${m.kind === 'secret' ? 'секретно: ' : ''}${esc(m.text)}`, '', 4600);
    if (receipt) await readReceipt(m, t, SB, B);
    return;
  }
  const why = clientBlock(B);
  const noPush = why ? why : pushBlock(SB, B);
  if (!why && !noPush) {
    await go(t, `${B.name} не в сети: сервер шлёт уведомление через Apple или Google`, pushPath(SB, B), { label: 'уведомление', secret: true });
    bubble(B.id, m.kind === 'secret' ? 'Новое сообщение' : `Уведомление: ${esc(shown(m))}`, 'push-note', 5200);
    t.step('Само сообщение лежит на сервере и загрузится, когда приложение откроют');
  } else {
    t.step(why ? `${B.name} без связи: ${why}. Сообщение ждёт на сервере.` : `${B.name}: уведомления не будет — ${noPush}.`, { bad: true });
    shake(B.id);
  }
  hold({ stage: 'deliver', m, to: B.id, sb: SB.id });
}
async function readReceipt(m, t, SB, B) {
  const A = node(m.from);
  if (!A || m.to === 'all' || !online(A) || !online(B)) return;
  const SA = node(A.server);
  let back = makePath(B, SB);
  if (SA !== SB) { const ids = serverChain(SB.id, SA.id); if (!ids) return; back = concat(back, chainPath(ids)); }
  back = concat(back, reverse(makePath(A, SA)));
  const hop = t.step('Отметка «прочитано» возвращается отправителю', { path: back });
  await travel(back, { label: '✓✓', hop, quick: true });
  bubble(A.id, `${esc(shown(m))}<em>✓✓</em>`, 'mine');
}
async function toGroup(m, t, A, SA) {
  const members = S.nodes.filter(n => isClient(n) && n.id !== A.id && node(n.server));
  const byServer = new Map();
  for (const c of members) byServer.set(c.server, [...(byServer.get(c.server) || []), c]);
  const local = () => Promise.all((byServer.get(SA.id) || []).map(c => deliver(m, t, SA, c, { receipt: false })));
  const rest = async () => {
    const host = nodesOf('server')[0];
    const others = [...byServer.keys()].filter(id => id !== SA.id);
    if (!others.length) return;
    if (host !== SA) {
      t.step(`Группа живёт на сервере, где её создали (${host.name}): всё идёт через него`);
      if (!await fedHop(m, t, SA, host, { stage: 'fed', m: { ...m, to: others.length ? byServer.get(others[0])[0].id : m.to }, sa: SA.id })) return;
    }
    await Promise.all(others.map(async id => {
      const s = node(id);
      if (s !== host && !await fedHop(m, t, host, s, { stage: 'fed', m: { ...m, to: byServer.get(id)[0].id }, sa: host.id })) return;
      await Promise.all(byServer.get(id).map(c => deliver(m, t, s, c, { receipt: false })));
    }));
  };
  await Promise.all([local(), rest()]);
  if (online(A)) bubble(A.id, `${esc(shown(m))}<em>✓✓</em>`, 'mine');
}

function flushPending() {
  for (let i = pending.length - 1; i >= 0; i--) {
    const p = pending[i], m = p.m;
    let job = null;
    if (p.stage === 'upload') {
      const A = node(m.from);
      if (!A) job = () => {};
      else if (!clientBlock(A) && A.open) job = () => upload(m);
    } else if (p.stage === 'fed') {
      const sa = node(p.sa), B = node(m.to), sb = B && node(B.server);
      if (!sa || !sb) job = () => {};
      else if (serverChain(sa.id, sb.id)) job = () => toPeer(m, m.trip, sa, B);
    } else {
      const B = node(p.to), sb = node(p.sb);
      if (!B || !sb) job = () => {};
      else if (online(B)) job = () => deliver(m, m.trip, sb, B);
    }
    if (job) { pending.splice(i, 1); renderNodes(); placeBubbles(); run(async () => job()); }
  }
}

/* ───────────── звонки ───────────── */
/* Звонков может идти сколько угодно: у каждого своя комната на сервере звонков и свой цвет. Один человек — в одном звонке.
   kind: direct — звонок двоих; conf — к двоим добавили ещё; group — звонок в группе. */
const calls = [];
let callNo = 0;
const MEDIA = ['var(--media)', 'var(--media2)', 'var(--media3)', 'var(--media4)'];
const GROUP_MAX = 12;
const callOf = id => calls.find(c => c.parts.has(id));
const activeIn = c => [...c.parts].filter(([, p]) => p.state === 'active').map(([id]) => id);
// Свой сервер звонков сервер разрешает поимённо: прямым соседям отметка стоит сразу (чтобы схемы работали из коробки),
// серверам через соседа по общему пространству — пока не поставите сами. Так же, как в настройках на настоящем сервере
const direct = (a, b) => linked(a, b) && !linkInfo(a, b).broken;
const allowed = (owner, other) => owner.allow?.[other.id] ?? direct(owner.id, other.id);
const reachable = (k) => !!k && k.mode !== 'lan' && (!zoneOf(k) || (zoneOf(k).net && k.exposed));
const hostable = (owner, k, other) => reachable(k) && !!serverChain(owner.id, other.id) && allowed(owner, other);
/** Чего не хватает, чтобы люди other вошли в разговор на сервере звонков owner; null — всё есть. */
function whyNotHost(owner, k, other) {
  if (!k) return `${owner.name}: нет своего сервера звонков`;
  if (!serverChain(owner.id, other.id)) return `нет связи между ${owner.name} и ${other.name}`;
  if (!reachable(k)) return `сервер звонков (${owner.name}) не виден из интернета по wss://`;
  return allowed(owner, other) ? null : `комнату держит ${owner.name}: отметьте в нём ${other.name} в «Пускаем к себе»`;
}
/** Серверы, которые можно отметить: соединённые напрямую и через соседа. */
const allowList = owner => nodesOf('server').filter(o => o !== owner && serverChain(owner.id, o.id)).map(o => {
  const chain = serverChain(owner.id, o.id);
  return { o, on: allowed(owner, o), via: chain.length > 2 ? node(chain[1]).name : '' };
});
const setAllow = (owner, other, on) => { owner.allow = { ...owner.allow, [other.id]: on }; changed(); };
const nameList = ids => ids.map(id => node(id)?.name).filter(Boolean).join(', ');

/** Чей сервер звонков понесёт разговор — те же правила, что на сервере чата: сначала звонящего, потом собеседника. */
function pickLk(SA, SB) {
  if (SA === SB) {
    const k = node(SA.lk);
    return k ? { k, owner: SA } : { why: `${SA.name}: нет своего сервера звонков` };
  }
  if (!serverChain(SA.id, SB.id)) return { why: 'нет связи с сервером собеседника' };
  for (const [owner, other] of [[SA, SB], [SB, SA]]) if (hostable(owner, node(owner.lk), other)) return { k: node(owner.lk), owner };
  return { why: whyNotHost(SA, node(SA.lk), SB) || 'нет сервера звонков, доступного из интернета и разрешённого другой стороне' };
}
function browserBlock(c, k) {
  if (c.type === 'desktop') return null;
  if (!node(c.server)?.proxy) return 'без HTTPS браузер не даёт микрофон и камеру';
  return k && k.mode === 'lan' ? 'браузеру нужен адрес wss://, а этот сервер звонков отдаёт только ws://' : null;
}
const ringBlock = B => clientBlock(B) || (B.open ? null : pushBlock(node(B.server), B));
/** Путь сигнала от клиента до сервера, у которого комната. */
function signalUp(client, host) {
  const own = node(client.server), path = makePath(client, own);
  if (own === host) return path;
  const ids = serverChain(own.id, host.id);
  return ids ? concat(path, chainPath(ids)) : null;
}
const alive = (c, id) => { if (!calls.includes(c) || (id && !c.parts.has(id))) throw CANCEL; };
function callFail(t, id, text) { t.step(text, { bad: true }); shake(id); toast('Звонок не состоялся: ' + text); }

function newCall(kind, host, k) {
  const color = MEDIA.find(m => !calls.some(c => c.color === m)) || MEDIA[callNo % MEDIA.length];
  const c = { id: ++callNo, kind, color, host: host.id, k: k.id, parts: new Map(), sec: 0, started: false, trip: null, time: null };
  calls.push(c);
  mediaLoop(c);
  return c;
}

/** Звонок в комнату сервера: идёт вызов, человек отвечает или нет. Возвращает true, если ответил. */
async function ring(c, id) {
  const B = node(id), SB = node(B.server), host = node(c.host), t = c.trip;
  if (SB !== host) { await go(t, `Вызов (${B.name}) идёт на сервер собеседника`, chainPath(serverChain(host.id, SB.id)), { label: 'вызов', secret: true }); alive(c, id); }
  if (B.open) await go(t, `${SB.name} звонит: ${B.name}`, reverse(makePath(B, SB)), { label: 'входящий' });
  else { await go(t, `${B.name}: приложение закрыто, будим уведомлением`, pushPath(SB, B), { label: 'входящий звонок', secret: true }); B.open = true; render(); }
  alive(c, id);
  const ask = bubble(id, '<button data-a="yes">Принять</button><button class="no" data-a="no">Отклонить</button>', 'ask', 0);
  ask.style.borderColor = c.color;
  let answer = null, waited = 0;
  ask.addEventListener('click', e => { answer = e.target.dataset?.a || answer; });
  await tick(dt => (waited += dt) > 6000 || answer !== null || !c.parts.has(id) || !calls.includes(c));
  ask.remove(); if (bubbles.get(id) === ask) bubbles.delete(id);
  alive(c, id);
  const up = signalUp(B, host);
  if (!up) return false;
  if (answer === 'no') { await go(t, `${B.name}: звонок отклонён`, up, { label: 'отклонён' }); return false; }
  await go(t, `${B.name} отвечает`, up, { label: 'принят' }); alive(c, id);
  await go(t, `${B.name} получает пропуск в комнату`, reverse(up), { label: 'пропуск' }); alive(c, id);
  return true;
}

/** Участник подключает звук и видео прямо к серверу звонков. */
async function join(c, id) {
  const cl = node(id), k = node(c.k), part = c.parts.get(id), t = c.trip;
  part.state = 'joining';
  part.path = makePath(cl, k, 'media', { direct: true });
  part.why = blockReason(zoneOf(cl), k);
  if (part.why) {
    part.state = 'failed';
    renderLinks(); renderNodes();
    callFail(t, id, `вызов дошёл, а звук и видео нет: ${cl.name} не достаёт до сервера звонков — ${part.why}`);
    await wait(3500); alive(c);
    c.parts.delete(id);
    renderLinks(); renderCallbar(); renderNodes();
    return false;
  }
  await go(t, `${cl.name} входит в комнату на сервере звонков`, makePath(cl, k), { label: 'вход' }); alive(c, id);
  part.state = 'active';
  if (!c.started && activeIn(c).length > 1) {
    c.started = true;
    t.step('Разговор идёт через сервер звонков: каждый отправляет своё один раз и получает всех остальных. Сервер чата в этом не участвует.',
      { badges: ['media'], seen: hasProxy(k) ? 'Прокси пропускает только управление: звук и видео идут мимо него (порты 7881 и 7882).' : 'Звук и видео зашифрованы всегда, даже если управление идёт по ws://.' });
  }
  renderLinks(); renderCallbar(); renderNodes();
  return true;
}

/** Позвать человека в общий звонок: чужая неудача не срывает разговор остальных. */
async function invite(c, id) {
  const B = node(id), host = node(c.host), k = node(c.k), t = c.trip;
  if (!B || c.parts.has(id)) return;
  const SB = node(B.server);
  let why = null;
  if (callOf(id)) why = 'занят в другом звонке';
  else if (!SB) why = 'не выбран сервер';
  else if (SB !== host) why = whyNotHost(host, k, SB);
  why = why || browserBlock(B, k) || ringBlock(B);
  if (why) { t.step(`${B.name} не подключится: ${why}`, { bad: true }); shake(id); toast(`${B.name}: ${why}`); return; }
  const audioOnly = c.parts.size >= GROUP_MAX;
  c.parts.set(id, { state: 'ringing' });
  renderCallbar(); renderNodes();
  if (audioOnly) t.step(`${B.name}: в комнате уже ${GROUP_MAX} человек, подключение только со звуком`);
  if (await ring(c, id)) await join(c, id);
  else { c.parts.delete(id); renderCallbar(); renderNodes(); }
}
/** Меньше двух участников и никого не ждём — звонок окончен. */
function settle(c) {
  if (!calls.includes(c)) return;
  if ([...c.parts.values()].filter(p => p.state !== 'failed').length < 2) endCall(c, c.kind === 'direct' ? undefined : 'Групповой звонок: никто не подключился');
}

function startCall(aId, ids) {
  run(async () => {
    const A = node(aId), others = ids.map(node).filter(Boolean);
    if (!A || !others.length) return;
    if (callOf(aId)) { toast(`${A.name} уже в звонке`); return; }
    if (!A.open) { A.open = true; changed(); }
    const group = others.length > 1, B = others[0];
    const t = trip(group ? `Групповой звонок: ${A.name} и ещё ${others.length}` : `Видеозвонок: ${A.name} → ${B.name}`, 'media');
    const whyA = clientBlock(A);
    if (whyA) return callFail(t, A.id, `нет связи с сервером: ${whyA}`);
    const SA = node(A.server);
    let host, k, c;
    if (!group) {
      const SB = node(B.server);
      if (!SB) return callFail(t, B.id, 'у собеседника не выбран сервер');
      if (callOf(B.id)) return callFail(t, B.id, `${B.name}: занят в другом звонке`);
      const pick = pickLk(SA, SB);
      if (pick.why) return callFail(t, A.id, pick.why);
      ({ k, owner: host } = pick);
      for (const p of [A, B]) { const why = browserBlock(p, k); if (why) return callFail(t, p.id, `${p.name}: ${why}`); }
      const whyB = ringBlock(B);
      if (whyB) return callFail(t, B.id, `собеседник не в сети: ${whyB}`);
    } else {
      // комната там, где живёт группа: у своего сервера, а если у него нет сервера звонков — у соседа
      host = [SA, ...others.map(o => node(o.server))].find(s => s && node(s.lk) && (s === SA || hostable(s, node(s.lk), SA)));
      if (!host) return callFail(t, A.id, 'ни у одного из серверов участников нет подходящего сервера звонков');
      k = node(host.lk);
      const why = browserBlock(A, k);
      if (why) return callFail(t, A.id, `${A.name}: ${why}`);
    }
    c = newCall(group ? 'group' : 'direct', host, k);
    c.trip = t;
    c.parts.set(A.id, { state: 'joining' });
    if (!group) c.parts.set(B.id, { state: 'ringing' });
    renderCallbar(); renderNodes();
    const up = signalUp(A, host);
    await go(t, group ? `${A.name} начинает звонок в группе` : `${A.name} просит сервер начать звонок`, up, { label: 'позвонить' }); alive(c, A.id);
    await go(t, `${host.name} выдаёт адрес сервера звонков и пропуск в комнату`, reverse(up), { label: 'пропуск', seen: host === SA ? `Комнату держит ${host.name}: это сервер того, кто звонит.` : `Комнату держит ${host.name}: пропуск пришёл оттуда по туннелю.` }); alive(c, A.id);
    if (group) {
      await join(c, A.id); alive(c);
      await Promise.all(others.map(o => invite(c, o.id).catch(e => { if (e !== CANCEL) throw e; })));
    } else {
      if (!await ring(c, B.id)) { c.parts.delete(B.id); endCall(c, 'Видеозвонок отклонён'); return; }
      const ok = await Promise.all([A.id, B.id].map(p => join(c, p)));
      if (ok.includes(false)) { endCall(c, 'Видеозвонок не состоялся'); return; }
    }
    settle(c);
  });
}
function addToCall(c, id) {
  if (!calls.includes(c)) return;
  run(async () => {
    if (c.kind === 'direct') { c.kind = 'conf'; c.trip.step('Звонок двоих становится общим: комната та же, добавляется участник'); renderCallbar(); }
    await invite(c, id);
    settle(c);
  });
}
function leaveCall(c, id) {
  if (c.kind === 'direct') return endCall(c);
  const cl = node(id), host = node(c.host), part = c.parts.get(id);
  if (!part) return;
  c.parts.delete(id);
  bubbles.get(id)?.classList.contains('ask') && (bubbles.get(id).remove(), bubbles.delete(id));
  renderLinks(); renderCallbar(); renderNodes();
  const up = cl && host && online(cl) && signalUp(cl, host);
  if (up) run(() => go(c.trip, `${cl.name} выходит из звонка, остальные продолжают`, up, { label: 'выход' }));
  settle(c);
}
function endCall(c, reason) {
  const i = calls.indexOf(c);
  if (i < 0) return;
  calls.splice(i, 1);
  const ids = [...c.parts.keys()].filter(id => node(id));
  for (const id of ids) if (bubbles.get(id)?.classList.contains('ask')) { bubbles.get(id).remove(); bubbles.delete(id); }
  renderLinks(); renderCallbar(); renderNodes();
  const title = c.kind === 'direct' ? 'Видеозвонок' : 'Групповой звонок';
  const text = c.started ? `${title}, ${mmss(c.sec)}` : reason || `${title} отменён`;
  run(async () => {
    const t = c.trip, host = node(c.host);
    const paths = ids.map(id => ({ id, up: host && online(node(id)) && signalUp(node(id), host) })).filter(p => p.up);
    if (paths.length) {
      const hop = t.step(`Конец звонка: ${host.name} сообщает участникам и пишет запись в переписку`, { path: reverse(paths[0].up) });
      await Promise.all(paths.map((p, n) => travel(reverse(p.up), { label: 'конец', hop: n ? undefined : hop })));
    }
    for (const id of ids) if (node(id)) bubble(id, esc(text), 'push-note');
  });
}
/** Живые точки в комнате: вверх — своё, вниз — по одной на каждого из остальных. */
function mediaLoop(c) {
  const dots = new Map();
  let time = 0;
  const clear = id => { dots.get(id)?.forEach(d => d.remove()); dots.delete(id); };
  run(async () => {
    try {
      await tick(dt => {
        if (!calls.includes(c)) return true;
        time += dt;
        if (c.started) c.sec += dt / 1000;
        if (c.time) c.time.textContent = c.started ? mmss(c.sec) : '';
        const live = activeIn(c);
        for (const id of [...dots.keys()]) if (!live.includes(id)) clear(id);
        for (const id of live) {
          const want = 1 + clamp(live.length - 1, 0, 4);
          let list = dots.get(id);
          if (!list) dots.set(id, list = []);
          while (list.length > want) list.pop().remove();
          while (list.length < want) { const e = sv('circle', { r: list.length ? 3.8 : 5.5 }, fxSvg); e.style.fill = c.color; list.push(e); }
          const cs = curves(c.parts.get(id).path), lens = cs.map(lengthOf), total = lens.reduce((a, b) => a + b, 0);
          list.forEach((e, n) => {
            let u = (time / 1600 + (n ? (n - 1) / (want - 1) : .25)) % 1;
            if (n) u = 1 - u;
            let s = u * total, i = 0;
            while (i < lens.length - 1 && s > lens[i]) s -= lens[i++];
            const p = pointOn(cs[i], lens[i] ? Math.min(1, s / lens[i]) : 0);
            e.setAttribute('cx', p.x);
            e.setAttribute('cy', p.y);
          });
        }
        return false;
      });
    } finally { [...dots.keys()].forEach(clear); }
  });
}
function drawMedia() {
  for (const c of calls) for (const p of c.parts.values()) {
    if (!p.path) continue;
    if (p.why) brokenLine(uptoGate(p.path), 7);
    else if (p.state === 'active') sv('path', { class: 'l-media', d: dCurve(...curves(p.path)), 'stroke-linejoin': 'round' }, linksSvg).style.stroke = c.color;
  }
}
const mmss = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
function renderCallbar() {
  const bar = $('#callbar');
  bar.textContent = '';
  bar.hidden = !calls.length;
  for (const c of calls) {
    const names = [...c.parts].map(([id, p]) => `${node(id)?.name || '…'}${p.state === 'ringing' ? ' (звоним)' : ''}`).join(', ');
    const row = el('div', 'call', `<i></i><span>${c.kind === 'direct' ? '' : 'Группа: '}${esc(names)}<small>комната: ${esc(node(c.host)?.name || '…')}</small></span><b>${c.started ? mmss(c.sec) : ''}</b><button class="more">+ участник</button><button class="end">Завершить</button>`);
    row.style.borderColor = c.color;
    row.querySelector('i').style.background = c.color;
    c.time = row.querySelector('b');
    row.querySelector('.more').onclick = e => {
      const r = e.currentTarget.getBoundingClientRect();
      openMenu(r.left, r.top - 8, invitePage(c));
    };
    row.querySelector('.end').onclick = () => endCall(c);
    bar.appendChild(row);
  }
}
function checkCalls() {
  for (const c of [...calls]) {
    const k = node(c.k);
    if (!k || !node(c.host)) { endCall(c); continue; }
    for (const [id, p] of [...c.parts]) {
      const cl = node(id);
      if (!cl) { c.parts.delete(id); continue; }
      if (p.state !== 'active') continue;
      const why = blockReason(zoneOf(cl), k) || clientBlock(cl);
      if (why) { toast(`${cl.name}: звонок оборвался — ${why}`); leaveCall(c, id); continue; }
      p.path = makePath(cl, k, 'media', { direct: true });
    }
    settle(c);
  }
  renderLinks(); renderCallbar(); renderNodes();
}

/* ───────────── изменения схемы ───────────── */
function reset(next) {
  epoch++;
  calls.length = 0; pending.length = 0;
  bubbles.clear(); $('#bubbles').textContent = ''; fxSvg.textContent = '';
  $('#toast').hidden = true;
  renderCallbar();
  selected = null;
  S = next;
  emptyLog(); render(); fit(); save();
}
function freeSpot(x, y) {
  // с запасом: рядом с сервером встаёт ещё и его прокси
  const busy = p => S.nodes.some(n => Math.abs(n.x - p.x) < 250 && Math.abs(n.y - p.y) < 150);
  for (let r = 0; r < 12; r++) for (let a = 0; a < 8; a++) {
    const p = { x: Math.round(x + Math.cos(a * Math.PI / 4) * r * 135), y: Math.round(y + Math.sin(a * Math.PI / 4) * r * 90) };
    if (!busy(p)) return p;
  }
  return { x, y };
}
const uid = p => p + Math.random().toString(36).slice(2, 7);
const pickName = (pool, used) => pool.find(n => !used.has(n)) || `${pool[0]} ${used.size + 1}`;
function add(type, at, serverId) {
  const r = stage.getBoundingClientRect();
  const centre = at || toWorld(r.left + r.width / 2, r.top + r.height / 2);
  const used = new Set(S.nodes.map(n => n.name).concat(S.zones.map(z => z.name)));
  if (type === 'zone') {
    let n = 2; while (used.has(`Офис ${n}`)) n++;
    S.zones.push(zone(uid('z'), `Офис ${n}`, Math.round(centre.x - 180), Math.round(centre.y - 150), 360, 300));
    return changed();
  }
  const p = at ? { x: Math.round(at.x), y: Math.round(at.y) } : freeSpot(centre.x, centre.y);
  let n;
  const nearest = () => nodesOf('server').sort((a, b) => Math.hypot(a.x - p.x, a.y - p.y) - Math.hypot(b.x - p.x, b.y - p.y))[0];
  if (type === 'server') {
    n = srv(uid('s'), pickName(['Сервер «Кедр»', 'Сервер «Маяк»', 'Сервер «Орбита»', 'Сервер «Гранит»'], used), p.x, p.y);
    for (const c of S.nodes) if (isClient(c) && !node(c.server)) c.server = n.id;
    if (!nodesOf('server').length) n.lk = nodesOf('lk')[0]?.id || null;
    if (nodesOf('server').length) toast('Сервер добавлен. Чтобы люди с него переписывались с другими, нажмите по нему правой кнопкой → «Соединить с сервером».');
  } else if (type === 'lk') {
    n = lkn(uid('k'), p.x, p.y);
    const owner = node(serverId) || nodesOf('server').find(s => !node(s.lk)) || nearest();
    if (owner) owner.lk = n.id;
  } else {
    const home = node(serverId) || (node(selected)?.type === 'server' ? node(selected) : nearest());
    n = cli(uid('c'), type, pickName(['Жанна', 'Илья', 'Кира', 'Лев', 'Мила', 'Олег', 'Рита', 'Тимур', 'Юля', 'Ярослав'], used), home?.id || null, p.x, p.y);
  }
  S.nodes.push(n);
  selected = n.id;
  changed();
}
function remove(id) {
  S.nodes = S.nodes.filter(n => n.id !== id);
  S.links = S.links.filter(l => !l.includes(id));
  for (const n of S.nodes) { if (n.lk === id) n.lk = null; if (n.server === id) n.server = null; }
  if (selected === id) selected = null;
  const c = callOf(id);
  if (c) leaveCall(c, id);
  changed();
}
const toggleLink = (a, b) => { if (linked(a, b)) S.links = S.links.filter(([x, y]) => !((x === a && y === b) || (x === b && y === a))); else S.links.push([a, b]); changed(); };

/* ───────────── меню ───────────── */
/* Одно окошко со страницами: внутрь — по строке со стрелкой, назад — кнопкой сверху или Esc. Страница — функция,
   поэтому после переключателя она перерисовывается с новым состоянием. На узком экране окошко выезжает снизу. */
const menuBox = $('#menu');
let menu = null;

const tiles = list => ({ t: 'tiles', list });
const sec = text => ({ t: 'sec', text });
const row = o => ({ t: 'row', ...o });
const SEP = { t: 'sep' };
const main = o => ({ t: 'main', ...o });

function closeMenu() {
  if (!menu) return;
  const from = menu.from;
  menu = null;
  menuBox.hidden = true;
  menuBox.textContent = '';
  from?.focus?.({ preventScroll: true });
}
function openMenu(x, y, page) {
  closeMenu();
  menu = { x, y, stack: [page], from: document.activeElement };
  menuBox.hidden = false;
  drawMenu();
}
function drawMenu(focusAt = 0) {
  const page = menu.stack[menu.stack.length - 1]();
  if (!page) return closeMenu();
  const scroll = menuBox.querySelector('.pop-body')?.scrollTop || 0;
  const pop = el('div', 'pop');
  pop.setAttribute('role', 'menu');
  const head = el('div', 'pop-top');
  if (menu.stack.length > 1) {
    const back = el('button', 'back', svgIcon('back'));
    back.setAttribute('aria-label', 'Назад');
    back.onclick = () => { menu.stack.pop(); drawMenu(); };
    head.appendChild(back);
  }
  if (page.icon) head.appendChild(el('span', `ava ${page.tone || ''}`, svgIcon(page.icon)));
  head.appendChild(el('div', 'ttl', `<b>${esc(page.title)}</b>${page.sub ? `<small>${esc(page.sub)}</small>` : ''}`));
  pop.appendChild(head);
  const body = el('div', 'pop-body');
  pop.appendChild(body);

  const press = it => {
    if (it.off) return;
    if (it.go) { menu.stack.push(it.go); return drawMenu(); }
    if (it.keep) {
      const at = [...menuBox.querySelectorAll('.pop-body button')].indexOf(document.activeElement);
      it.run();
      return menu && drawMenu(at);
    }
    closeMenu();
    it.run();
  };
  const button = (it, cls, html) => {
    const b = el('button', cls, html);
    b.setAttribute('role', it.toggle !== undefined ? 'menuitemcheckbox' : 'menuitem');
    if (it.toggle !== undefined) b.setAttribute('aria-checked', String(!!it.toggle));
    if (it.check !== undefined) b.setAttribute('aria-pressed', String(!!it.check));
    if (it.off) b.setAttribute('aria-disabled', 'true');
    if (it.go) b.dataset.go = '1';
    b.onclick = () => press(it);
    return b;
  };
  for (const it of page.items) {
    if (it.t === 'sep') body.appendChild(el('hr'));
    else if (it.t === 'sec') body.appendChild(el('div', 'sec', esc(it.text)));
    else if (it.t === 'main') body.appendChild(button(it, 'main-btn', esc(it.label)));
    else if (it.t === 'tiles') {
      const grid = el('div', 'tiles');
      for (const t of it.list) {
        const b = button(t, 'tile' + (t.tone ? ' ' + t.tone : ''), `${svgIcon(t.icon)}<span>${esc(t.label)}</span>`);
        if (t.hint) b.title = t.hint;
        grid.appendChild(b);
      }
      body.appendChild(grid);
    } else {
      const lead = it.avatar ? `<span class="ava client">${esc([...it.avatar[0]][0] || '')}<i class="ava-kind">${svgIcon(it.avatar[1])}</i></span>` : it.icon ? `<span class="ico">${svgIcon(it.icon)}</span>` : '';
      const tail = it.toggle !== undefined ? '<i class="sw"></i>' : it.check !== undefined ? '<i class="box"></i>' : it.radio !== undefined ? `<i class="rad${it.radio ? ' on' : ''}"></i>` : it.go ? `<i class="chev">${svgIcon('chev')}</i>` : '';
      body.appendChild(button(it, `mrow${it.danger ? ' danger' : ''}`, `${lead}<span class="t">${esc(it.label)}${it.sub ? `<small>${esc(it.sub)}</small>` : ''}</span>${it.dot ? `<i class="st ${it.dot}"></i>` : ''}${tail}`));
    }
  }
  menuBox.replaceChildren(pop);
  body.scrollTop = scroll;
  if (matchMedia('(max-width:700px)').matches) pop.classList.add('sheet');
  else {
    pop.style.left = clamp(menu.x, 8, Math.max(8, innerWidth - pop.offsetWidth - 8)) + 'px';
    pop.style.top = clamp(menu.y, 8, Math.max(8, innerHeight - pop.offsetHeight - 8)) + 'px';
  }
  const list = [...body.querySelectorAll('button')];
  (list[focusAt] || list[0] || head.querySelector('button'))?.focus({ preventScroll: true });
}
addEventListener('pointerdown', e => { if (menu && !menuBox.contains(e.target)) closeMenu(); }, true);
addEventListener('keydown', e => {
  if (!menu) return;
  const back = () => { if (menu.stack.length > 1) { menu.stack.pop(); drawMenu(); } else closeMenu(); };
  if (e.key === 'Escape') { e.preventDefault(); return back(); }
  if (!menuBox.contains(document.activeElement)) return;
  const list = [...menuBox.querySelectorAll('button:not(.back)')], i = list.indexOf(document.activeElement);
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); list[(i + (e.key === 'ArrowDown' ? 1 : -1) + list.length) % list.length]?.focus(); }
  else if (e.key === 'ArrowRight' && document.activeElement.dataset.go) { e.preventDefault(); document.activeElement.click(); }
  else if (e.key === 'ArrowLeft' && menu.stack.length > 1) { e.preventDefault(); back(); }
});

/* ── страницы меню ── */
const where = c => (zoneOf(c) ? zoneOf(c).name : 'интернет');
const stateOf = c => (clientBlock(c) ? 'off' : c.open ? 'on' : 'sleep');
const clientRow = (B, o) => row({ avatar: [B.name, B.type], label: B.name, dot: stateOf(B), sub: `${KIND[B.type]} · ${node(B.server)?.name || 'без сервера'} · ${callOf(B.id) ? 'в звонке' : clientBlock(B) ? 'нет связи' : B.open ? where(B) : 'приложение закрыто'}`, ...o });
const nobody = text => row({ label: text, off: true });

const recipientsPage = (kind, id) => () => {
  const A = node(id);
  if (!A) return null;
  const others = S.nodes.filter(n => isClient(n) && n.id !== id);
  const items = [];
  if (!others.length) items.push(nobody('Некому: добавьте ещё одного клиента'));
  else if (kind === 'text' || kind === 'file') items.push(row({ icon: 'users', label: 'Всем в общей группе', sub: `получателей: ${others.length}`, run: () => send(kind, id, 'all') }), SEP);
  for (const B of others) {
    const cross = kind === 'secret' && B.server !== A.server;
    items.push(clientRow(B, { off: cross, ...(cross ? { sub: 'секретные чаты — внутри одного сервера' } : {}), run: () => (kind === 'call' ? startCall(id, [B.id]) : send(kind, id, B.id)) }));
  }
  const title = { text: 'Сообщение', file: 'Файл', secret: 'Секретное сообщение', call: 'Видеозвонок' }[kind];
  return { icon: { text: 'msg', file: 'file', secret: 'lock', call: 'video' }[kind], title, sub: `от кого: ${A.name} · кому?`, items };
};
function groupPage(id) {
  const picked = new Set();
  return () => {
    const others = S.nodes.filter(n => isClient(n) && n.id !== id);
    const items = others.map(B => clientRow(B, { check: picked.has(B.id), keep: true, run: () => (picked.has(B.id) ? picked.delete(B.id) : picked.add(B.id)) }));
    if (others.length < 2) return { icon: 'users', title: 'Групповой звонок', items: [nobody('Нужно хотя бы двое собеседников')] };
    items.push(SEP, row({ icon: 'check', label: 'Отметить всех свободных', keep: true, run: () => others.filter(B => !callOf(B.id)).forEach(B => picked.add(B.id)) }),
      main({ label: picked.size < 2 ? 'Отметьте двоих или больше' : `Позвонить: ${picked.size}`, off: picked.size < 2, run: () => startCall(id, [...picked]) }));
    return { icon: 'users', title: 'Групповой звонок', sub: `начинает ${node(id)?.name || ''}`, items };
  };
}
const invitePage = c => () => {
  const list = S.nodes.filter(n => isClient(n) && !c.parts.has(n.id));
  return { icon: 'users', title: 'Добавить в звонок', sub: nameList([...c.parts.keys()]), items: list.length ? list.map(n => clientRow(n, { off: !!callOf(n.id), run: () => addToCall(c, n.id) })) : [nobody('Все уже в звонке')] };
};
const joinPage = id => () => ({ icon: 'video', title: 'Присоединить к звонку', sub: node(id)?.name, items: calls.map(q => row({ icon: 'video', label: nameList([...q.parts.keys()]), sub: q.kind === 'direct' ? 'звонок двоих' : 'групповой', run: () => addToCall(q, id) })) });
const accountPage = id => () => {
  const n = node(id);
  return n && { icon: 'server', tone: 'server', title: 'Учётная запись', sub: `на каком сервере ${n.name}`, items: nodesOf('server').length ? nodesOf('server').map(s => row({ icon: 'server', label: s.name, radio: n.server === s.id, keep: true, run: () => { n.server = s.id; changed(); } })) : [nobody('Серверов на схеме нет')] };
};

const clientPage = id => () => {
  const n = node(id);
  if (!n) return null;
  const c = callOf(id);
  const items = [
    tiles([
      { icon: 'msg', label: 'Сообщение', go: recipientsPage('text', id) },
      { icon: 'file', label: 'Файл', go: recipientsPage('file', id) },
      { icon: 'lock', label: 'Секретно', go: recipientsPage('secret', id), off: n.type !== 'desktop', hint: n.type !== 'desktop' ? 'Секретный чат начинается в приложении на компьютере' : '' },
      ...(c ? [] : [{ icon: 'video', label: 'Звонок', tone: 'media', go: recipientsPage('call', id) }, { icon: 'users', label: 'Группа', tone: 'media', go: groupPage(id) }]),
    ]),
  ];
  if (c) items.push(sec('Идёт звонок'),
    row({ icon: 'users', label: 'Добавить в звонок', go: invitePage(c) }),
    row({ icon: 'hangup', label: c.kind === 'direct' ? 'Завершить звонок' : 'Выйти из звонка', sub: c.kind === 'direct' ? '' : 'остальные продолжат', danger: true, run: () => leaveCall(c, id) }));
  else if (calls.length) items.push(row({ icon: 'video', label: 'Присоединить к идущему', sub: `звонков на схеме: ${calls.length}`, go: joinPage(id) }));
  items.push(sec('Устройство'),
    row({ icon: 'power', label: 'Приложение открыто', toggle: n.open, keep: true, run: () => { n.open = !n.open; changed(); } }),
    row({ icon: 'server', label: 'Учётная запись', sub: node(n.server)?.name || 'сервер не выбран', go: accountPage(id) }),
    SEP, row({ icon: 'trash', label: 'Удалить со схемы', danger: true, run: () => remove(id) }));
  return { icon: n.type, tone: 'client', title: n.name, sub: `${KIND[n.type]} · ${where(n)}${clientBlock(n) ? ' · нет связи' : ''}`, items };
};

const linksPage = id => () => {
  const n = node(id), others = nodesOf('server').filter(s => s.id !== id);
  return n && { icon: 'link', title: 'Соединения', sub: `туннели сервера ${n.name}`, items: others.length ? others.map(s => row({ icon: 'server', label: s.name, sub: linked(id, s.id) ? (linkInfo(id, s.id).broken ? 'нет связи: никто не дотягивается' : 'туннель /fed') : 'не соединён', toggle: linked(id, s.id), keep: true, run: () => toggleLink(id, s.id) })) : [nobody('Других серверов нет')] };
};
const lkPickPage = id => () => {
  const n = node(id);
  if (!n) return null;
  return { icon: 'lk', tone: 'lk', title: 'Сервер звонков', sub: `настройка у ${n.name}`, items: [
    ...nodesOf('lk').map((k, i) => row({ icon: 'lk', label: `${k.name} ${nodesOf('lk').length > 1 ? i + 1 : ''}`.trim(), sub: nodeSub(k), radio: n.lk === k.id, keep: true, run: () => { n.lk = k.id; changed(); } })),
    row({ icon: 'hangup', label: 'Без своего', sub: 'свои не смогут звонить друг другу напрямую', radio: !node(n.lk), keep: true, run: () => { n.lk = null; changed(); } }),
    SEP, row({ icon: 'plus', label: 'Поставить новый', run: () => { n.lk = null; add('lk', null, id); } }),
  ] };
};
const allowPage = id => () => {
  const n = node(id);
  if (!n) return null;
  const list = allowList(n);
  return { icon: 'shield', title: 'Пускаем к себе', sub: 'кто может звонить через наш сервер звонков', items: list.length ? list.map(({ o, on, via }) => row({ icon: 'server', label: o.name, sub: via ? `через ${via}, по общему пространству` : 'соединён напрямую', toggle: on, keep: true, run: () => setAllow(n, o, !on) })) : [nobody('Соединённых серверов нет')] };
};
const serverPage = id => () => {
  const n = node(id);
  if (!n) return null;
  const links = nodesOf('server').filter(s => linked(id, s.id)).length, allow = allowList(n);
  return { icon: 'server', tone: 'server', title: n.name, sub: nodeSub(n), items: [
    sec('Добавить сюда клиента'),
    tiles(Object.keys(KIND).map(k => ({ icon: k, label: k === 'desktop' ? 'Компьютер' : k === 'web' ? 'Браузер' : 'Телефон', run: () => add(k, null, id) }))),
    sec('Связи'),
    row({ icon: 'link', label: 'Соединения', sub: links ? `туннелей: ${links}` : 'не соединён ни с кем', go: linksPage(id) }),
    row({ icon: 'lk', label: 'Сервер звонков', sub: node(n.lk) ? nodeSub(node(n.lk)) : 'без своего', go: lkPickPage(id) }),
    row({ icon: 'shield', label: 'Пускаем к себе', sub: allow.length ? `${allow.filter(a => a.on).length} из ${allow.length}` : 'некого', go: allowPage(id) }),
    sec('Сеть'),
    row({ icon: 'lock', label: 'Прокси с HTTPS', toggle: n.proxy, keep: true, run: () => { n.proxy = !n.proxy; changed(); } }),
    ...(zoneOf(n) ? [row({ icon: 'web', label: 'Открыт из интернета', sub: 'проброс порта на роутере', toggle: n.exposed, keep: true, run: () => { n.exposed = !n.exposed; changed(); } })] : []),
    row({ icon: 'users', label: 'В общем пространстве', sub: 'связь с серверами через соседа', toggle: n.space !== false, keep: true, run: () => { n.space = n.space === false; changed(); } }),
    SEP, row({ icon: 'trash', label: 'Удалить со схемы', danger: true, run: () => remove(id) }),
  ] };
};
const lkPage = id => () => {
  const n = node(id);
  if (!n) return null;
  const mode = (m, label, sub) => row({ icon: m === 'lan' ? 'office' : m === 'wss' ? 'lock' : 'link', label, sub, radio: n.mode === m, keep: true, run: () => { n.mode = m; changed(); } });
  return { icon: 'lk', tone: 'lk', title: n.name, sub: nodeSub(n), items: [
    sec('Режим'), mode('lan', 'Локальная сеть', 'ws:// без сертификата'), mode('wss', 'Свой сертификат', 'wss:// выпускается на самом сервере'), mode('proxy', 'За обратным прокси', 'wss:// ведёт ваш прокси'),
    sec('Кому служит'),
    ...nodesOf('server').map(s => row({ icon: 'server', label: s.name, toggle: s.lk === id, keep: true, run: () => { s.lk = s.lk === id ? null : id; changed(); } })),
    ...(zoneOf(n) ? [SEP, row({ icon: 'web', label: 'Открыт из интернета', toggle: n.exposed, keep: true, run: () => { n.exposed = !n.exposed; changed(); } })] : []),
    SEP, row({ icon: 'trash', label: 'Удалить со схемы', danger: true, run: () => remove(id) }),
  ] };
};
const addTiles = (at, withZone = true) => [
  sec('Инфраструктура'),
  tiles([{ icon: 'server', label: 'Сервер', tone: 'server', run: () => add('server', at) }, { icon: 'lk', label: 'Сервер звонков', tone: 'media', run: () => add('lk', at) }, ...(withZone ? [{ icon: 'office', label: 'Офис', run: () => add('zone', at) }] : [])]),
  sec('Люди'),
  tiles([{ icon: 'desktop', label: 'Компьютер', run: () => add('desktop', at) }, { icon: 'web', label: 'Браузер', run: () => add('web', at) }, { icon: 'phone', label: 'Телефон', run: () => add('phone', at) }]),
];
const canvasPage = at => () => ({ icon: 'plus', title: 'Добавить на схему', sub: 'встанет здесь', items: addTiles(at) });
const zonePage = (zid, at) => () => {
  const z = S.zones.find(q => q.id === zid);
  return z && { icon: 'office', title: z.name, sub: 'локальная сеть за роутером', items: [
    ...addTiles(at, false), SEP,
    row({ icon: 'web', label: 'Выход в интернет', toggle: z.net, keep: true, run: () => { z.net = !z.net; changed(); } }),
    row({ icon: 'trash', label: 'Убрать офис', sub: 'устройства окажутся в интернете', danger: true, run: () => { S.zones = S.zones.filter(q => q !== z); changed(); } }),
  ] };
};
const pageFor = n => (isClient(n) ? clientPage(n.id) : n.type === 'server' ? serverPage(n.id) : lkPage(n.id));
function nodeMenu(n, x, y) { select(n.id); openMenu(x, y, pageFor(n)); }

/* ───────────── свойства выбранного ───────────── */
function select(id) {
  selected = id;
  for (const [k, e] of nodeEls) e.classList.toggle('sel', k === id);
  renderInspector();
}
function renderInspector() {
  const box = $('#inspector'), n = node(selected);
  if (box.contains(document.activeElement) && document.activeElement.type === 'text') return;
  box.hidden = !n;
  box.textContent = '';
  if (!n) return;
  box.innerHTML = `<h3><span>${esc(n.name)}</span><button>Закрыть</button></h3><p class="sub">${esc(nodeSub(n))} · ${esc(where(n))}</p>`;
  box.querySelector('h3 button').onclick = () => select(null);
  const field = (label, input) => { const f = el('label', 'field', `<span>${esc(label)}</span>`); f.appendChild(input); box.appendChild(f); return input; };
  const check = (label, value, set) => { const i = el('input'); i.type = 'checkbox'; i.checked = value; i.onchange = () => { set(i.checked); changed(); }; return field(label, i); };
  const choose = (label, value, options, set) => {
    const s = el('select', '', options.map(([v, t]) => `<option value="${esc(v)}"${v === value ? ' selected' : ''}>${esc(t)}</option>`).join(''));
    s.onchange = () => { set(s.value); changed(); };
    return field(label, s);
  };
  const note = (cls, text) => box.appendChild(el('p', cls, esc(text)));
  const name = el('input'); name.type = 'text'; name.value = n.name; name.maxLength = 24;
  name.onchange = () => { n.name = name.value.trim() || n.name; name.blur(); changed(); };
  field('Название', name);
  if (isClient(n)) {
    choose('Сервер', n.server || '', [['', '—'], ...nodesOf('server').map(s => [s.id, s.name])], v => { n.server = v || null; });
    check('Приложение открыто', n.open, v => { n.open = v; });
    const why = clientBlock(n);
    if (why) note('why', 'Нет связи: ' + why);
    else if (node(n.server) && !node(n.server).proxy) note('warn', n.type === 'desktop' ? 'Переписка идёт без шифрования.' : 'Без HTTPS: переписка открыта, нет уведомлений и звонков.');
  } else if (n.type === 'server') {
    check('Прокси с HTTPS', n.proxy, v => { n.proxy = v; });
    if (zoneOf(n)) check('Открыт из интернета', n.exposed, v => { n.exposed = v; });
    choose('Сервер звонков', n.lk || '', [['', 'без своего'], ...nodesOf('lk').map((k, i) => [k.id, `${k.name} ${i + 1}`])], v => { n.lk = v || null; });
    check('В общем пространстве', n.space !== false, v => { n.space = v; });
    const guests = allowList(n);
    if (guests.length) {
      const st = el('div', 'stack', '<span>Пускаем к себе</span>');
      for (const { o, on, via } of guests) {
        const l = el('label', '', `<input type="checkbox"${on ? ' checked' : ''}><span>${esc(o.name)}${via ? ` <small>через «${esc(via)}»</small>` : ''}</span>`);
        l.querySelector('input').onchange = e => setAllow(n, o, e.target.checked);
        st.appendChild(l);
      }
      box.appendChild(st);
    }
    const others = nodesOf('server').filter(s => s.id !== n.id);
    if (others.length) {
      const st = el('div', 'stack', '<span>Туннели с серверами</span>');
      for (const s of others) {
        const l = el('label', '', `<input type="checkbox"${linked(n.id, s.id) ? ' checked' : ''}><span>${esc(s.name)}</span>`);
        l.querySelector('input').onchange = () => toggleLink(n.id, s.id);
        st.appendChild(l);
      }
      box.appendChild(st);
      for (const s of others) if (linked(n.id, s.id)) {
        const i = linkInfo(n.id, s.id);
        if (i.broken) note('why', `${s.name}: нет связи, ни один не дотягивается до другого. Откройте один из серверов из интернета.`);
        else note('sub', `Туннель открывает ${i.dialer.name}, принимает ${i.target.name}.`);
      }
    }
    if (!n.proxy) note('warn', 'Без HTTPS: переписка открыта в сети, нет уведомлений, браузер и телефон не могут звонить.');
  } else {
    choose('Режим', n.mode, [['lan', 'локальная сеть (ws)'], ['wss', 'свой сертификат'], ['proxy', 'за прокси']], v => { n.mode = v; });
    if (zoneOf(n)) check('Открыт из интернета', n.exposed, v => { n.exposed = v; });
    note('sub', 'Несёт только звук и видео. Переписка через него не идёт.');
  }
  const btns = el('div', 'btns');
  if (isClient(n)) {
    const b = el('button', 'primary', 'Отправить или позвонить');
    b.onclick = () => { const r = b.getBoundingClientRect(); openMenu(r.left, r.bottom + 4, clientPage(n.id)); };
    btns.appendChild(b);
  }
  const d = el('button', 'danger', 'Удалить');
  d.onclick = () => remove(n.id);
  btns.appendChild(d);
  box.appendChild(btns);
}

/* ───────────── мышь и касания ───────────── */
let drag = null, longPress = null;
const pointers = new Map();
stage.addEventListener('pointerdown', e => {
  if (e.button !== 0 || e.target.closest('.zoom,.callbar,.bubble,.hint,.toast,.empty-card')) return;
  // иначе перетаскивание выделяет подписи на поле и в боковой панели
  e.preventDefault();
  if (document.activeElement?.matches?.('input,select')) document.activeElement.blur();
  getSelection()?.removeAllRanges();
  pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  const nodeEl = e.target.closest('.pg-node'), head = e.target.closest('.zone-head'), grip = e.target.closest('.grip');
  const start = { sx: e.clientX, sy: e.clientY, moved: false, id: e.pointerId };
  if (pointers.size === 2) { clearTimeout(longPress); const [a, b] = [...pointers.values()]; drag = { pinch: Math.hypot(a.x - b.x, a.y - b.y), k: view.k }; return; }
  if (nodeEl) {
    const n = node(nodeEl.dataset.id);
    drag = { ...start, kind: 'node', n, x: n.x, y: n.y };
  } else if (head || grip) {
    const z = S.zones.find(q => q.id === e.target.closest('.zone').dataset.zone);
    drag = { ...start, kind: grip ? 'size' : 'zone', z, x: z.x, y: z.y, w: z.w, h: z.h, inner: S.nodes.filter(n => zoneOf(n) === z).map(n => ({ n, x: n.x, y: n.y })) };
  } else if (e.target.closest('.push')) drag = { ...start, kind: 'push', x: S.push.x, y: S.push.y };
  else drag = { ...start, kind: 'pan', x: view.x, y: view.y };
  stage.setPointerCapture(e.pointerId);
  if (e.pointerType === 'touch') {
    const at = { x: e.clientX, y: e.clientY }, target = e.target;
    longPress = setTimeout(() => { drag = null; contextAt(target, at.x, at.y); }, 550);
  }
});
stage.addEventListener('pointermove', e => {
  if (!pointers.has(e.pointerId)) return;
  pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
  if (!drag) return;
  if (drag.pinch) {
    const [a, b] = [...pointers.values()];
    if (b) zoomAt((a.x + b.x) / 2, (a.y + b.y) / 2, drag.k * Math.hypot(a.x - b.x, a.y - b.y) / drag.pinch);
    return;
  }
  const dx = e.clientX - drag.sx, dy = e.clientY - drag.sy;
  if (!drag.moved && Math.hypot(dx, dy) < 5) return;
  drag.moved = true;
  clearTimeout(longPress);
  const wx = dx / view.k, wy = dy / view.k;
  if (drag.kind === 'pan') { view.x = drag.x + dx; view.y = drag.y + dy; stage.classList.add('panning'); applyView(); return; }
  if (drag.kind === 'node') { drag.n.x = Math.round(drag.x + wx); drag.n.y = Math.round(drag.y + wy); }
  if (drag.kind === 'push') { S.push.x = Math.round(drag.x + wx); S.push.y = Math.round(drag.y + wy); }
  if (drag.kind === 'zone') { drag.z.x = drag.x + wx; drag.z.y = drag.y + wy; for (const i of drag.inner) { i.n.x = i.x + wx; i.n.y = i.y + wy; } }
  if (drag.kind === 'size') { drag.z.w = Math.max(230, drag.w + wx); drag.z.h = Math.max(180, drag.h + wy); }
  renderZones(); renderNodes(); renderLinks(); placeBubbles();
});
const up = e => {
  clearTimeout(longPress);
  pointers.delete(e.pointerId);
  stage.classList.remove('panning');
  const d = drag;
  drag = pointers.size ? drag : null;
  if (!d || d.pinch) return;
  if (!d.moved) {
    if (d.kind === 'node') select(d.n.id);
    else if (d.kind === 'pan') select(null);
  } else if (d.kind !== 'pan') changed();
};
stage.addEventListener('pointerup', up);
stage.addEventListener('pointercancel', up);
function contextAt(target, x, y) {
  const n = target.closest?.('.pg-node'), z = target.closest?.('.zone'), at = toWorld(x, y);
  if (n) return nodeMenu(node(n.dataset.id), x, y);
  if (z) return openMenu(x, y, zonePage(z.dataset.zone, at));
  openMenu(x, y, canvasPage(at));
}
stage.addEventListener('contextmenu', e => {
  if (e.target.closest('.zoom,.callbar,.empty-card')) return;
  e.preventDefault();
  clearTimeout(longPress);
  drag = null; pointers.clear();
  contextAt(e.target, e.clientX, e.clientY);
});
stage.addEventListener('keydown', e => {
  const t = e.target.closest('.pg-node');
  if (!t || (e.key !== 'Enter' && e.key !== ' ')) return;
  e.preventDefault();
  const r = t.getBoundingClientRect();
  nodeMenu(node(t.dataset.id), r.right, r.top);
});
function zoomAt(cx, cy, k) {
  const r = stage.getBoundingClientRect(), x = cx - r.left, y = cy - r.top;
  k = clamp(k, .3, 2);
  view.x = x - (x - view.x) * k / view.k;
  view.y = y - (y - view.y) * k / view.k;
  view.k = k;
  applyView();
}
stage.addEventListener('wheel', e => {
  e.preventDefault();
  closeMenu();
  zoomAt(e.clientX, e.clientY, view.k * Math.exp(-e.deltaY * (e.ctrlKey ? .01 : .0014)));
}, { passive: false });

const zoomMid = f => { const r = stage.getBoundingClientRect(); zoomAt(r.left + r.width / 2, r.top + r.height / 2, view.k * f); };
$('#zin').onclick = () => zoomMid(1.2);
$('#zout').onclick = () => zoomMid(1 / 1.2);
$('#zfit').onclick = fit;
const markScene = () => document.querySelectorAll('#scenarios button').forEach(b => b.classList.toggle('on', b.dataset.s === sceneName));
$('#scenarios').addEventListener('click', e => {
  const s = e.target.dataset.s;
  if (!s) return;
  sceneName = s; markScene(); reset(SCENES[s]());
});
$('#pause').onclick = e => {
  clock.paused = !clock.paused;
  e.target.textContent = clock.paused ? 'Дальше' : 'Пауза';
  e.target.setAttribute('aria-pressed', String(clock.paused));
  document.body.classList.toggle('paused', clock.paused);
};
$('#speed').addEventListener('click', e => {
  if (!e.target.dataset.v) return;
  clock.speed = Number(e.target.dataset.v);
  e.currentTarget.querySelectorAll('button').forEach(b => b.classList.toggle('on', b === e.target));
});
$('#clearlog').onclick = emptyLog;
// боковую панель можно убрать: поле шире, а новое в маршруте видно точкой на кнопке
const app = $('.pg'), sideBtn = $('#side');
function setSide(open) {
  const before = stage.clientWidth;
  app.classList.toggle('no-side', !open);
  sideBtn.setAttribute('aria-pressed', String(open));
  if (open) sideBtn.classList.remove('has-new');
  view.x += (stage.clientWidth - before) / 2;
  applyView();
  try { localStorage.setItem('playground-side', open ? '1' : '0'); } catch { /* не страшно */ }
}
sideBtn.onclick = () => setSide(app.classList.contains('no-side'));
// окно с обозначениями
const legend = $('#legend');
let legendFrom = null;
function setLegend(open) {
  if (open) legendFrom = document.activeElement;
  legend.hidden = !open;
  if (open) legend.querySelector('button').focus(); else legendFrom?.focus?.();
}
$('#help').onclick = () => setLegend(true);
legend.addEventListener('click', e => { if (e.target === legend || e.target.closest('.close')) setLegend(false); });
addEventListener('keydown', e => {
  if (legend.hidden) return;
  if (e.key === 'Escape') setLegend(false);
  else if (e.key === 'Tab') { e.preventDefault(); legend.querySelector('button').focus(); }
});
$('#empty-add').onclick = () => {
  const r = stage.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
  openMenu(x - 150, y - 40, canvasPage());
};
let resizeTimer;
addEventListener('resize', () => { closeMenu(); clearTimeout(resizeTimer); resizeTimer = setTimeout(fit, 150); });

markScene();
emptyLog();
try { if (localStorage.getItem('playground-side') === '0') { app.classList.add('no-side'); sideBtn.setAttribute('aria-pressed', 'false'); } } catch { /* хранилище закрыто */ }
render();
fit();
document.fonts?.ready.then(() => render());
