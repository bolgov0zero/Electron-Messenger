/* ── ОБНОВЛЕНИЯ ПРИЛОЖЕНИЯ: окно «Версии» раздела «Клиенты» ── */
// Сервер берёт релизы с GitHub, проверяет подпись и раздаёт приложениям (src/updates.js). Здесь: проверка и загрузка,
// список загруженных версий со счётчиками, раздача, удаление и установка версии на отдельные компьютеры.
// Использует помощники app.js (api, confirm, toast, uxSet, uxOpenMenu, CL и cl*).

const VU = { data: null, error: '', filter: 'all', open: null, notes: false, autoLive: false, checking: false, timer: null, pick: null, confirm: null };
const VU_API = '/api/admin/client-versions';
const VU_OS = { win32: ['Windows', 'var(--dv-c2)'], darwin: ['macOS', 'var(--dv-c4)'], linux: ['Linux', 'var(--dv-c3)'] };
const vuI = d => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const VU_I = {
  box: vuI('<path d="M11 21.73a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73z"/><path d="M12 22V12"/><path d="m3.3 7 8.7 5 8.7-5"/>'),
  refresh: vuI('<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/><path d="M3 21v-5h5"/>'),
  check: vuI('<path d="M20 6 9 17l-5-5"/>'),
  down: vuI('<path d="M12 15V3"/><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><path d="m7 10 5 5 5-5"/>'),
  chev: vuI('<path d="m6 9 6 6 6-6"/>'),
  more: vuI('<circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/><circle cx="5" cy="12" r="1"/>'),
  shield: vuI('<path d="M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z"/><path d="m9 12 2 2 4-4"/>'),
  warn: vuI('<path d="m21.73 18-8-14a2 2 0 0 0-3.46 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3"/><path d="M12 9v4"/><path d="M12 17h.01"/>'),
  trash: vuI('<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/>'),
  notes: vuI('<path d="M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7Z"/><path d="M14 2v4a2 2 0 0 0 2 2h4"/><path d="M16 13H8"/><path d="M16 17H8"/>'),
  stop: vuI('<circle cx="12" cy="12" r="10"/><path d="m4.9 4.9 14.2 14.2"/>'),
  pc: vuI('<rect width="20" height="14" x="2" y="3" rx="2"/><path d="M8 21h8"/><path d="M12 7v6"/><path d="m9 10 3 3 3-3"/>'),
};

// Кнопки окна: одна точка входа на все (act.js вызывает только имена из act-allow.js)
const vuBtn = (action, arg) => `data-on-click="vuAct" data-a-click="${esc(JSON.stringify(arg === undefined ? [action] : [action, arg]))}"`;
const vuMB = bytes => `${Math.max(1, Math.round(bytes / 1048576))} МБ`;
const vuSize = bytes => (bytes >= 1024 ** 3 ? `${(bytes / 1024 ** 3).toFixed(bytes >= 10 * 1024 ** 3 ? 0 : 1).replace('.', ',')} ГБ` : vuMB(bytes));
function vuDate(seconds, withTime) {
  if (!seconds) return '—';
  const d = new Date(seconds * 1000), today = new Date().toDateString() === d.toDateString();
  const day = today ? 'сегодня' : d.toLocaleDateString('ru-RU', { day: 'numeric', month: 'long' });
  return withTime ? `${day} в ${uxClock(d.getTime())}` : day;
}
const vuComputers = () => CL.clients.filter(c => !clIsWeb(c) && clVerOk(c.clientVersion));
const vuOn = v => vuComputers().filter(c => clPlain(c.clientVersion) === v).length;
const vuVersion = v => VU.data?.versions.find(x => x.version === v);
// Можно ли поставить версию на этот компьютер
const vuFits = (c, x) => !!c.updates && clCanGet(c, x.version) && !clBusy(c) && x.files.some(f => f.system === c.osPlatform);

