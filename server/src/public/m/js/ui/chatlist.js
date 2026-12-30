// /m — вкладка «Чаты», как в приложении на iPhone: крупный заголовок, поиск, фильтр, разделы, действия по смахиванию
// и меню по долгому нажатию. Папки и пространства — в боковой панели (spaces.js).
// Данные и действия — B.chats (core/chats.js).
B.ui = B.ui || {};
B.ui.chatlist = (function () {
  var v, scroller, dyn, bar, input, seg, swipe, again = false;
  // Фильтр под поиском — тот же, что в приложении
  var FILTERS = [['all', 'Все', 'Нет чатов'], ['unread', 'Новые', 'Нет новых сообщений'], ['direct', 'Личные', 'Нет личных чатов'], ['group', 'Группы', 'Нет групп']];
  var FKEY = 'm_list_filter', filter = 'all';
  try { var saved = localStorage.getItem(FKEY); if (FILTERS.some(function (f) { return f[0] === saved; })) filter = saved; } catch (e) {}
  function filtered(c) {
    if (q || filter === 'all') return true;
    if (filter === 'unread') return (c.unread || 0) + (c.unread_mentions || 0) > 0;
    return c.type === filter;
  }
  // Заголовок: выбранная папка или пространство
  function title() {
    var f = B.folders.filter === 'all' ? null : B.folders.byId(B.folders.filter);
    return f ? f.name : B.spaces.active() !== null ? B.spaces.label() : 'Чаты';
  }
  var q = '', results = null, searchT = 0, renderT = 0;
  // «Раскрытие»: комната, темы которой открыты под ней; fresh — ещё не проиграно раскрытие
  var opened = 0, fresh = false;
  var CHEVRON = '<span class="st tm-chev"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m9 6 6 6-6 6"/></svg></span>';

  function topicSub(t) {
    var u = t.unread || 0, lm = t.last_message;
    return '<button class="row tm-sub" data-topic="' + t.id + '">' + B.avatar.html({ id: t.id, chat: t.id, text: '#', sq: true }) + '<div class="rt"><div class="r1"><b>' + B.esc(t.name) + '</b><span class="tm' + (u ? ' new' : '') + '">' + (lm ? B.fmt.chatListTime(lm.sent_at) : '') + '</span>' +
      ((t.unread_mentions || 0) ? '<span class="bd at">@</span>' : u ? '<span class="bd">' + (u > 99 ? '99+' : u) + '</span>' : '') + '</div></div></button>';
  }
  function unfolded(c) {
    if (TopicsMotion.get() !== 'unfold' || !c.has_topics || c.id !== opened) return '';
    return '<div class="tm-subs">' + B.chats.topicsOf(c.id).map(topicSub).join('') + '</div>';
  }
  function grow(box, open) {
    if (!box.animate || matchMedia('(prefers-reduced-motion: reduce)').matches) return null;
    var h = box.scrollHeight + 'px';
    return box.animate(open ? [{ height: '0px' }, { height: h }] : [{ height: h }, { height: '0px' }], { duration: 450, easing: 'cubic-bezier(.4,0,.2,1)', fill: open ? 'none' : 'forwards' });
  }
  // Нажали на комнату: раскрыть её темы или свернуть. false — раскрывать негде (другая вкладка, комнаты нет в списке)
  function unfold(id) {
    if (!v || !v.classList.contains('on') || !dyn.querySelector('.row[data-id="' + id + '"]')) return false;
    if (opened === id) {
      var box = $('.tm-subs', dyn), done = function () { opened = 0; render(); }, a = box && grow(box, false);
      if (a) a.onfinish = done; else done();
      return true;
    }
    opened = id; fresh = true; render();
    B.chats.loadTopics(id).then(schedule);
    return true;
  }

  function tagInk(t) {   // цвет тега человека: те же оттенки, что в веб клиенте
    var n = AvColor.tagIndex(t);
    return n ? 'color:rgb(var(--tag-' + n + '))' : '';
  }
  B.tagInk = tagInk;

  function tick(lm) {
    if (lm.undelivered || !lm.status || !lm.status.total) return '';
    var all = lm.status.read >= lm.status.total;
    var part = !all && lm.status.read > 0;   // прочитали не все: первая галочка синяя
    return '<span class="st' + (all ? ' rd' : part ? ' part' : '') + '">' + I(all || part || lm.status.delivered ? 'checks' : 'check') + '</span>';
  }
  function chatRow(c, pin) {
    var arrow = !!c.has_topics;
    var lm = c.last_message, mine = lm && lm.sender_id === B.S.user.id, u = c.unread || 0, men = c.unread_mentions || 0, ty = B.typing.names(c.id), dm = c.type === 'direct';
    var pv;
    if (ty.length) pv = '<i>' + B.esc(B.typing.label(ty, true, c.id)) + '</i>';
    else if (c.invite) pv = '<i>Приглашение в ' + B.msgs.fedKind(c) + '</i>';
    else if (c.is_secret) pv = '<i>Скрытый чат</i>';
    else pv = (!dm && lm && !mine && !lm.deleted && lm.sender_name ? '<i>' + B.esc(String(lm.sender_name).split(' ')[0]) + ': </i>' : '') + B.esc(((mine ? 'Вы: ' : '') + B.chats.preview(c)).slice(0, 220));
    var bd = men ? '<span class="bd at' + (c.muted ? ' mute' : '') + '">@</span>' : u ? '<span class="bd' + (c.muted ? ' mute' : '') + '">' + (u > 99 ? '99+' : u) + '</span>' : '';
    var marks = (c.pinned ? '<span class="st">' + I('pin') + '</span>' : '') + (c.muted ? '<span class="st">' + I('bellOff') + '</span>' : '') +
      (window.Calls && Calls.inCall && Calls.inCall(c.id) ? '<span class="st live">' + I('phone') + '</span>' : '') + (mine && lm ? tick(lm) : '');
    return '<button class="row' + (pin ? ' pinned' : '') + (arrow && c.id === opened ? ' tm-open-room' : '') + '" data-id="' + c.id + '">' + B.avatar.chat(c) + '<div class="rt"><div class="r1"><b>' + (c.is_secret ? I('lock') + ' ' : '') + B.esc(B.chatName(c)) + '</b>' + marks +
      '<span class="tm' + (u && !c.muted ? ' new' : '') + '">' + (lm ? B.fmt.chatListTime(lm.sent_at) : '') + '</span>' + (arrow ? CHEVRON : '') + '</div>' +
      '<div class="r2"><span class="pv">' + pv + '</span>' + bd + '</div></div></button>';
  }
  function msgRow(r) {
    var c = B.find(r.chat_id), title = c ? B.chatName(c) : (r.sender_name || '');
    var snip = B.esc(r.sender_is_bot ? Fmt.botText(r.snippet) : r.snippet || '').replace(/\x01/g, '<mark>').replace(/\x02/g, '</mark>');
    return '<button class="row" data-id="' + r.chat_id + '" data-msg="' + r.id + '">' + B.avatar.user(r.sender_id || 0, r.sender_name || '?', 0, true) + '<div class="rt"><div class="r1"><b>' + B.esc(title) + '</b><span class="tm">' + B.fmt.chatListTime(r.sent_at) + '</span></div>' +
      '<div class="r2"><span class="pv"><i>' + B.esc(r.sender_name || '') + ': </i>' + snip + '</span></div></div></button>';
  }
  function listHtml() {
    var g = B.chats.groups(q), h = '';
    var rooms = g.rooms.filter(filtered), pinned = g.pinned.filter(filtered), rest = g.rest.filter(filtered);
    var sect = function (label, rows) { return rows ? (label ? '<div class="gh">' + label + '</div>' : '') + '<div class="grp">' + rows + '</div>' : ''; };
    h += sect('Комнаты', rooms.map(function (c) { return chatRow(c) + unfolded(c); }).join(''));
    h += sect('Закреплённые', pinned.map(function (c) { return chatRow(c, 1); }).join(''));
    h += sect(rooms.length || pinned.length ? 'Чаты' : '', rest.map(function (c) { return chatRow(c); }).join(''));
    if (q && results && results.length) h += sect('Сообщения', results.map(msgRow).join(''));
    if (!h) {
      var none = FILTERS.filter(function (f) { return f[0] === filter; })[0][2];
      h = '<div class="empty"><b>' + (q ? 'Ничего не найдено' : B.S.chats.length ? none : 'Чатов пока нет') + '</b>' + (B.S.chats.length ? '' : '<span>Начните разговор кнопкой в углу</span>') + '</div>';
    }
    return h;
  }
  // Пока пользователь листает/печатает, шапка (чипы, баннеры) собирается отдельно от списка
  function barHtml() {
    var h = '';
    if (B.conn && B.conn.state === 'offline') h += '<div class="nbanner glass">' + I('bellOff') + '<span><b>Нет связи с сервером.</b> Показаны сохранённые чаты.</span></div>';
    if (B.push.shouldAsk() && !q) h += '<div class="nbanner glass">' + I('bell') + '<span>Разрешите уведомления, чтобы получать сообщения в фоне. <b data-act="allow">Разрешить</b></span><button class="ibtn" data-act="hidepush" aria-label="Закрыть">' + I('x') + '</button></div>';
    return h;
  }
  // Заголовок и кнопка боковой панели (на ней — значок выбранной папки или буквы пространства)
  function head() {
    var t = title(), big = $('.lt', v), small = $('.nt span', v);
    big.textContent = t; small.textContent = t;
    $('[data-act="drawer"]', v).innerHTML = B.ui.spaces.face();
  }
  function paintSeg() {
    var i = FILTERS.findIndex(function (f) { return f[0] === filter; });
    seg.style.setProperty('--at', i);
    $$('button', seg).forEach(function (b) { b.classList.toggle('on', b.dataset.f === filter); });
    seg.parentNode.hidden = !!q;
  }
  function render() {
    if (!dyn) return;
    if (swipe.dragging()) { again = true; return; }   // палец тянет строку: перерисуем после
    again = false;
    head(); paintSeg();
    bar.innerHTML = barHtml(); dyn.innerHTML = listHtml();
    B.avatar.apply(dyn); badge();
    var subs = fresh && $('.tm-subs', dyn);
    if (subs && subs.children.length) { fresh = false; grow(subs, true); }
    swipe.restore(); stuck();
  }
  function schedule() { if (renderT) return; renderT = setTimeout(function () { renderT = 0; render(); }, 30); }
  // Фильтр прилип под шапкой: тогда размытый край под шапкой рисует он, вместе с собой
  function stuck() {
    var w = seg.parentNode;
    w.classList.toggle('stuck', !w.hidden && scroller.scrollTop > 0 && w.getBoundingClientRect().top - scroller.getBoundingClientRect().top <= parseFloat(getComputedStyle(scroller).paddingTop) * sc + 1);
  }
  // Действия по смахиванию: [слева, справа], крайнее справа — удаление
  function swipeActions(row) {
    var c = B.find(+row.dataset.id); if (!c) return null;
    var canDel = c.type !== 'room' || !!c.fed_mirror, left = [], right = [];
    if (c.unread || c.unread_mentions) left.push({ l: 'Прочитать', i: 'checks', c: 'var(--accent-fill)', f: async function () { if (!(await B.chats.markRead(c.id))) B.toast.show('Нет связи с сервером', 'x'); } });
    if (c.type !== 'room') left.push({ l: c.pinned ? 'Открепить' : 'Закрепить', i: 'pin', c: '#ff9f0a', f: function () { B.chats.pin(c.id); } });
    right.push({ l: 'Ещё', i: 'dotsH', c: '#8e8e93', f: function () { var r = dyn.querySelector('.row[data-id="' + c.id + '"]'); if (r) chatMenu(r); } });
    right.push({ l: c.muted ? 'Звук' : 'Без звука', i: c.muted ? 'bell' : 'bellOff', c: '#5e5ce6', f: function () { B.chats.mute(c.id); } });
    if (canDel) right.push({ l: c.type === 'group' ? 'Выйти' : 'Удалить', i: c.type === 'group' ? 'logout' : 'trash', c: 'var(--danger)', f: function () { askDelete(c); } });
    return [left, right];
  }
  function badge() {
    var b = $('#chbd'); if (!b) return;
    var n = B.S.chats.filter(function (c) { return !c.parent_id && !c.muted; }).reduce(function (s, c) { return s + (c.unread || 0); }, 0);
    b.textContent = n > 99 ? '99+' : n; b.style.display = n ? '' : 'none';
  }

  // Меню чата: размытый фон, строка поднята, меню рядом
  function chatMenu(row) {
    var c = B.find(+row.dataset.id); if (!c || row.dataset.msg) return;
    swipe.close();
    var canDel = c.type !== 'room' || !!c.fed_mirror;
    var items = [
      { l: c.pinned ? 'Открепить' : 'Закрепить', i: 'pin', f: function () { B.chats.pin(c.id); } },
      { l: c.muted ? 'Включить звук' : 'Без звука', i: c.muted ? 'bell' : 'bellOff', f: function () { B.chats.mute(c.id); } },
      { l: 'В папку…', i: 'folder', f: function () { if (B.folders.list.length) B.ui.folders.chatSheet(c.id); else B.ui.folders.editor(null, { chatId: c.id }); } }
    ];
    if (canDel) {
      items.push({ sp: 1 });
      items.push({ l: 'Удалить', i: 'trash', d: 1, f: function () { askDelete(c); } });
    }
    if (c.unread || c.unread_mentions) items.unshift({ l: 'Прочитать', i: 'checks', f: async function () { if (!(await B.chats.markRead(c.id))) B.toast.show('Нет связи с сервером', 'x'); } });
    try { navigator.vibrate && navigator.vibrate(10); } catch (_) {}
    B.menu.open(row, items);
  }
  function askDelete(c) {
    if (c.type === 'room' && !c.fed_mirror) { B.toast.show('Комнатами управляют администраторы', 'info'); return; }
    B.actions.confirm('Удалить чат?', c.is_secret ? '' : 'Переписка исчезнет из списка.', 'Удалить', async function () {
      if (c.is_secret) { await B.secret.remove(c.id); return; }
      if (!(await B.chats.leave(c.id))) B.toast.show('Не удалось удалить', 'x');
      else B.toast.show('Чат удалён', 'trash');
    });
  }
  function onInput() {
    q = input.value.trim().toLowerCase(); results = null; clearTimeout(searchT);
    swipe.close(); paintSeg(); dyn.innerHTML = listHtml(); bar.innerHTML = barHtml(); B.avatar.apply(dyn);
    if (q.length < 2) return;
    var t = input.value.trim();
    searchT = setTimeout(async function () {
      var r = await B.chats.searchMessages(t); if (input.value.trim() !== t) return;
      results = r; dyn.innerHTML = listHtml(); B.avatar.apply(dyn);
    }, 300);
  }

  function mount(el) {
    v = el;
    // Как «Контакты» и настройки: крупный заголовок лежит в ленте и при прокрутке уходит в шапку; фильтр липнет под шапкой
    v.innerHTML = '<div class="nav lg"><button class="nb glass gi" data-act="drawer" aria-label="Пространства и папки"></button><div class="nt"><span>Чаты</span></div><div class="nr"><button class="nb glass gi" data-act="compose" aria-label="Новый чат">' + I('edit') + '</button></div></div>' +
      '<div class="scroll"><h1 class="lt">Чаты</h1><label class="srch">' + I('search') + '<input id="cq" placeholder="Поиск" autocomplete="off" autocapitalize="none" enterkeyhint="search"></label><div id="cbar"></div>' +
      '<div class="fseg"><div class="fs4 glass"><i></i>' + FILTERS.map(function (f) { return '<button data-f="' + f[0] + '">' + f[1] + '</button>'; }).join('') + '</div></div><div id="clist"></div></div>';
    scroller = $('.scroll', v); dyn = $('#clist', v); bar = $('#cbar', v); input = $('#cq', v); seg = $('.fs4', v);
    swipe = B.ui.swipe(scroller, swipeActions, function () { if (again) render(); });
    B.nav.watch(v); scroller.addEventListener('scroll', stuck, { passive: true });
    input.addEventListener('input', onInput); input.addEventListener('focus', function () { showKb(); }); input.addEventListener('keydown', function (e) { if (e.key === 'Enter') input.blur(); });
    v.addEventListener('click', function (e) {
      var fi = e.target.closest('[data-f]');
      if (fi) { swipe.close(); filter = fi.dataset.f; try { localStorage.setItem(FKEY, filter); } catch (_) {} render(); return; }
      var a = e.target.closest('[data-act]');
      if (a) {
        var k = a.dataset.act;
        if (k === 'compose') B.ui.groups.newChat();
        else if (k === 'drawer') B.ui.spaces.open();
        else if (k === 'allow') B.push.request().then(render); else if (k === 'hidepush') { B.push.dismissAsk(); render(); }
        return;
      }
      var sub = e.target.closest('[data-topic]'); if (sub) { hideKb(); B.ui.chat.open(+sub.dataset.topic); return; }
      var r = e.target.closest('.row'); if (r) { hideKb(); B.openChat(+r.dataset.id, r.dataset.msg ? +r.dataset.msg : undefined); }
    });
    longPress(v, '.row', chatMenu);
    B.ui.spaces.attach(v);
    render();
  }
  ['chats:changed', 'folders:changed', 'spaces:changed', 'presence:changed', 'typing:changed', 'conn:changed'].forEach(function (ev) { B.bus.on(ev, schedule); });
  B.bus.on('avatar:updated', function () { B.avatar.clearCache(); schedule(); });
  B.bus.on('app:ready', function () { if (dyn) render(); });
  B.bus.on('auth:logout', function () { opened = 0; if (dyn) { dyn.innerHTML = ''; bar.innerHTML = ''; } });
  return { mount: mount, render: render, unfold: unfold, closeSwipe: function () { if (swipe) swipe.close(); } };
})();
