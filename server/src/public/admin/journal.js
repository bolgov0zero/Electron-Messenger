// Общий вид журналов: слева дни и типы записей, сверху поиск с подсветкой и переходом по найденному, период и порядок.
// Им рисуются аудит-лог (страница) и журнал клиента (окно). Всё считается на месте, по уже загруженным записям.
// Запись: { id, ts (мс), cat, level: '' | 'ok' | 'warn' | 'risk' | 'alarm', who, … } — остальное читает само окно.
const JN = {};   // имя вида -> состояние

const JN_ALERT = r => r.level === 'risk' || r.level === 'alarm';
const jnIs = (s, r, cat) => (s.cfg.is ? s.cfg.is(r, cat) : r.cat === cat);
const jnDayKey = ts => { const d = new Date(ts); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const jnToday = (back = 0) => { const d = new Date(); d.setDate(d.getDate() - back); return jnDayKey(d.getTime()); };
function jnDayName(key) {
  const [y, m, d] = key.split('-').map(Number), date = new Date(y, m - 1, d);
  const text = date.toLocaleDateString('ru-RU', y === new Date().getFullYear() ? { day: 'numeric', month: 'long' } : { day: 'numeric', month: 'long', year: 'numeric' });
  return key === jnToday() ? 'Сегодня, ' + text : key === jnToday(1) ? 'Вчера, ' + text : text;
}

/* cfg: cats {ключ: [название, цвет]}, catTitle, week: [дней, подпись], placeholder, empty,
   row(r, mark, open) → содержимое строки, hidden(r) → текст, свёрнутый в строке (найденное в нём раскрывает запись),
   who(r) → ключ для списка «Кто» (если нужен), whoLabel(key, sample) → разметка пункта, foot() → подпись под списком */
function jnMount(name, root, cfg) {
  const was = JN[name];
  const s = JN[name] = {
    name, root, cfg, rows: was?.rows || [], range: was?.range || 'all', from: was?.from || jnToday(cfg.week[0] - 1), to: was?.to || jnToday(),
    order: was?.order || 'new', cat: was?.cat || null, who: was?.who || null, day: was?.day || null, q: was?.q || '', cur: 0, open: was?.open || new Set(), hits: [],
  };
  const a = v => esc(JSON.stringify(v));
  const seg = (kind, items, on) => `<div class="jn-seg" data-seg="${kind}">${items.map(([v, t]) => `<button type="button" aria-pressed="${v === on}" data-on-click="jnSeg" data-a-click="${a([name, kind, v, '__this'])}">${t}</button>`).join('')}</div>`;
  root.innerHTML = `<div class="jn" data-jn="${name}">
    <div class="jn-tools">
      <label class="jn-search">${UX_I.search}<input type="text" value="${esc(s.q)}" placeholder="${esc(cfg.placeholder)}" autocomplete="off" spellcheck="false"
        data-on-input="jnSearch" data-a-input="${a([name, '__value'])}" data-on-keydown="jnKey" data-a-keydown="${a([name, '__event'])}"><span class="jn-count"></span>
        <button type="button" title="Предыдущее (Shift+Enter)" aria-label="Предыдущее" data-on-click="jnStep" data-a-click="${a([name, -1])}">↑</button>
        <button type="button" title="Следующее (Enter)" aria-label="Следующее" data-on-click="jnStep" data-a-click="${a([name, 1])}">↓</button>
        <button type="button" title="Очистить (Esc)" aria-label="Очистить поиск" data-on-click="jnClear" data-a-click="${a([name])}">✕</button></label>
      ${seg('range', [['all', 'Всё время'], ['today', 'Сегодня'], ['yesterday', 'Вчера'], ['week', cfg.week[1]], ['custom', 'Даты…']], s.range)}
      <span class="jn-dates" ${s.range === 'custom' ? '' : 'hidden'}><input type="date" value="${s.from}" aria-label="С какого дня" data-on-change="jnDate" data-a-change="${a([name, 'from', '__value'])}">
        — <input type="date" value="${s.to}" aria-label="По какой день" data-on-change="jnDate" data-a-change="${a([name, 'to', '__value'])}"></span>
      ${seg('order', [['new', 'Сначала новые'], ['old', 'Сначала старые']], s.order)}
    </div>
    <div class="jn-body"><aside class="jn-side"></aside><div class="jn-list"></div></div>
    <div class="jn-foot"><span class="jn-shown"></span><span class="jn-sp"></span><span class="jn-hint">Enter / Shift+Enter — по найденному</span></div>
  </div>`;
  jnDraw(name);
}

function jnSetRows(name, rows) { const s = JN[name]; if (!s) return; s.rows = rows; if (s.root.isConnected) jnDraw(name, true); }

function jnInRange(s, r) {
  const day = jnDayKey(r.ts);
  if (s.day) return day === s.day;
  if (s.range === 'today') return day === jnToday();
  if (s.range === 'yesterday') return day === jnToday(1);
  if (s.range === 'week') return day >= jnToday(s.cfg.week[0] - 1);
  if (s.range === 'custom') return (!s.from || day >= s.from) && (!s.to || day <= s.to);
  return true;
}
// Записи, прошедшие отбор, в выбранном порядке — они же уходят в «Скачать»
function jnRows(name) {
  const s = JN[name];
  const rows = s.rows.filter(r => jnInRange(s, r) && (!s.cat || jnIs(s, r, s.cat)) && (!s.who || s.cfg.who(r) === s.who));
  rows.sort((a, b) => a.ts - b.ts || a.id - b.id);
  return s.order === 'new' ? rows.reverse() : rows;
}

// Подсветка найденного: принимает обычный текст, отдаёт безопасную разметку
function jnMark(q, text) {
  const value = String(text ?? '');
  if (!q) return esc(value);
  const low = value.toLowerCase(), find = q.toLowerCase();
  let out = '', from = 0;
  for (let i = low.indexOf(find); i >= 0; i = low.indexOf(find, from)) {
    out += esc(value.slice(from, i)) + '<mark>' + esc(value.slice(i, i + find.length)) + '</mark>';
    from = i + find.length;
  }
  return out + esc(value.slice(from));
}

function jnSide(s) {
  const a = v => esc(JSON.stringify(v));
  const btn = (kind, value, on, mid, n, bad) => `<button type="button" class="${on ? 'on' : ''}" aria-pressed="${on}" data-on-click="jnPick" data-a-click="${a([s.name, kind, value])}">${mid}${bad ? `<span class="jn-err">${bad}</span>` : ''}<span class="jn-n">${n}</span></button>`;
  const days = new Map();
  for (const r of s.rows) { const k = jnDayKey(r.ts), d = days.get(k) || [0, 0]; d[0]++; if (JN_ALERT(r)) d[1]++; days.set(k, d); }
  const inRange = s.rows.filter(r => jnInRange(s, r));
  const count = (list, f) => list.reduce((n, r) => n + (f(r) ? 1 : 0), 0);
  let html = '<div class="jn-grp"><h3>Дни</h3>' + btn('day', null, !s.day, '<span class="jn-t">Все дни</span>', s.rows.length) +
    [...days].sort((x, y) => y[0].localeCompare(x[0])).map(([k, [n, bad]]) => btn('day', k, s.day === k, `<span class="jn-t">${jnDayName(k).replace(/^(Сегодня|Вчера),.*/, '$1')}</span>`, n, bad)).join('') + '</div>';
  html += `<div class="jn-grp"><h3>${s.cfg.catTitle}</h3>` + btn('cat', null, !s.cat, '<i style="background:var(--text2)"></i><span class="jn-t">Всё</span>', inRange.length) +
    Object.entries(s.cfg.cats).map(([k, [title, color]]) => btn('cat', k, s.cat === k, `<i style="background:${color}"></i><span class="jn-t">${title}</span>`, count(inRange, r => jnIs(s, r, k)))).join('') + '</div>';
  if (s.cfg.who) {
    const people = new Map();
    for (const r of s.rows) { const k = s.cfg.who(r); if (!people.has(k)) people.set(k, r); }
    html += '<div class="jn-grp"><h3>Кто</h3>' + btn('who', null, !s.who, '<span class="jn-t">Все</span>', inRange.length) +
      [...people].map(([k, sample]) => [k, sample, count(inRange, r => s.cfg.who(r) === k)]).sort((x, y) => y[2] - x[2])
        .map(([k, sample, n]) => btn('who', k, s.who === k, s.cfg.whoLabel(k, sample), n)).join('') + '</div>';
  }
  return html;
}

function jnDraw(name, keep) {
  const s = JN[name];
  if (!s || !s.root.isConnected) return;
  const q = s.q.trim(), list = s.root.querySelector('.jn-list'), side = s.root.querySelector('.jn-side');
  const rows = jnRows(name), perDay = new Map();
  for (const r of rows) { const k = jnDayKey(r.ts), d = perDay.get(k) || [0, 0]; d[0]++; if (JN_ALERT(r)) d[1]++; perDay.set(k, d); }
  const sideTop = side.scrollTop, top = list.scrollTop;
  side.innerHTML = jnSide(s);
  side.scrollTop = sideTop;
  const mark = text => jnMark(q, text);
  let html = '', prev = '';
  for (const r of rows) {
    const day = jnDayKey(r.ts);
    if (day !== prev) {
      prev = day;
      const [n, bad] = perDay.get(day);
      html += `<div class="jn-day">${jnDayName(day)}<small>${n} ${uxPlural(n, 'запись', 'записи', 'записей')}</small>${bad ? `<small class="bad">${s.cfg.alertLabel}: ${bad}</small>` : ''}</div>`;
    }
    const hidden = q && s.cfg.hidden?.(r);
    const open = s.open.has(r.id) || !!(hidden && hidden.toLowerCase().includes(q.toLowerCase())) || !!s.cfg.alwaysOpen?.(r);
    html += `<div class="jn-row ${s.cfg.rowClass || ''} ${r.level || ''}">${s.cfg.row(r, mark, open)}</div>`;
  }
  list.innerHTML = html || `<div class="jn-empty">${s.rows.length ? 'За выбранное время записей нет' : s.cfg.empty}</div>`;
  list.scrollTop = keep ? top : 0;
  s.root.querySelector('.jn-shown').textContent = `Показано ${rows.length} из ${s.rows.length}${s.cfg.foot ? s.cfg.foot(s) : ''}`;
  s.hits = [...list.querySelectorAll('mark')];
  if (s.cur >= s.hits.length) s.cur = 0;
  jnShow(s, !keep && !!q);
}
function jnShow(s, scroll) {
  s.hits.forEach((m, i) => m.classList.toggle('cur', i === s.cur));
  s.root.querySelector('.jn-count').textContent = s.q.trim() ? (s.hits.length ? `${s.cur + 1} из ${s.hits.length}` : 'нет совпадений') : '';
  if (scroll) s.hits[s.cur]?.scrollIntoView({ block: 'center' });
}

function jnSearch(name, value) { const s = JN[name]; if (!s) return; s.q = value; s.cur = 0; jnDraw(name); }
function jnStep(name, d) { const s = JN[name]; if (!s?.hits.length) return; s.cur = (s.cur + d + s.hits.length) % s.hits.length; jnShow(s, true); }
function jnClear(name) { const s = JN[name]; if (!s) return; s.root.querySelector('.jn-search input').value = ''; jnSearch(name, ''); }
function jnKey(name, e) {
  if (e.key === 'Enter') { e.preventDefault(); jnStep(name, e.shiftKey ? -1 : 1); }
  // Esc сначала очищает поиск; окно закрывается вторым нажатием
  else if (e.key === 'Escape' && JN[name]?.q) { e.preventDefault(); e.stopPropagation(); jnClear(name); }
}
function jnPick(name, kind, value) { const s = JN[name]; if (!s) return; s[kind] = value; s.cur = 0; jnDraw(name); }
function jnSeg(name, kind, value, el) {
  const s = JN[name];
  if (!s) return;
  s[kind] = value; s.cur = 0;
  for (const b of el.parentElement.children) b.setAttribute('aria-pressed', b === el);
  if (kind === 'range') { s.day = null; s.root.querySelector('.jn-dates').hidden = value !== 'custom'; }
  jnDraw(name);
}
function jnDate(name, key, value) { const s = JN[name]; if (!s) return; s[key] = value; s.cur = 0; jnDraw(name); }
function jnTog(name, id) { const s = JN[name]; if (!s) return; s.open.has(id) ? s.open.delete(id) : s.open.add(id); jnDraw(name, true); }

function jnDownload(file, text, type = 'text/plain') {
  const url = URL.createObjectURL(new Blob(['﻿' + text], { type: type + ';charset=utf-8' }));
  const a = document.createElement('a');
  a.href = url; a.download = file;
  document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/* ═══ АУДИТ-ЛОГ ═══
   Раздел (section), название (title) и важность (level) каждой записи даёт сервер (audit.js). */
const AL_CATS = {
  sec: ['Вся безопасность', 'var(--bad)'],
  access: ['Вход и права', '#e8695f'], devices: ['Устройства', '#d9844a'], users: ['Пользователи', 'var(--warn)'],
  rooms: ['Комнаты и чаты', 'var(--s1)'], spaces: ['Пространства', '#4fc3d9'], federation: ['Федерация', '#8f7ee8'],
  calls: ['Звонки', 'var(--s5)'], clients: ['Приложения', '#6fbf73'], announcements: ['Объявления', '#d977b8'],
  integrations: ['Вебхуки и модули', '#b0a24a'], data: ['Файлы, база и копии', '#7f9bb8'], server: ['Сервер', 'var(--ok)'],
};
const AL_MAX = 1000;   // столько последних записей отдаёт сервер
// «Вся безопасность» — не раздел, а всё, что касается доступа и ключей, из любого раздела
const alIs = (r, cat) => (cat === 'sec' ? r.category === 'security' : r.cat === cat);
const alLocal = ip => /^(::ffff:)?(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|127\.)|^(::1$|fe80:|f[cd])/i.test(ip);
const alIp = ip => String(ip || '').replace(/^::ffff:/i, '');
const alTime = ts => new Date(ts).toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit' });
const alWho = r => r.actor_id == null ? 'system' : String(r.actor_id);

function alRow(r, mark, open) {
  const [cat, color] = AL_CATS[r.cat] || [r.cat || '—', 'var(--muted)'], ip = alIp(r.ip);
  return `<div class="jn-al" data-on-click="jnTog" data-a-click="${esc(JSON.stringify(['audit', r.id]))}">
    <button type="button" class="jn-time" aria-expanded="${open}" title="Подробности">${alTime(r.ts)}</button>
    <span class="jn-badge" style="--c:${color}">${esc(cat)}</span>
    <span class="jn-who">${avHtml(r.actor_name || '?', 24, 7, r.actor_id, false, r.actor_has_avatar)}<span>${mark(r.actor_name)}</span></span>
    <span class="jn-act">${mark(r.title)}</span>
    <span class="jn-target">${mark(r.target || '—')}</span>
    <span class="jn-ip ${ip && !alLocal(ip) ? 'out' : ''}">${ip ? mark(ip) : '—'}</span></div>
  ${open ? `<div class="jn-more">
    <div><small>Кто</small>${mark(r.actor_name)}${r.actor_tag ? ` <span class="jn-muted">${esc(r.actor_tag)}</span>` : ''}</div>
    <div><small>Действие и над чем</small>${mark(r.title)}${r.target ? '<br>' + mark(r.target) : ''}</div>
    <div><small>Откуда</small>${ip ? `${mark(ip)} <span class="jn-muted">${alLocal(ip) ? 'локальная сеть' : 'внешний адрес'}</span><br><button type="button" data-on-click="alFromIp" data-a-click="${esc(JSON.stringify([ip]))}">всё с этого адреса</button>` : '<span class="jn-muted">сам сервер</span>'}</div>
    <div><small>Когда</small>${new Date(r.ts).toLocaleString('ru-RU', { day: 'numeric', month: 'long', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit' })}</div></div>` : ''}`;
}
function alFromIp(ip) { const s = JN.audit; if (!s) return; s.root.querySelector('.jn-search input').value = ip; jnSearch('audit', ip); }

const AL_VIEW = {
  cats: AL_CATS, is: alIs, catTitle: 'Категории', week: [7, '7 дней'], placeholder: 'Кто, что сделал, над чем, IP…', empty: 'Пока пусто', alertLabel: 'важных',
  row: alRow, rowClass: 'jn-click',
  who: alWho,
  whoLabel: (key, r) => `${avHtml(r.actor_name || '?', 22, 7, r.actor_id, false, r.actor_has_avatar)}<span class="jn-t">${esc(r.actor_name)}</span>`,
  hidden: r => r.actor_tag || '',
  foot: s => s.rows.length >= AL_MAX ? ` · сервер отдаёт последние ${AL_MAX}` : '',
};

let AL_ALL = [];
async function alLoad() {
  const data = await api('GET', '/api/admin/audit-log');
  AL_ALL = (Array.isArray(data) ? data : []).map(r => ({ ...r, ts: r.created_at * 1000, cat: r.section }));
}
async function renderAudit() {
  setTopbarActions('');
  document.getElementById('page-body').innerHTML = '<div class="ux-page"><div class="ux-empty">Загрузка…</div></div>';
  await alLoad();
  if (currentPage === 'audit') alRender();
}
function alTiles() {
  const now = Date.now(), day = AL_ALL.filter(r => r.ts >= now - 86400e3), sec = day.filter(r => r.category === 'security');
  const per = {}; day.forEach(r => { per[r.actor_name] = (per[r.actor_name] || 0) + 1; });
  const top = Object.entries(per).sort((a, b) => b[1] - a[1])[0];
  const hrs = Array.from({ length: 12 }, (_, i) => day.filter(r => Math.floor((now - r.ts) / 7200e3) === 11 - i).length), max = Math.max(1, ...hrs);
  const last = AL_ALL[0];
  return `<div class="ub-tile static"><div class="ub-lbl">Событий за сутки</div><div class="ub-big">${day.length}</div>
      <div class="rb-bars">${hrs.map((v, i) => `<div title="${v}"><i class="${i === 11 ? 'cur' : ''}" style="height:${Math.max(2, Math.round(v / max * 26))}px"></i><span>${i % 3 === 0 ? (12 - i) * 2 + 'ч' : '&nbsp;'}</span></div>`).join('')}</div></div>
    <button type="button" class="ub-tile" data-on-click="jnPick" data-a-click='["audit","cat","sec"]' title="Показать события безопасности"><div class="ub-lbl">Безопасность</div><div class="ub-big" style="color:${sec.length ? 'var(--bad)' : 'var(--ok)'}">${sec.length}</div><div class="ub-sub">за сутки: пароли, сеансы, устройства, ключи</div></button>
    <div class="ub-tile static"><div class="ub-lbl">Самый активный</div>${top ? `<div class="ub-big jn-tile-t">${esc(top[0])}</div><div class="ub-sub">${top[1]} ${uxPlural(top[1], 'действие', 'действия', 'действий')} за сутки</div>` : '<div class="ub-sub">за сутки действий не было</div>'}</div>
    <div class="ub-tile static"><div class="ub-lbl">Последнее</div>${last ? `<div class="ub-big jn-tile-t jn-tile-s">${esc(last.title)}</div><div class="ub-sub">${alTime(last.ts)} · ${esc(last.actor_name)}</div>` : '<div class="ub-sub">пока пусто</div>'}</div>`;
}
function alRender() {
  setTopbarActions(`<button class="btn btn-ghost btn-sm" data-on-click="alRefresh">${UX_I.restart}Обновить</button><button class="btn btn-ghost btn-sm" data-on-click="alCsv">⤓ Скачать</button>`);
  document.getElementById('page-body').innerHTML = `<div class="ub jn-page"><div class="ub-tiles">${alTiles()}</div><div class="jn-card"></div></div>`;
  jnMount('audit', document.querySelector('.jn-page .jn-card'), AL_VIEW);
  jnSetRows('audit', AL_ALL);
}
async function alRefresh() {
  await alLoad();
  if (currentPage !== 'audit') return;
  document.querySelector('.jn-page .ub-tiles').innerHTML = alTiles();
  jnSetRows('audit', AL_ALL);
}
function alCsv() {
  // Ячейка, начинающаяся с = + - @, в таблице выполнилась бы как формула
  const cell = v => { const t = String(v ?? ''); return '"' + (/^[=+\-@\t\r]/.test(t) ? "'" : '') + t.replace(/"/g, '""') + '"'; };
  const lines = jnRows('audit').map(r => [new Date(r.ts).toLocaleString('ru-RU'), r.actor_name, AL_CATS[r.cat]?.[0] || r.cat, r.title, r.target, alIp(r.ip)].map(cell).join(';'));
  jnDownload(`audit-${jnToday()}.csv`, ['Когда;Кто;Категория;Действие;Над чем;IP', ...lines].join('\r\n'), 'text/csv');
}

/* ═══ ЖУРНАЛ КЛИЕНТА ═══
   Приложение присылает свой diag.log по запросу. Строка: «ДД.ММ, ЧЧ:ММ:СС  текст», дальше строки с отступом — стек. */
const LG_CATS = { crash: ['Вылет', 'var(--bad)'], error: ['Ошибка', 'var(--bad)'], call: ['Звонок', 'var(--s5)'], net: ['Соединение', 'var(--s1)'], login: ['Вход', 'var(--warn)'], update: ['Обновление', 'var(--accent)'], app: ['Приложение', 'var(--ok)'] };
// Разделы записей приложения (journalSections в platform/diag.dart) и где они в списке слева
const LG_SECTION = { 'Звонок': 'call', 'Соединение': 'net', 'Вход': 'login', 'Обновление': 'update', 'Приложение': 'app', 'Уведомления': 'app', 'Секретные чаты': 'app', 'Данные': 'app', 'Диск': 'app', 'Перенос': 'app' };
const LG_ACCOUNT = '(?:(?:Запись (?:«[^»]*» \\([^)]*\\)|первая запись|[\\w-]+)|Первая запись): )?';
const LG_HEAD = new RegExp(`^(${LG_ACCOUNT})((?:ОШИБКА(?: ·|:)? )?)((?:[Зз]вонок: )?)`);
// Приложения 4.6.1 и старше писали со строчной буквы: на экране и в скачанном — по общему правилу
function lgCap(text) {
  const up = t => t.replace(/^[а-яё]/, c => c.toUpperCase());
  const m = LG_HEAD.exec(text);
  return up(m[1]) + m[2] + up(m[3]) + up(text.slice(m[0].length));
}

function lgType(text) {
  if (/^ВЫЛЕТ/.test(text)) return 'crash';
  if (/(^|: )ОШИБКА/.test(text)) return 'error';
  const body = text.replace(new RegExp('^' + LG_ACCOUNT), '');
  const section = LG_SECTION[body.split(':')[0]];
  if (section) return section;
  // записи прежних приложений разделов не имеют
  if (/^(Окно звонка|Окно входящего|Команда окну)/.test(body)) return 'call';
  if (/^Сервер запросил обновление/.test(body)) return 'update';
  if (/вход|ключ профиля/i.test(body)) return 'login';
  if (/соединение|сервер/i.test(body)) return 'net';
  return 'app';
}
function lgParse(text, now = new Date()) {
  const rows = [];
  for (const line of String(text || '').split('\n')) {
    const m = /^(\d\d)\.(\d\d), (\d\d):(\d\d):(\d\d) {2}(.*)$/.exec(line);
    if (!m) { if (rows.length && line.trim()) rows[rows.length - 1].stack.push(line.replace(/^ {4}/, '')); continue; }
    const [, d, mon, h, min, sec, message] = m;
    // Года в журнале нет: дата «из будущего» — прошлогодняя
    let ts = new Date(now.getFullYear(), mon - 1, +d, +h, +min, +sec).getTime();
    if (ts > now.getTime() + 2 * 86400e3) ts = new Date(now.getFullYear() - 1, mon - 1, +d, +h, +min, +sec).getTime();
    rows.push({ id: rows.length, ts, clock: `${h}:${min}:${sec}`, text: lgCap(message), stack: [] });
  }
  for (const r of rows) {
    r.cat = lgType(r.text);
    r.level = r.cat === 'crash' ? 'alarm' : r.cat === 'error' ? 'risk' : '';
    r.stack = r.stack.join('\n');
  }
  return rows;
}
// Важное в строке видно сразу: пустой микрофон, что держит показ экрана, коды ошибок
const LG_PAINT = [
  [/(уровень 0|энергия 0)(?![.\d])/g, 'bad'], [/ограничивает: (bandwidth|cpu)/g, 'warn'], [/ограничивает: none/g, 'ok'],
  [/error code: -?\d+|код 0x[0-9A-Fa-f]+/g, 'bad'], [/этап: live|соединение с сервером \S+ установлено|Соединение: Установлено с сервером \S+/gi, 'ok'],
  [/этап: reconnecting|соединение с сервером разорвано|Соединение: Разорвано/gi, 'warn'],
];
function lgPaint(text, q) {
  const cls = new Array(text.length).fill('');
  for (const [re, c] of LG_PAINT) for (const m of text.matchAll(re)) cls.fill(c, m.index, m.index + m[0].length);
  const marked = new Array(text.length).fill(false);
  if (q) { const low = text.toLowerCase(), find = q.toLowerCase(); for (let i = low.indexOf(find); i >= 0; i = low.indexOf(find, i + find.length)) marked.fill(true, i, i + find.length); }
  // Куски с одинаковой раскраской; найденное, разорванное раскраской, — одна отметка
  let out = '', i = 0;
  while (i < text.length) {
    const m = marked[i];
    let inner = '';
    while (i < text.length && marked[i] === m) {
      const c = cls[i];
      let j = i;
      while (j < text.length && marked[j] === m && cls[j] === c) j++;
      const part = esc(text.slice(i, j));
      inner += c ? `<b class="jn-val ${c}">${part}</b>` : part;
      i = j;
    }
    out += m ? `<mark>${inner}</mark>` : inner;
  }
  return out;
}
function lgRow(r, mark, open) {
  const [title, color] = LG_CATS[r.cat];
  return `<div class="jn-lg" style="--c:${color}"><span class="jn-time">${r.clock}</span><span class="jn-badge">${title}</span>
    <div class="jn-msg"><span class="jn-text">${lgPaint(r.text, JN.log?.q.trim())}</span>${r.stack && r.cat !== 'crash' ? ` <button type="button" class="jn-link" aria-expanded="${open}" data-on-click="jnTog" data-a-click="${esc(JSON.stringify(['log', r.id]))}">${open ? 'свернуть' : 'подробности'}</button>` : ''}
      ${r.stack && open ? `<pre>${mark(r.stack)}</pre>` : ''}</div>
    <button type="button" class="jn-copy" title="Скопировать запись" aria-label="Скопировать запись" data-on-click="lgCopy" data-a-click="${esc(JSON.stringify([r.id, '__this']))}">⧉</button></div>`;
}
const LG_VIEW = {
  cats: LG_CATS, catTitle: 'Что показывать', week: [3, '3 дня'], placeholder: 'Поиск по журналу…', empty: 'Журнал пуст', alertLabel: 'ошибок и вылетов',
  row: lgRow, hidden: r => r.stack, alwaysOpen: r => r.cat === 'crash',
};

const lgLine = r => `${new Date(r.ts).toLocaleDateString('ru-RU')} ${r.clock}  ${r.text}${r.stack ? '\n' + r.stack.replace(/^/gm, '    ') : ''}`;
function lgCopy(id, el) {
  const r = JN.log?.rows.find(x => x.id === id);
  if (!r) return;
  navigator.clipboard?.writeText(lgLine(r)).then(() => { el.textContent = '✓'; setTimeout(() => { el.textContent = '⧉'; }, 900); }).catch(() => toast('Не удалось скопировать', 'error'));
}

let LG = null;   // открытое окно: { connId, host, sub }
function lgOpen(connId) {
  const c = CL.clients.find(x => x.connId === connId);
  if (!c) return;
  lgShut();
  LG = { connId, userId: c.userId, hostname: c.hostname, host: clHost(c), sub: [c.displayName, 'приложение ' + c.clientVersion, uxOsName(c.osPlatform)].filter(Boolean).join(' · '), busy: false };
  delete JN.log;   // у другого компьютера свои дни и отборы
  const el = document.createElement('div');
  el.className = 'jn-back';
  el.innerHTML = `<div class="jn-win" role="dialog" aria-modal="true" aria-label="Журнал клиента">
    <div class="jn-head"><div><h3>Журнал — ${esc(LG.host)}</h3><p>${esc(LG.sub)}<span class="jn-got"></span></p></div><span class="jn-sp"></span>
      <button type="button" class="jn-btn jn-refresh" data-on-click="lgLoad">${UX_I.restart}<span>Обновить</span></button>
      <button type="button" class="jn-btn" data-on-click="lgSave">⤓ <span>Скачать</span></button>
      <button type="button" class="jn-btn jn-x" title="Закрыть" aria-label="Закрыть" data-on-click="lgShut">✕</button></div>
    <div class="jn-mount"><div class="jn-empty">Запрашиваю журнал у приложения…</div></div></div>`;
  el.addEventListener('mousedown', e => { if (e.target === el) lgShut(); });
  LG.el = el;
  document.body.appendChild(el);
  lgLoad();
}
function lgShut() {
  if (!LG) return;
  LG.el.remove();
  LG = null;
  delete JN.log;
}
async function lgLoad() {
  const win = LG;
  if (!win || win.busy) return;
  win.busy = true;
  const button = win.el.querySelector('.jn-refresh');
  button.classList.add('spin');
  // Приложение могло переподключиться: тот же человек за тем же компьютером — уже под другим номером соединения
  if (!CL.clients.some(c => c.connId === win.connId)) {
    const again = CL.clients.find(c => c.journal && c.userId === win.userId && c.hostname === win.hostname);
    if (again) win.connId = again.connId;
  }
  let r;
  try { r = await api('GET', `/api/admin/clients/${win.connId}/log`); } catch { r = null; }
  win.busy = false;
  if (LG !== win) return;
  button.classList.remove('spin');
  const mount = win.el.querySelector('.jn-mount');
  if (failed(r)) {
    const why = (r && r.error) || 'Не удалось получить журнал';
    // Уже полученный журнал на экране оставляем
    if (JN.log) toast(why, 'error'); else mount.innerHTML = `<div class="jn-empty">${esc(why)}</div>`;
    return;
  }
  win.el.querySelector('.jn-got').textContent = ' · получен ' + alTime(Date.now());
  if (!JN.log) jnMount('log', mount, LG_VIEW);
  jnSetRows('log', lgParse(r.text));
}
function lgSave() {
  if (!JN.log) return;
  const rows = jnRows('log').slice().sort((a, b) => a.ts - b.ts || a.id - b.id);
  jnDownload(`journal-${LG.host.replace(/[^\wа-яё.-]+/gi, '_')}-${jnToday()}.log`, rows.map(lgLine).join('\n'));
}
document.addEventListener('keydown', e => { if (e.key === 'Escape' && LG && !e.defaultPrevented) lgShut(); });