function vuOpen() {
  VU.open = null; VU.notes = false; VU.error = '';
  openModal('modal-updates');
  vuRender();
  loadClients(true);   // заодно свежая «последняя версия на GitHub» для страницы под окном
  // Найденное раньше могло устареть: сервер сам смотрит раз в 6 часов, поэтому при открытии спрашиваем заново
  vuLoad().then(() => { const at = VU.data?.github.checkedAt; if (VU.data && (!at || Date.now() - at > 5 * 60_000)) vuCheck(true); });
}
const vuOpened = () => document.getElementById('modal-updates')?.classList.contains('open');
function vuClose() { clearTimeout(VU.timer); uxCloseMenu(); closeModal('modal-updates'); }
function vuBackdrop(e) { if (e?.target?.id === 'modal-updates') vuClose(); if (e?.target?.id === 'modal-uppick' || e?.target?.id === 'modal-upconfirm') closeModal(e.target.id); }
document.addEventListener('keydown', e => {
  if (e.key !== 'Escape' || document.querySelector('#modal-confirm.open') || document.querySelector('.ux-menu')) return;
  if (document.querySelector('#modal-upconfirm.open')) closeModal('modal-upconfirm');
  else if (document.querySelector('#modal-uppick.open')) closeModal('modal-uppick');
  else if (vuOpened()) vuClose();
});

// Принять ответ сервера: любое действие возвращает состояние целиком
function vuTake(r) {
  if (!r) return false;
  if (r.error && !r.versions) { toast(esc(r.error), 'error'); return false; }
  const wasRunning = VU.data?.job?.state === 'run';
  VU.data = r;
  vuRender();
  clearTimeout(VU.timer);
  if (vuOpened() && (r.job?.state === 'run' || r.github.checking)) VU.timer = setTimeout(vuLoad, 700);
  // раздача изменилась — страница «Клиенты» под окном должна это показать
  if (wasRunning && r.job?.state !== 'run') loadClients();
  return true;
}
async function vuLoad() {
  let r;
  try { r = await api('GET', VU_API); } catch { VU.error = 'Нет связи с сервером'; return vuRender(); }
  if (r?.versions) { VU.error = ''; vuTake(r); }
  else { VU.error = r?.error || 'Не удалось получить список версий'; vuRender(); }
}
async function vuSend(method, path, body) {
  let r;
  try { r = await api(method, VU_API + path, body); } catch { return false; }
  const ok = vuTake(r);
  if (ok) loadClients();
  return ok;
}
// quiet — проверка при открытии окна: без всплывающего сообщения, и то, что уже показано, не убирается
async function vuCheck(quiet) {
  VU.checking = !quiet || !VU.data?.github.ready;
  if (!quiet) VU.notes = false;
  vuRender();
  // по кнопке: прочитанный итог прошлой загрузки не должен заслонять то, что нашлось сейчас
  if (!quiet && VU.data?.job && VU.data.job.state !== 'run') { try { await api('POST', VU_API + '/load/cancel'); } catch {} }
  try { vuTake(await api('POST', VU_API + '/check')); } catch {}
  VU.checking = false; vuRender();
  const g = VU.data?.github;
  if (g && !g.error && !quiet) toast(g.ready ? `На GitHub есть ${esc(g.ready.version)}` : 'Новых релизов нет', 'info');
}

/* ── карточка GitHub ── */
const vuGh = (cls, icon, title, text, acts, extra = '') => `<div class="up-gh ${cls}"><div class="up-line"><span class="up-dot">${icon}</span><div><b>${title}</b><small>${text}</small></div>${acts ? `<div class="up-acts">${acts}</div>` : ''}</div>${extra}</div>`;
const vuAutoLive = () => `<label class="up-check"><input type="checkbox" ${VU.autoLive ? 'checked' : ''} data-on-change="vuAct" data-a-change='["auto","__checked"]'>Сразу раздавать клиентам <span class="up-hint">— иначе сначала проверьте на одной машине</span></label>`;

