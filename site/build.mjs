// Сайт проекта для GitHub Pages: главная, установка, документация, история версий и песочница связи.
// Без сторонних пакетов. Сборка: node site/build.mjs — результат в site/dist.
//   тексты статей       site/content/docs/*.md и index.json, схемы к ним — diagrams.mjs
//   история версий      RELEASE_HISTORY.md из корня репозитория
//   файлы для загрузки  последний релиз на GitHub (без сети — ссылки на страницу релизов)
//   песочница связи     content/playground.html и assets/playground.{css,js}
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DIAGRAMS } from './diagrams.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.join(here, '..');
const out = path.join(here, 'dist');
const REPO = 'bolgov0zero/Electron-Messenger';
const REPO_URL = `https://github.com/${REPO}`;
const NAME = 'Electron Messenger';
const INSTALL_CMD = `git clone ${REPO_URL}.git /opt/electron-messenger && sudo bash /opt/electron-messenger/server/install.sh`;
const ICONS = JSON.parse(fs.readFileSync(path.join(here, 'icons.json'), 'utf8'));

// ── разметка статей ──
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const ic = (name, cls = '') => {
  if (!ICONS.ui[name]) throw new Error('нет значка ' + name);
  return `<svg class="ic ${cls}" viewBox="0 0 24 24" aria-hidden="true">${ICONS.ui[name]}</svg>`;
};
const osMark = name => `<svg class="os" viewBox="0 0 24 24" aria-hidden="true">${ICONS.os[name]}</svg>`;
const cmd = (text, cls = '') => `<div class="cmd ${cls}"><span class="p">#</span><code>${esc(text).replace(' &amp;&amp; ', ' &amp;&amp;\n')}</code><button type="button" data-copy="${esc(text)}" aria-label="Скопировать">${ic('copy')}</button></div>`;