function vuJob(job) {
  const rows = (job.files || []).map(f => {
    const pct = f.size ? Math.round(f.received / f.size * 100) : 0;
    const st = f.state === 'done' ? '<span class="st done">✓ проверен</span>' : f.state === 'check' ? '<span class="st run">проверка суммы…</span>'
      : f.state === 'load' ? `<span class="st run">${pct}%</span>` : '<span class="st wait">в очереди</span>';
    return `<div class="up-file">${UX_I[f.system] || ''}<b>${VU_OS[f.system][0]}</b><span class="nm">${esc(f.name)}</span>${st}<div class="up-pbar"><i style="width:${f.state === 'done' ? 100 : pct}%"></i></div></div>`;
  }).join('');
  return vuGh('new', VU_I.down, `Загружаю ${esc(job.version)}`, 'Окно можно закрыть: загрузка идёт на сервере и продолжится',
    `<button class="btn btn-ghost btn-sm" ${vuBtn('cancel')}>Отменить</button>`, rows ? `<div class="up-files">${rows}</div>` : '');
}

function vuCard() {
  const d = VU.data, g = d.github, job = d.job;
  if (job?.state === 'run') return vuJob(job);
  if (job?.state === 'error') return vuGh('err', VU_I.warn, `${esc(job.version)} не загружена`, esc(job.error),
    `<button class="btn btn-ghost btn-sm" ${vuBtn('load', job.version)}>${VU_I.refresh}Повторить</button><button class="btn btn-ghost btn-sm" ${vuBtn('cancel')}>Закрыть</button>`);
  if (job?.state === 'done') {
    const x = vuVersion(job.version);
    if (x) return vuGh('ok', VU_I.check, `${esc(x.version)} загружена`,
      x.live ? 'Клиенты получат её при следующей проверке — в течение двух часов' : `Пока не раздаётся${d.live ? `: клиенты продолжают получать ${esc(d.live)}` : ''}`,
      `${x.live ? '' : `<button class="btn ux-solid btn-sm" ${vuBtn('live', x.version)}>Раздавать ${esc(x.version)}</button>`}<button class="btn btn-ghost btn-sm" ${vuBtn('pick', x.version)}>${VU_I.pc}На отдельные компьютеры</button><button class="btn btn-ghost btn-sm" ${vuBtn('check')}>${VU_I.refresh}Проверить</button><button class="btn btn-ghost btn-sm" ${vuBtn('cancel')}>Понятно</button>`);
  }
  if (VU.checking || (g.checking && !g.ready)) return vuGh('', VU_I.refresh.replace('<svg', '<svg class="ux-spin"'), 'Спрашиваю GitHub…', 'Ищу релиз новее загруженных', '');
  const again = `<button class="btn btn-ghost btn-sm" ${vuBtn('check')}>${VU_I.refresh}Проверить</button>`;
  if (g.ready) {
    const r = g.ready;
    return vuGh('new', VU_I.box, `На GitHub вышла ${esc(r.version)}${r.channel === 'beta' ? ' <span class="up-tag beta">бета</span>' : ''}`,
      `${vuDate(r.releasedAt, true)} · ${r.files.length} ${uxPlural(r.files.length, 'файл', 'файла', 'файлов')} · ${vuMB(r.files.reduce((n, f) => n + f.size, 0))}${r.notes ? ` · <button type="button" class="up-link" aria-expanded="${VU.notes}" ${vuBtn('notes')}>${VU.notes ? 'скрыть описание' : 'что нового'}</button>` : ''}`,
      `${again}<button class="btn ux-solid btn-sm" ${vuBtn('load', r.version)}>${VU_I.down}Загрузить</button>`,
      `${g.waiting ? `<small class="up-hint">Вышла и ${esc(g.waiting)}, но подписи ещё нет: проверьте через пару минут</small>` : ''}${g.error ? `<small class="up-hint">${esc(g.error)}: показано найденное раньше</small>` : ''}${VU.notes && r.notes ? `<div class="up-notes">${esc(r.notes)}</div>` : ''}${vuAutoLive()}`);
  }
  if (g.error) return vuGh('err', VU_I.warn, esc(g.error), d.versions.length ? 'Загруженные версии раздаются как обычно' : 'Повторите позже', again);
  if (g.waiting) return vuGh('', VU_I.box, `Вышла ${esc(g.waiting)}, подписи ещё нет`, 'GitHub подписывает релиз пару минут после выпуска', again);
  return vuGh('', VU_I.check, d.versions.length ? 'Новых релизов нет' : 'Подписанных релизов пока нет',
    `${g.checkedAt ? `проверено в ${uxClock(g.checkedAt)}` : 'ещё не проверялось'}<span class="up-wide"> · сервер сам проверяет раз в 6 часов</span>`, again);
}

/* ── сводка и список ── */
function vuSummary() {
  const d = VU.data, cur = d.live && vuVersion(d.live);
  return `<div class="up-sum">
    <div class="up-tile"><div class="l">Раздаётся</div><div class="v">${cur ? esc(cur.version) : '—'}${d.liveBeta ? `<small>бете ${esc(d.liveBeta)}</small>` : ''}</div>
      <div class="s">${cur ? `стоит на ${vuOn(cur.version)} из ${vuComputers().length} компьютеров в сети` : 'обновления отсюда не раздаются'}</div></div>
    <div class="up-tile"><div class="l">Скачиваний</div><div class="v">${d.downloads.total}<small>всего</small></div><div class="s">за сегодня ${d.downloads.today}</div></div>
    <div class="up-tile"><div class="l">Занято</div><div class="v">${vuSize(d.disk.used).replace(' ', '<small>')}</small></div><div class="s">${d.disk.free != null ? `на диске свободно ${vuSize(d.disk.free)}` : ''}</div></div></div>`;
}
const vuShown = () => VU.data.versions.filter(x => VU.filter === 'all' || x.channel === VU.filter);
function vuListHead() {
  const f = (k, t) => `<button type="button" aria-pressed="${VU.filter === k}" ${vuBtn('filter', k)}>${t}</button>`;
  const beta = VU.data.versions.some(x => x.channel === 'beta');
  return `<div class="up-lhead"><h4>Загруженные версии <span>${vuShown().length}</span></h4>
    ${beta ? `<div class="ub-sort" role="group" aria-label="Канал">${f('all', 'Все')}${f('stable', 'Стабильные')}${f('beta', 'Бета')}</div>` : ''}
    <button class="btn btn-ghost btn-sm" title="Удалить старые" aria-label="Удалить старые" ${vuBtn('clean')}>${VU_I.trash}<span class="up-wide">Удалить старые</span></button></div>`;
}
const vuTags = x => `${x.live ? '<span class="up-tag live"><i></i>раздаётся</span>' : ''}${x.channel === 'beta' ? '<span class="up-tag beta">бета</span>' : ''}${x.broken ? '<span class="up-tag wait">файлов нет</span>' : ''}`;
const vuStack = x => `<div class="up-stack" title="${x.files.map(f => `${VU_OS[f.system][0]} ${f.downloads}`).join(' · ')}">${x.files.map(f => f.downloads ? `<i style="flex:${f.downloads};background:${VU_OS[f.system][1]}"></i>` : '').join('')}</div>`;

function vuDetails(x) {
  return `<div class="up-more"><table class="up-tbl"><thead><tr><th>Система</th><th class="fh">Файл</th><th>Размер</th><th>Скачиваний</th><th></th></tr></thead><tbody>${x.files.map(f => `<tr>
    <td><span class="up-os"><i style="background:${VU_OS[f.system][1]}"></i>${VU_OS[f.system][0]}</span></td><td class="f" title="${esc(f.name)}">${esc(f.name)}</td><td>${vuMB(f.size)}</td><td><b>${f.downloads}</b></td>
    <td class="r">${x.broken ? '' : `<button class="ux-ibtn" title="Скачать себе" aria-label="Скачать ${esc(f.name)}" ${vuBtn('get', `${x.version}|${f.system}`)}>${VU_I.down}</button>`}</td></tr>`).join('')}</tbody></table>
    <div class="up-kv"><span>Загрузил: <b>${esc(x.addedBy || '—')}</b>, ${vuDate(x.addedAt, true)}</span><span>Размер: <b>${vuMB(x.size)}</b></span></div>
    ${x.notes ? `<div class="up-notes in">${esc(x.notes)}</div>` : ''}</div>`;
}