function inline(text, link) {
  const keep = [];
  const hold = html => `\x1A${keep.push(html) - 1}\x1A`;
  let s = text.replace(/`([^`]+)`/g, (_, c) => hold(`<code>${esc(c)}</code>`));
  s = s.replace(/\[([^\]]*)\]\(([^)\s]+)\)/g, (_, label, url) => {
    const outer = /^https?:\/\//.test(url);
    return hold(`<a href="${esc(outer ? url : link(url))}"${outer ? ' target="_blank" rel="noopener"' : ''}>${esc(label)}</a>`);
  });
  s = esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>');
  return s.replace(/\x1A(\d+)\x1A/g, (_, i) => keep[+i]);
}

const slugOf = t => t.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');

/** Заголовки, абзацы, списки, код, примечания, таблицы и схемы — того, что есть в статьях, достаточно. */
function markdown(source, link) {
  const lines = source.split(/\r?\n/);
  let html = '', para = [];
  const toc = [], used = new Set();
  const flush = () => { if (para.length) { html += `<p>${inline(para.join(' '), link)}</p>\n`; para = []; } };
  const item = /^\s*([-*]|\d+\.)\s+(.*)$/;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trimEnd();
    let m;
    if ((m = line.match(/^```\s*(\w*)/))) {
      flush();
      const code = [];
      for (i++; i < lines.length && !lines[i].trimStart().startsWith('```'); i++) code.push(lines[i]);
      html += code.length === 1 && m[1] === 'bash' ? cmd(code[0].trim(), 'long') : `<pre><code>${esc(code.join('\n'))}</code></pre>\n`;
    } else if ((m = line.match(/^(#{2,3})\s+(.*)$/))) {
      flush();
      const level = m[1].length, title = m[2].trim();
      let id = slugOf(title) || 'h';
      for (let base = id, k = 2; used.has(id); k++) id = `${base}-${k}`;
      used.add(id);
      if (level === 2) toc.push([id, title.replace(/\*\*|`/g, '')]);
      html += `<h${level} id="${esc(id)}">${inline(title, link)}</h${level}>\n`;
    } else if ((m = line.match(item))) {
      flush();
      const ordered = l => /^\s*\d+\./.test(l);
      const tag = ordered(line) ? 'ol' : 'ul', items = [m[2]];
      while (i + 1 < lines.length) {
        const next = lines[i + 1].trimEnd(), mm = next.match(item);
        if (mm && (ordered(next) ? 'ol' : 'ul') === tag) items.push(mm[2]);
        else if (/^\s{2,}\S/.test(next)) items[items.length - 1] += ' ' + next.trim();
        else break;
        i++;
      }
      html += `<${tag}>${items.map(t => `<li>${inline(t, link)}</li>`).join('')}</${tag}>\n`;
    } else if ((m = line.match(/^!\[([^\]]*)\]\(diagram:([a-z0-9-]+)\)$/))) {
      flush();
      if (!DIAGRAMS[m[2]]) throw new Error('нет схемы ' + m[2]);
      html += `<figure class="diagram"><div class="scroll-x">${DIAGRAMS[m[2]](esc(m[1]))}</div><figcaption>${inline(m[1], link)}</figcaption></figure>\n`;
    } else if (line.startsWith('>')) {
      flush();
      const quote = [line.replace(/^>\s?/, '')];
      while (i + 1 < lines.length && lines[i + 1].startsWith('>')) quote.push(lines[++i].replace(/^>\s?/, ''));
      html += `<div class="note">${ic('info')}<span>${inline(quote.join(' '), link)}</span></div>\n`;
    } else if (line.startsWith('|') && /^\|[\s:|-]+\|\s*$/.test(lines[i + 1] || '')) {
      flush();
      const cells = row => row.trim().replace(/^\||\|$/g, '').split('|').map(c => c.trim());
      let table = `<tr>${cells(line).map(c => `<th>${inline(c, link)}</th>`).join('')}</tr>`;
      for (i += 2; i < lines.length && lines[i].startsWith('|'); i++) table += `<tr>${cells(lines[i]).map(c => `<td>${inline(c, link)}</td>`).join('')}</tr>`;
      i--;
      html += `<div class="scroll-x"><table>${table}</table></div>\n`;
    } else if (line === '') flush();
    else para.push(line.trim());
  }
  flush();
  return { html, toc };
}

// ── версии ──
const MONTHS = 'января февраля марта апреля мая июня июля августа сентября октября ноября декабря'.split(' ');
const KINDS = { 'Добавлено': ['new', 'новое'], 'Изменено': ['chg', 'изменено'], 'Исправлено': ['fix', 'исправлено'], 'Безопасность': ['fix', 'защита'], 'Убрано': ['chg', 'убрано'], 'Удалено': ['chg', 'убрано'] };

/** «## c4.6.4 — 30 декабря 2026 г.», дальше разделы «**Изменено**» и пункты списка. */
function history() {
  const list = [];
  let release = null, kind = KINDS['Изменено'];
  for (const line of fs.readFileSync(path.join(root, 'RELEASE_HISTORY.md'), 'utf8').split(/\r?\n/)) {
    let m;
    if ((m = line.match(/^## ([cs])(\d+\.\d+\.\d+) — (.+?)(?: г\.)?$/))) {
      release = { app: m[1] === 'c', tag: m[1] + m[2], version: m[2], date: m[3], changes: [] };
      list.push(release);
      kind = KINDS['Изменено'];
    } else if (line.startsWith('## ')) release = null;
    else if (release && (m = line.match(/^\*\*(.+?)\*\*\s*$/))) kind = KINDS[m[1]] || ['chg', m[1]];
    else if (release && (m = line.match(/^- (.+)$/))) release.changes.push([kind, m[1]]);
  }
  return list;
}

async function latestAssets() {
  try {
    const token = process.env.GITHUB_TOKEN;
    const r = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
      headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'site-build', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      signal: AbortSignal.timeout(10000),
    });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const j = await r.json();
    return { version: j.tag_name.replace(/^[a-z]/, ''), assets: j.assets.map(a => ({ name: a.name, url: a.browser_download_url, size: a.size })) };
  } catch (e) {
    console.warn('Релиз GitHub не получен (' + e.message + '): ссылки ведут на страницу релизов');
    return null;
  }
}

// ── страницы ──
const releases = history();
const app = releases.find(r => r.app), server = releases.find(r => !r.app);
const latest = await latestAssets();
const download = ext => {
  const a = latest?.assets.find(x => x.name.endsWith(ext));
  return a ? { url: a.url, name: a.name, size: (a.size / 1048576).toFixed(1).replace('.', ',') + ' МБ' } : { url: `${REPO_URL}/releases/latest`, name: 'Релизы на GitHub', size: '' };
};

function page({ at, title, description, section = '', styles = [], scripts = [], body }) {
  const up = '../'.repeat(at.split('/').filter(Boolean).length) || './';
  const nav = [['install/', 'Установка', 'install'], ['docs/', 'Документация', 'docs'], ['playground/', 'Песочница', 'playground'], ['changelog/', 'Что нового', 'changelog']];
  const html = `<!doctype html>
<html lang="ru" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
<meta property="og:type" content="website">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:image" content="https://raw.githubusercontent.com/${REPO}/main/docs/screenshots/hero.webp">
<link rel="icon" href="${up}assets/icon.png" type="image/png">
<link rel="stylesheet" href="${up}assets/fonts/medeo-sans/medeo-sans.css">
<link rel="stylesheet" href="${up}assets/fonts/medeo-mono/medeo-mono.css">
<link rel="stylesheet" href="${up}assets/style.css">
${styles.map(f => `<link rel="stylesheet" href="${up}assets/${f}">\n`).join('')}<script src="${up}assets/theme.js"></script>
</head>
<body>
<header>
  <div class="wrap">
    <a class="brand" href="${up}"><img src="${up}assets/icon.png" alt=""><span>${NAME}</span></a>
    <nav id="nav">
${nav.map(([to, label, key]) => `      <a href="${up}${to}"${section === key ? ' class="on" aria-current="page"' : ''}>${label}</a>`).join('\n')}
    </nav>
    <div class="tools">
      <button type="button" class="tool" id="theme" aria-label="Светлая или тёмная тема">${ic('moon', 'to-dark')}${ic('sun', 'to-light')}</button>
      <a class="tool github" href="${REPO_URL}" target="_blank" rel="noopener">GitHub ${ic('external-link')}</a>
      <button type="button" class="tool" id="burger" aria-label="Меню">${ic('menu')}</button>
    </div>
  </div>
</header>
<main>
${body(up)}
</main>
<footer>
  <div class="wrap">
    <span>${NAME}: корпоративный мессенджер на вашем сервере</span>
    <a href="${up}docs/">Документация</a>
    <a href="${up}changelog/">Что нового</a>
    <a href="${REPO_URL}" target="_blank" rel="noopener">Исходный код</a>
    <a class="right" href="${up}assets/fonts/medeo-sans/OFL.txt">Шрифт Medeo Sans, OFL 1.1</a>
  </div>
</footer>
<script src="${up}assets/site.js"></script>
${scripts.map(f => `<script src="${up}assets/${f}"></script>\n`).join('')}</body>
</html>
`;
  const file = at.endsWith('.html') ? path.join(out, at) : path.join(out, at, 'index.html');
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, html);
}

const card = (icon, title, text, cls = 'card lift rv') => `<div class="${cls}"><span class="badge-ic">${ic(icon)}</span><h3>${title}</h3><p>${text}</p></div>`;
const win = (up, file, alt, cls = '') => `<img class="shot-win ${cls}" src="${up}shots/${file}.webp" alt="${alt}" loading="lazy">`;
const cta = up => `<section class="alt"><div class="wrap cta rv">
  <h2>Поставьте на своём сервере</h2>
  <p class="lead">Одна команда на чистом Linux, и через несколько минут можно заводить людей.</p>
  <div class="actions"><a class="btn primary" href="${up}install/">Установить ${ic('arrow-right', 'go')}</a><a class="btn" href="${up}docs/">Читать документацию</a></div>
</div></section>`;

page({
  at: '', title: `${NAME}: корпоративный мессенджер на вашем сервере`,
  description: 'Переписка, звонки и файлы команды остаются в вашей инфраструктуре. Компьютер, браузер и телефон, связь с партнёрами между серверами.',
  body: up => `<div class="hero"><div class="wrap">
  <a class="pill rv" href="${up}changelog/"><i></i><b>Приложение ${app.version} · сервер ${server.version}</b> <span class="more">Что нового</span> ${ic('arrow-right')}</a>
  <h1 class="rv">Корпоративный мессенджер на вашем сервере<span class="cursor"></span></h1>
  <p class="lead rv">Переписка, звонки и файлы команды остаются в вашей инфраструктуре. Компьютер, браузер и телефон, а с партнёрами можно общаться, не переезжая на чужой сервер.</p>
  <div class="actions rv"><a class="btn primary" href="${up}install/">Установить сервер ${ic('arrow-right', 'go')}</a><a class="btn" href="${up}install/#apps">Скачать приложение</a></div>
  <div class="rv">${cmd(INSTALL_CMD, 'long')}<p class="cmd-note">Команда для сервера Debian, Ubuntu, RHEL, Rocky или Arch.</p></div>
  <div class="rv themed light-only">${win(up, 'app-light', 'Приложение: группа с фото, голосовым и файлом, светлая тема')}</div>
  <div class="rv themed dark-only">${win(up, 'app-dark', 'Приложение: группа с фото, голосовым и файлом, тёмная тема')}</div>
</div></div>

<section class="tight"><div class="wrap plats rv">
  <span>${osMark('windows')}Windows 10 и 11</span><span>${osMark('mac')}macOS на Apple Silicon</span><span>${osMark('linux')}Ubuntu и Debian</span><span>${ic('smartphone')}iPhone и Android</span><span>${ic('globe')}Браузер</span>
</div></section>

<section class="alt"><div class="wrap">
  <div class="head rv"><span class="eyebrow">Как это устроено</span><h2>Всё на вашей стороне</h2></div>
  <div class="scheme rv">
    ${card('monitor', 'Приложения', 'Windows, macOS, Linux, браузер и телефон. Обновления приложений на компьютерах раздаёт ваш сервер.', 'node')}
    <div class="link"><span>HTTPS</span></div>
    ${card('server', 'Ваш сервер', 'Сообщения, файлы, люди и правила. SQLite или PostgreSQL, админка в браузере.', 'node main')}
    <div class="link back"><span>туннель</span></div>
    ${card('network', 'Серверы партнёров', 'Свои администраторы и своя база, а люди пишут друг другу, как в одном мессенджере.', 'node')}
  </div>
  <div class="actions rv"><a class="btn" href="${up}playground/">Посмотреть, как идут сообщения и звонки ${ic('arrow-right', 'go')}</a></div>
</div></section>

<section><div class="wrap">
  <div class="head rv"><span class="eyebrow">Возможности</span><h2>Всё нужное для работы команды</h2></div>
  <div class="grid">
    ${card('boxes', 'Чаты, группы и комнаты', 'Личные чаты, группы и комнаты с темами: «Дизайн», «Релизы» и «Общее» не превращаются в одну ленту.')}
    ${card('check', 'Всё в сообщении', 'Ответы, пересылка, правка, закрепление, упоминания, реакции, форматирование и блоки кода.')}
    ${card('folder-open', 'Файлы и голосовые', 'Фото, видео и файлы до десяти вложений, голосовые сообщения, GIF и превью ссылок.')}
    ${card('layout-dashboard', 'Порядок в чатах', 'Личные папки, закреплённые, поиск по переписке, «без звука» и тихие часы.')}
    ${card('smartphone', 'Связь не теряется', 'Кто в сети и кто печатает, доставлено и прочитано. Без сети сообщение уйдёт само, когда она вернётся.')}
    ${card('globe', 'Гостевые ссылки', 'Подрядчика можно позвать в одну группу на несколько часов без учётной записи.')}
  </div>
</div></section>

<section class="alt"><div class="wrap split">
  <div class="rv"><span class="eyebrow">Звонки</span><h2>Голос и видео через ваш сервер</h2>
    <ul class="checks">
      <li>${ic('check')}<span>Один на один и группой до 12 человек, показ экрана.</span></li>
      <li>${ic('check')}<span>Ссылка на видеозвонок: гость входит из браузера без учётной записи, впускает его организатор.</span></li>
      <li>${ic('check')}<span>Сервер звонков LiveKit ставится из панели администратора на вашу машину.</span></li>
    </ul>
  </div>
  <div class="rv">${win(up, 'call', 'Групповой звонок на четверых')}</div>
</div></section>

<section><div class="wrap split">
  <div class="rv">${win(up, 'partners', 'Общий проект с людьми из другой компании')}</div>
  <div class="rv"><span class="eyebrow">Партнёры и филиалы</span><h2>Общий проект, разные серверы</h2>
    <ul class="checks">
      <li>${ic('check')}<span>Общие пространства: команда из нескольких организаций видит друг друга в контактах и пишет напрямую.</span></li>
      <li>${ic('check')}<span>Свой туннель шифрования между серверами поверх обычного HTTPS.</span></li>
      <li>${ic('check')}<span>Серверу за NAT открытый адрес не нужен.</span></li>
    </ul>
  </div>
</div></section>

<section class="alt"><div class="wrap">
  <div class="head rv"><span class="eyebrow">В телефоне</span><h2>Как обычное приложение</h2><p class="lead">Мобильная версия ставится на экран «Домой» прямо из браузера, без магазинов приложений.</p></div>
  <div class="phone-row rv">
    <figure><img src="${up}shots/phone-list.webp" alt="Список чатов" loading="lazy"><figcaption>Чаты и комнаты</figcaption></figure>
    <figure><img src="${up}shots/phone-chat.webp" alt="Переписка" loading="lazy"><figcaption>Переписка</figcaption></figure>
    <figure><img src="${up}shots/phone-topics.webp" alt="Темы комнаты" loading="lazy"><figcaption>Темы комнаты</figcaption></figure>
  </div>
</div></section>

<section><div class="wrap">
  <div class="head rv"><span class="eyebrow">Администрирование</span><h2>Одна панель на весь сервер</h2><p class="lead">Состояние сервера, люди, комнаты, устройства, файлы, объявления и резервные копии. Открывается и с телефона.</p></div>
  <div class="rv">${win(up, 'admin', 'Главная страница панели администратора')}</div>
  <div class="split" style="margin-top:40px">
    <figure class="rv">${win(up, 'admin-users', 'Пользователи и пространства')}<figcaption>Сотрудники, роли, теги и пространства</figcaption></figure>
    <figure class="rv">${win(up, 'admin-map', 'Карта соединённых серверов')}<figcaption>Карта соединённых серверов</figcaption></figure>
  </div>
</div></section>

<section class="alt"><div class="wrap">
  <div class="head rv"><span class="eyebrow">Безопасность</span><h2>Данные остаются у вас</h2></div>
  <div class="grid">
    ${card('lock', 'Секретные чаты', 'Сквозное шифрование: сервер хранит только зашифрованное, новому устройству доступ даёт собеседник по коду.')}
    ${card('shield-check', 'Защита админки', 'Двухфакторный вход и журнал действий администраторов.')}
    ${card('key-round', 'Управление устройствами', 'Видно, кто откуда вошёл; доступ отзывается в одно нажатие.')}
    ${card('server', 'Ваши правила', 'Вы решаете, кто имеет доступ, что можно отправлять и сколько это хранить.')}
  </div>
</div></section>
${cta(up)}`,
});

const downloads = [
  { os: 'windows', title: 'Windows 10 и 11', sub: 'Установщик .exe', ...download('.exe') },
  { os: 'mac', title: 'macOS', sub: 'Apple Silicon, .dmg', ...download('.dmg') },
  { os: 'linux', title: 'Linux', sub: 'Ubuntu 24.04, Debian 12 и новее, .deb', ...download('.deb') },
  { icon: 'smartphone', title: 'iPhone', sub: '.ipa без подписи', ...download('.ipa') },
];
page({
  at: 'install', section: 'install', title: `Установка · ${NAME}`, description: 'Установка сервера одной командой и приложения для компьютера и телефона.',
  body: up => `<div class="page-head"><div class="wrap"><span class="eyebrow">Установка</span><h1>Три шага до первой переписки</h1>
<p class="lead">Сервер ставится одной командой, приложения берутся из релизов на GitHub.</p></div></div>
<div class="wrap steps">
  <div class="step rv"><div class="num">1</div><div>
    <h2>Поставьте сервер</h2><p>Выполните на чистом сервере Linux от имени root. Установщик всё поставит сам и покажет пароль администратора.</p>
    ${cmd(INSTALL_CMD, 'long')}
    <div class="reqs"><span class="tag">Debian 11+</span><span class="tag">Ubuntu 20.04+</span><span class="tag">RHEL / Rocky 9+</span><span class="tag">Arch</span><span class="tag">от 1 ГБ на диске</span></div>
    <p style="font-size:13.5px">Что делает установщик и как настроить HTTPS: <a style="color:var(--accent-t)" href="${up}docs/install/">в статье об установке</a>.</p>
  </div></div>
  <div class="step rv" id="apps"><div class="num">2</div><div>
    <h2>Установите приложение</h2><p>Версия ${esc(latest?.version || app.version)}. На компьютерах приложение дальше обновляется само.</p>
    <div class="dl">
${downloads.map(d => `      <a href="${esc(d.url)}">${d.os ? osMark(d.os) : ic(d.icon, 'lg')}<span><b>${d.title}</b><small>${esc(d.sub + (d.size ? ' · ' + d.size : ''))}</small></span><span class="end">${ic('download')}</span></a>`).join('\n')}
    </div>
    <p style="font-size:13.5px">Браузер и Android: ничего скачивать не нужно. Подробнее о <a style="color:var(--accent-t)" href="${up}docs/desktop/">приложении на компьютере</a>, <a style="color:var(--accent-t)" href="${up}docs/mobile/">телефоне и браузере</a>, <a style="color:var(--accent-t)" href="${up}docs/iphone/">приложении для iPhone</a>.</p>
  </div></div>
  <div class="step rv"><div class="num">3</div><div>
    <h2>Заведите людей</h2><p>Откройте админку по адресу <code>http://ваш-сервер:3000/admin</code>, смените пароль, создайте пользователей и общую комнату.</p>
    <p style="font-size:13.5px"><a style="color:var(--accent-t)" href="${up}docs/first-steps/">Первые шаги в админке</a></p>
  </div></div>
</div>`,
});

// документация
const groups = JSON.parse(fs.readFileSync(path.join(here, 'content/docs/index.json'), 'utf8')).groups;
const flat = groups.flatMap(g => g.articles.map(a => ({ ...a, group: g.title })));
const side = (up, current) => `<aside class="side">
    <label class="search">${ic('search')}<input type="search" id="q" placeholder="Поиск по статьям" aria-label="Поиск по статьям"></label>
    <p class="search-empty" id="q-empty">Ничего не найдено</p>
    <div class="groups">
${groups.map(g => `      <div class="group"><h4>${g.title}</h4>
${g.articles.map(a => `        <a data-find href="${up}docs/${a.slug}/"${a.slug === current ? ' class="on" aria-current="page"' : ''}>${a.title}</a>`).join('\n')}
      </div>`).join('\n')}
    </div>
  </aside>`;

page({
  at: 'docs', section: 'docs', title: `Документация · ${NAME}`, description: 'Установка, настройка и повседневная работа.',
  body: up => `<div class="wrap docs">
  ${side(up)}
  <div>
    <div class="kb-head"><h1>Документация</h1><p>Установка, настройка и повседневная работа.</p></div>
    <div class="kb">
${groups.map(g => `      <div class="card"><span class="badge-ic">${ic(g.icon)}</span><h3>${g.title}</h3><ul>
${g.articles.map(a => `        <li data-find><a href="${up}docs/${a.slug}/">${ic('chevron-right')}${a.title}</a></li>`).join('\n')}
      </ul></div>`).join('\n')}
    </div>
  </div>
</div>`,
});

const known = new Set(flat.map(a => a.slug));
flat.forEach((a, i) => {
  const source = fs.readFileSync(path.join(here, 'content/docs', a.slug + '.md'), 'utf8');
  page({
    at: 'docs/' + a.slug, section: 'docs', title: `${a.title} · ${NAME}`, description: `${a.title}: документация ${NAME}.`,
    body: up => {
      const doc = markdown(source, to => {
        if (to.startsWith('playground')) return `${up}playground/`;
        const m = to.match(/^([a-z0-9-]+)\.md(#.*)?$/);
        if (!m) return to;
        if (!known.has(m[1])) throw new Error(`${a.slug}.md ссылается на несуществующую статью ${m[1]}`);
        return `${up}docs/${m[1]}/${m[2] || ''}`;
      });
      const prev = flat[i - 1], next = flat[i + 1];
      return `<div class="wrap docs">
  ${side(up, a.slug)}
  <div class="article">
    <article class="prose">
      <div class="crumbs"><a href="${up}docs/">Документация</a>${ic('chevron-right')}<span>${a.group}</span></div>
      <h1>${a.title}</h1>
${doc.html}
      <div class="pager">${prev ? `<a class="btn" href="${up}docs/${prev.slug}/">${prev.title}</a>` : '<span></span>'}${next ? `<a class="btn" href="${up}docs/${next.slug}/">${next.title} ${ic('arrow-right')}</a>` : ''}</div>
    </article>
${doc.toc.length > 1 ? `    <div class="toc"><b>На странице</b>${doc.toc.map(([id, name]) => `<a href="#${esc(id)}">${esc(name)}</a>`).join('')}</div>` : ''}
  </div>
</div>`;
    },
  });
});

// песочница связи: схема сети, на которой видно, как идут сообщения и звонки
page({
  at: 'playground', section: 'playground', title: `Песочница связи · ${NAME}`, description: 'Соберите схему из серверов, офисов и устройств и посмотрите, как по ней идут сообщения и звонки: где прокси, где туннель, что проходит мимо сервера.',
  styles: ['playground.css'], scripts: ['playground.js'],
  body: () => fs.readFileSync(path.join(here, 'content/playground.html'), 'utf8').trimEnd(),
});

// история версий: показываем последние выпуски, остальное — в файле репозитория
const SHOWN = 30;
page({
  at: 'changelog', section: 'changelog', title: `Что нового · ${NAME}`, description: 'История версий приложения и сервера.',
  body: up => `<div class="page-head"><div class="wrap"><span class="eyebrow">Что нового</span><h1>История версий</h1>
<p class="lead">Приложения и сервер выпускаются отдельно: у каждого свой номер.</p></div></div>
<div class="wrap log">
${releases.slice(0, SHOWN).map((r, i) => `  <div class="rel rv${i === 0 ? ' latest' : ''}">
    <div class="when"><b>${r.version}</b><time>${esc(r.date)}</time></div>
    <div class="body"><div class="card"><h3>${r.app ? 'Приложение' : 'Сервер'}</h3>
${r.changes.map(([[cls, label], text]) => `      <div class="change"><span class="kind ${cls}">${esc(label)}</span><div>${inline(text, to => `${REPO_URL}/blob/main/${to}`)}</div></div>`).join('\n')}
    </div></div>
  </div>`).join('\n')}
  <p style="text-align:center;margin-top:10px"><a class="btn" href="${REPO_URL}/blob/main/RELEASE_HISTORY.md" target="_blank" rel="noopener">Вся история ${ic('external-link')}</a></p>
</div>`,
});

// 404 открывается по любому адресу, поэтому ссылки в ней от корня сайта на GitHub Pages
const BASE = '/' + REPO.split('/')[1] + '/';
page({
  at: '404.html', title: `Страница не найдена · ${NAME}`, description: 'Такой страницы нет.',
  body: () => `<div class="page-head"><div class="wrap cta"><h1>Такой страницы нет</h1><div class="actions"><a class="btn primary" href="${BASE}">На главную</a></div></div></div><section></section>`,
});
const lost = path.join(out, '404.html');
fs.writeFileSync(lost, fs.readFileSync(lost, 'utf8').replace(/(href|src)="\.\//g, `$1="${BASE}`));

// статика: оформление, картинки, шрифты и значок берутся из проекта
fs.cpSync(path.join(here, 'assets'), path.join(out, 'assets'), { recursive: true });
fs.cpSync(path.join(here, 'shots'), path.join(out, 'shots'), { recursive: true });
for (const font of ['medeo-sans', 'medeo-mono']) fs.cpSync(path.join(root, 'server/src/public/shared/fonts', font), path.join(out, 'assets/fonts', font), { recursive: true });
fs.copyFileSync(path.join(root, 'server/src/public/chat/icons/icon-192.png'), path.join(out, 'assets/icon.png'));

console.log(`Сайт собран: site/dist, статей ${flat.length}, версий в истории ${Math.min(SHOWN, releases.length)} из ${releases.length}`);