function vuList() {
  const comps = vuComputers();
  return `<div class="up-list">${vuShown().map(x => {
    const open = VU.open === x.version, n = x.downloads, on = vuOn(x.version);
    const live = x.live
      ? `<button class="btn btn-ghost btn-sm on" tabindex="-1">${VU_I.check}Раздаётся</button>`
      : `<button class="btn btn-primary btn-sm" ${x.broken ? 'disabled' : ''} ${vuBtn('live', x.version)}>Раздавать</button>`;
    return `<div class="up-card${x.live ? ' live' : ''}${open ? ' open' : ''}">
      <div class="up-row">
        <div class="up-ver"><b>${esc(x.version)}${vuTags(x)}</b><small>вышла ${vuDate(x.releasedAt)} · загружена ${vuDate(x.addedAt, true)}</small></div>
        <div class="up-dl"><div class="n">${VU_I.down}${n}</div>${n ? vuStack(x) : ''}<small>${uxPlural(n, 'скачивание', 'скачивания', 'скачиваний')}</small></div>
        <div class="up-ad"><div class="n">${on} из ${comps.length}</div><div class="up-meter"><i style="width:${comps.length ? on / comps.length * 100 : 0}%"></i></div><small>в сети на этой версии</small></div>
        <div class="up-btns">${live}<button class="ux-ibtn" title="Поставить на отдельные компьютеры" aria-label="Поставить ${esc(x.version)} на отдельные компьютеры" ${!x.broken && comps.some(c => vuFits(c, x)) ? '' : 'disabled'} ${vuBtn('pick', x.version)}>${VU_I.pc}</button>
          <button class="ux-ibtn" aria-label="Действия с версией ${esc(x.version)}" aria-haspopup="menu" aria-expanded="false" data-on-click="vuMenu" data-a-click="${esc(JSON.stringify(['__event', x.version]))}">${VU_I.more}</button>
          <button class="ux-ibtn up-chev" aria-label="Подробности ${esc(x.version)}" aria-expanded="${open}" ${vuBtn('open', x.version)}>${VU_I.chev}</button></div>
      </div>${open ? vuDetails(x) : ''}
    </div>`;
  }).join('') || '<div class="up-hint up-none">В этом канале версий нет</div>'}</div>`;
}

function vuRender() {
  const box = document.getElementById('up-box');
  if (!box || !vuOpened()) return;
  const d = VU.data;
  const body = VU.error && !d ? `<div class="up-empty">${VU_I.warn}<b>${esc(VU.error)}</b><p><button class="btn btn-ghost btn-sm" ${vuBtn('reload')}>Повторить</button></p></div>`
    : !d ? '<div class="up-hint up-none">Загрузка…</div>'
    : !d.versions.length ? `${vuCard()}<div class="up-empty">${VU_I.box}<b>На сервере пока нет версий</b><p>Пока здесь пусто, приложения обновляются с GitHub, как раньше. Загрузите релиз и включите раздачу — тогда они начнут брать обновления отсюда.</p></div>`
    : `${vuCard()}${vuSummary()}${vuListHead()}${vuList()}`;
  box.classList.toggle('up-short', !d?.versions.length);   // пустому окну высота по содержимому
  uxSet(box, `<div class="up-inner">
    <div class="up-head"><span class="up-ic">${VU_I.box}</span><div class="up-grow"><h3>Обновления приложения</h3><p>С GitHub на этот сервер, а с него клиентам</p></div>
      <button class="modal-close" aria-label="Закрыть" ${vuBtn('close')}>✕</button></div>
    <div class="up-body">${body}</div>
    <div class="up-foot">${VU_I.shield}<span>Релизы подписывает GitHub<span class="up-wide">, подпись проверяют сервер и каждое приложение</span></span></div></div>`);
}

/* ── действия ── */
function vuAskLive(x) {
  const now = x.channel === 'beta' ? VU.data.liveBeta : VU.data.live;
  const older = now && clGt(now, x.version);
  confirm(`Раздавать ${x.version}${x.channel === 'beta' ? ' бете' : ''}?`,
    older ? `Это версия старее нынешней ${esc(now)}. У кого уже стоит ${esc(now)}, назад не откатятся; остальные получат ${esc(x.version)}.`
      : `Приложения получат ${esc(x.version)} при следующей проверке, в течение двух часов. Срочно обновить тех, кто в сети, можно кнопкой на странице «Клиенты».`,
    () => vuSend('POST', `/${x.version}/live`, { on: true }));
}
function vuAskStop(x) {
  confirm(`Снять ${x.version} с раздачи?`,
    x.channel === 'beta' ? 'Бета-канал будет получать стабильную версию.' : 'Приложения перестанут получать обновления с этого сервера, пока вы не включите другую версию.',
    () => vuSend('POST', `/${x.version}/live`, { on: false }));
}
function vuAskDelete(x) {
  const last = VU.data.versions.length === 1;
  confirm(`Удалить ${x.version}?`,
    `${x.live ? `<b>Эта версия сейчас раздаётся.</b> ${last ? 'После удаления приложения снова будут брать обновления с GitHub.' : 'После удаления раздача выключится: включите другую версию отдельно.'}\n\n` : last ? 'Это последняя версия: приложения снова будут брать обновления с GitHub.\n\n' : ''}Освободится ${vuMB(x.size)}. Счётчик скачиваний этой версии пропадёт. Компьютеры, где она уже стоит, не изменятся.`,
    () => vuSend('DELETE', `/${x.version}`));
}
function vuAskClean() {
  const d = VU.data, keep = new Set([d.live, d.liveBeta, ...d.versions.filter(x => x.channel === 'stable').slice(0, 2).map(x => x.version)]);
  const old = d.versions.filter(x => !keep.has(x.version));
  if (!old.length) return toast('Удалять нечего: остались только раздаваемые и две последние', 'info');
  confirm('Удалить старые версии?',
    `Будут удалены ${esc(old.map(x => x.version).join(', '))} — освободится ${vuMB(old.reduce((n, x) => n + x.size, 0))}. Останутся раздаваемые и две последние стабильные.`,
    () => vuSend('POST', '/clean'));
}
function vuMenu(e, version) {
  const x = vuVersion(version);
  if (!x) return;
  uxOpenMenu(e, 'up' + version, `<button role="menuitem" ${vuBtn('show', version)}>${VU_I.notes}Что нового и файлы</button>
    ${x.live ? `<button role="menuitem" ${vuBtn('stop', version)}>${VU_I.stop}Снять с раздачи</button>` : ''}<hr><button role="menuitem" class="danger" ${vuBtn('del', version)}>${VU_I.trash}Удалить версию</button>`);
}
// Файл себе — с токеном, поэтому не ссылкой, а через fetch; в счётчик скачиваний не идёт
async function vuGet(version, system) {
  const f = vuVersion(version)?.files.find(x => x.system === system);
  if (!f) return;
  toast(`Скачиваю ${esc(f.name)}…`, 'info');
  try {
    const res = await fetch(`${VU_API}/${version}/file/${system}`, { headers: { Authorization: 'Bearer ' + token } });
    if (!res.ok) throw new Error();
    const a = document.createElement('a');
    a.href = URL.createObjectURL(await res.blob());
    a.download = f.name;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 30_000);
  } catch { toast('Не удалось скачать файл', 'error'); }
}

/* ── подтверждение обновления ── */
// list: [{ c, to, server }] — компьютер, до какой версии и откуда; note — что ещё стоит знать; run — отправить команду
function vuConfirm({ list, note = '', run }) {
  VU.confirm = { list, note, run, open: false };
  openModal('modal-upconfirm');
  vuConfirmRender();
}
const vuAvatar = (c, size) => avHtml(clName(c), size, size / 2, c.userId, null, false);
const vuSources = list => [[true, 'с сервера'], [false, 'с GitHub']]
  .map(([server, label]) => { const n = list.filter(x => x.server === server).length; return n ? `<span class="upc-src${server ? ' srv' : ''}">${list.length > 1 ? n + ' ' : ''}${label}</span>` : ''; }).join('');

function vuConfirmRender() {
  const box = document.getElementById('upc-box'), k = VU.confirm;
  if (!box || !k) return;
  const { list } = k, one = list.length === 1 ? list[0] : null;
  const targets = [...new Set(list.map(x => x.to))].sort((a, b) => (clGt(a, b) ? -1 : 1));
  const to = targets.length === 1 ? `До версии <b>${esc(targets[0])}</b>` : targets.length === 2 ? `До версий <b>${targets.map(esc).join(' и ')}</b>` : 'До разных версий';
  const rows = list.map(x => `<div class="upc-row">${vuAvatar(x.c, 32)}<span class="who"><b>${esc(clName(x.c))}</b><small>${esc(clHost(x.c))}</small></span>
    <span class="to"><span>${esc(x.c.clientVersion)} → <b>${esc(x.to)}</b></span><span class="upc-src${x.server ? ' srv' : ''}">${x.server ? 'с сервера' : 'с GitHub'}</span></span></div>`).join('');
  uxSet(box, `<div class="upc-inner">
    <div class="upc-mid"><span class="upc-ic">${UX_I.up}</span>
      <h3>${one ? `Обновить ${esc(clHost(one.c))}?` : `Обновить ${list.length} ${uxPlural(list.length, 'компьютер', 'компьютера', 'компьютеров')}?`}</h3>
      <p>${one ? `${esc(clName(one.c))}: ${esc(one.c.clientVersion)} → <b>${esc(one.to)}</b>` : to}<br>${one ? 'Перезапустится сам' : 'Перезапустятся сами'}, это около минуты.</p>
      ${one ? '' : `<div class="upc-stack">${list.slice(0, 7).map(x => vuAvatar(x.c, 36)).join('')}${list.length > 7 ? `<span class="more">+${list.length - 7}</span>` : ''}</div>`}
      <div class="upc-split">${vuSources(list)}</div>
      ${k.note ? `<p class="upc-note">${k.note}</p>` : ''}
      ${one ? '' : `<button type="button" class="up-link upc-toggle" aria-expanded="${k.open}" ${vuBtn('cf-list')}>${k.open ? 'Скрыть список' : 'Показать список'}</button>`}
      ${!one && k.open ? `<div class="upc-list">${rows}</div>` : ''}</div>
    <div class="upc-acts"><button class="btn ux-solid" ${vuBtn('cf-ok')}>${one ? 'Обновить' : 'Обновить все'}</button><button class="btn btn-ghost" ${vuBtn('cf-no')}>Отмена</button></div></div>`);
}

/* ── «поставить на компьютеры» ── */
function vuPickRender() {
  const box = document.getElementById('up-pick'), x = VU.pick && vuVersion(VU.pick.version);
  if (!box || !x) return;
  const comps = vuComputers(), fit = comps.filter(c => vuFits(c, x)), chosen = fit.filter(c => VU.pick.sel.has(c.connId));
  const why = c => !c.updates ? 'обновляется с GitHub' : clBusy(c) ? 'обновляется' : clPlain(c.clientVersion) === x.version ? 'уже стоит'
    : clGt(c.clientVersion, x.version) ? `новее: ${c.clientVersion}` : !x.files.some(f => f.system === c.osPlatform) ? 'нет файла' : c.clientVersion;
  const check = (on, disabled, action, arg) => `<input type="checkbox" ${on ? 'checked' : ''} ${disabled ? 'disabled' : ''} data-on-change="vuAct" data-a-change="${esc(JSON.stringify(arg === undefined ? [action] : [action, arg]))}">`;
  uxSet(box, `<div class="up-inner">
    <h3>Поставить ${esc(x.version)} на компьютеры</h3>
    <p>${x.live ? 'Эта версия раздаётся всем.' : `Получат только отмеченные. ${VU.data.live ? `Всем по-прежнему раздаётся ${esc(VU.data.live)}.` : 'Всем ничего не раздаётся.'}`}</p>
    <label class="up-pc all">${check(chosen.length && chosen.length === fit.length, !fit.length, 'pickall')}<b>Все подходящие</b><span>${fit.length}</span></label>
    <div class="up-pcs">${comps.map(c => `<label class="up-pc${vuFits(c, x) ? '' : ' off'}">${check(VU.pick.sel.has(c.connId) && vuFits(c, x), !vuFits(c, x), 'pickone', c.connId)}
      <b>${esc(clName(c))}<small>${esc(clHost(c))} · ${esc(uxOsName(c.osPlatform) || '—')}</small></b><span>${esc(why(c))}</span></label>`).join('') || '<div class="up-pc off"><b>Компьютеров в сети нет</b></div>'}</div>
    <div class="row"><button class="btn btn-ghost" ${vuBtn('nopick')}>Отмена</button><button class="btn ux-solid" ${chosen.length ? '' : 'disabled'} ${vuBtn('dopick')}>Обновить · ${chosen.length}</button></div></div>`);
}
async function vuInstall(version, connIds) {
  let r;
  try { r = await api('POST', VU_API + '/install', { version, connIds }); } catch { return false; }
  if (!r?.sent) { toast(esc(r?.error || 'Не удалось отправить команду'), 'error'); return false; }
  if (r.sent.length) toast(`Команда обновления отправлена: ${r.sent.length}`, 'success');
  if (r.skipped.length) toast(`Пропущено: ${r.skipped.length} — ${esc([...new Set(r.skipped.map(s => s.reason))].join(', '))}`, 'info');
  clPollProgress(true);
  return true;
}

function vuAct(action, arg) {
  const x = typeof arg === 'string' ? vuVersion(arg) : null;
  if (action !== 'open' && action !== 'filter') uxCloseMenu();
  switch (action) {
    case 'open-window': return vuOpen();
    case 'close': return vuClose();
    case 'reload': return vuLoad();
    case 'check': return vuCheck();
    case 'load': VU.notes = false; return vuSend('POST', '/load', { version: arg, live: VU.autoLive });
    case 'cancel': return vuSend('POST', '/load/cancel');
    case 'auto': VU.autoLive = !!arg; return;
    case 'notes': VU.notes = !VU.notes; return vuRender();
    case 'filter': VU.filter = arg; return vuRender();
    case 'open': VU.open = VU.open === arg ? null : arg; return vuRender();
    case 'show': VU.open = arg; return vuRender();
    case 'live': return x && vuAskLive(x);
    case 'stop': return x && vuAskStop(x);
    case 'del': return x && vuAskDelete(x);
    case 'clean': return vuAskClean();
    case 'get': return vuGet(...arg.split('|'));
    case 'pick': VU.pick = { version: arg, sel: new Set() }; openModal('modal-uppick'); return vuPickRender();
    case 'pickone': VU.pick.sel.has(arg) ? VU.pick.sel.delete(arg) : VU.pick.sel.add(arg); return vuPickRender();
    case 'pickall': {
      const v = vuVersion(VU.pick.version), fit = vuComputers().filter(c => vuFits(c, v)), all = fit.every(c => VU.pick.sel.has(c.connId));
      fit.forEach(c => (all ? VU.pick.sel.delete(c.connId) : VU.pick.sel.add(c.connId)));
      return vuPickRender();
    }
    case 'nopick': return closeModal('modal-uppick');
    case 'cf-list': VU.confirm.open = !VU.confirm.open; return vuConfirmRender();
    case 'cf-no': return closeModal('modal-upconfirm');
    case 'cf-ok': { const run = VU.confirm?.run; VU.confirm = null; closeModal('modal-upconfirm'); return run?.(); }
    case 'dopick': {
      const v = vuVersion(VU.pick.version);
      const ids = vuComputers().filter(c => vuFits(c, v) && VU.pick.sel.has(c.connId)).map(c => c.connId);
      closeModal('modal-uppick');
      return vuInstall(v.version, ids);
    }
  }
}
window.vuAct = vuAct;
window.vuMenu = vuMenu;
window.vuBackdrop = vuBackdrop;
