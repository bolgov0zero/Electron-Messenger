// /m — боковая панель, как в приложении на iPhone: профиль, пространства и папки. Выезжает поверх списка слева:
// кнопкой в шапке «Чатов» или от левого края за пальцем; закрывается нажатием мимо, выбором или смахиванием влево.
B.ui = B.ui || {};
B.ui.spaces = (function () {
  var SP = B.spaces, F = B.folders, esc = B.esc;
  var COLORS = ['#30b46c', '#8e6cf0', '#f0a030', '#ec5b8f', '#2fb8c4', '#e8604c'];
  var shade = null, panel = null, isOpen = false, hideT = null;
  function ini(n) { var w = String(n || '?').trim().split(/\s+/); return ((w[0] || '?')[0] + (w.length > 1 ? w[1][0] : (w[0][1] || ''))).toUpperCase(); }
  function spaceColor(id) { var i = SP.list.findIndex(function (s) { return s.id === id; }); return COLORS[(i < 0 ? 0 : i) % COLORS.length]; }
  function chats() { return B.S.chats.filter(function (c) { return !c.parent_id && !c.muted && !c.invite; }); }

  // Значок на кнопке в шапке: выбранная папка, буквы пространства или общий вид
  function face() {
    var f = F.filter === 'all' ? null : F.byId(F.filter);
    if (f) return '<span style="display:flex;color:' + f.color + '">' + FI(f.icon || 'folder') + '</span>';
    var id = SP.active(), s = id === null ? null : SP.byId(id);
    if (s) return '<b class="dr-face" style="color:' + spaceColor(id) + '">' + esc(ini(s.name)) + '</b>';
    return '<span style="display:flex;color:var(--accent-ink)">' + B.ic('grid', 22, 2) + '</span>';
  }

  function row(key, icon, name, on, n) {
    return '<button class="dr-row' + (on ? ' on' : '') + '" ' + key + '><span class="dr-ic">' + icon + '</span><span class="dr-t">' + esc(name) + '</span>' + (n ? '<span class="dr-n">' + (n > 999 ? '999+' : n) + '</span>' : '') + '</button>';
  }
  function paint() {
    if (!panel) return;
    var u = B.S.user || {};
    var h = '<button class="dr-me" data-me>' + (u.id ? B.avatar.user(u.id, u.display_name || '', 0, true) : '') + '<span class="dr-who"><b>' + esc(u.display_name || '') + '</b><small>' + esc(location.host) + '</small></span>' + I('chevRight') + '</button>';
    if (SP.shown()) {
      h += '<div class="dr-h">Пространства</div>' +
        row('data-sp="all"', '<span style="display:flex;color:var(--accent-ink)">' + B.ic('grid', 22, 2) + '</span>', 'Общий вид', SP.filter === 'all', SP.unread('all')) +
        SP.list.map(function (s) { return row('data-sp="' + s.id + '"', '<b class="dr-sq" style="background:' + spaceColor(s.id) + '">' + esc(ini(s.name)) + '</b>', s.name, SP.filter === s.id, SP.unread(s.id)); }).join('');
    }
    if (F.list.length) {
      var inAny = chats().filter(function (c) { return F.list.some(function (f) { return f.chat_ids.indexOf(c.id) >= 0; }); }).reduce(function (s, c) { return s + (c.unread || 0); }, 0);
      h += '<div class="dr-h">Папки</div>' + row('data-fo="all"', '<span style="display:flex;color:var(--accent-ink)">' + FI('chat') + '</span>', 'Все чаты', F.filter === 'all', inAny) +
        F.list.map(function (f) { return row('data-fo="' + f.id + '"', '<span style="display:flex;color:' + f.color + '">' + FI(f.icon || 'folder') + '</span>', f.name, F.filter === f.id, F.unread(f)); }).join('');
    }
    var y = panel.firstChild.scrollTop;
    panel.firstChild.innerHTML = h; panel.firstChild.scrollTop = y;
    B.avatar.apply(panel);
  }

  function ensure() {
    var shell = document.querySelector('.page.base'); if (!shell) return false;
    if (panel && panel.isConnected) return true;
    shade = document.createElement('div'); shade.className = 'dr-shade';
    panel = document.createElement('div'); panel.className = 'drawer glass-pop'; panel.innerHTML = '<div class="dr-in"></div>';
    shell.append(shade, panel);
    shade.addEventListener('click', close);
    drag(shade); drag(panel);
    // Сначала отмечается нажатая строка и меняется список под панелью, потом панель плавно уезжает
    var later = function () { setTimeout(close, 160); };
    panel.addEventListener('click', function (e) {
      if (e.target.closest('[data-me]')) { close(); B.setTab('settings'); B.ui.settings.openMe(); return; }
      var s = e.target.closest('[data-sp]'), f = e.target.closest('[data-fo]');
      if (s) { SP.select(s.dataset.sp === 'all' ? 'all' : +s.dataset.sp); paint(); later(); }
      else if (f) { F.select(f.dataset.fo === 'all' ? 'all' : +f.dataset.fo); paint(); later(); }
    });
    longPress(panel, '[data-fo]', function (el) { var f = F.byId(+el.dataset.fo); if (f) { close(); B.ui.folders.editor(f); } });
    return true;
  }
  function width() { return panel.offsetWidth + 16; }
  // p: 0 — спрятана, 1 — открыта
  function place(p, anim) {
    panel.classList.toggle('drag', !anim); shade.classList.toggle('drag', !anim);
    panel.style.transform = 'translateX(' + (p - 1) * (width() + 24) + 'px)'; shade.style.opacity = p;
  }
  function show() { clearTimeout(hideT); panel.style.visibility = shade.style.visibility = 'visible'; }
  function open() {
    if (B.nav.depth() > 1 || !ensure()) return;
    hideKb(); B.ui.chatlist.closeSwipe(); paint(); show(); isOpen = true; shade.classList.add('on');
    void panel.offsetWidth; place(1, true);
  }
  function close() {
    if (!panel || (!isOpen && panel.style.visibility !== 'visible')) return;
    isOpen = false; shade.classList.remove('on'); place(0, true);
    clearTimeout(hideT);
    hideT = setTimeout(function () { if (!isOpen) panel.style.visibility = shade.style.visibility = 'hidden'; }, 420);
  }

  // Панель идёт за пальцем: от края списка — открывается, по ней самой и по затемнению влево — закрывается
  function drag(el) {
    var G = null, opening = el !== panel && el !== shade, noClick = 0;
    el.addEventListener('pointerdown', function (e) {
      if (e.pointerType === 'mouse' && e.button !== 0) return;
      if (opening && (isOpen || B.nav.depth() > 1 || (e.clientX - phone.getBoundingClientRect().left) / sc > 24 || e.target.closest('input,textarea'))) return;
      G = { id: e.pointerId, x: e.clientX, y: e.clientY, on: false, p: 0, t: performance.now(), lx: e.clientX, v: 0 };
    }, true);
    el.addEventListener('pointermove', function (e) {
      if (!G || e.pointerId !== G.id) return;
      var dx = (e.clientX - G.x) / sc, dy = (e.clientY - G.y) / sc;
      if (!G.on) {
        if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
        if (Math.abs(dx) < Math.abs(dy) * 1.2 || (opening ? dx < 0 : dx > 0) || !ensure()) { G = null; return; }
        G.on = true; if (opening) paint(); show();
        try { el.setPointerCapture(G.id); } catch (_) {}
      }
      e.stopPropagation();
      var now = performance.now();
      G.v = (e.clientX - G.lx) / Math.max(1, now - G.t); G.lx = e.clientX; G.t = now;
      G.p = Math.max(0, Math.min(1, (opening ? 0 : 1) + dx / width())); place(G.p, false);
    }, true);
    var up = function (e) {
      if (!G || e.pointerId !== G.id) return; var g = G; G = null;
      if (!g.on) return;
      noClick = performance.now() + 400;
      var to = Math.abs(g.v) > .5 ? g.v > 0 : g.p > .5;
      if (e.type === 'pointercancel') to = !opening;
      isOpen = true; if (to) { shade.classList.add('on'); place(1, true); } else close();
    };
    el.addEventListener('pointerup', up, true); el.addEventListener('pointercancel', up, true);
    el.addEventListener('click', function (e) { if (performance.now() < noClick) { e.stopPropagation(); e.preventDefault(); } }, true);
  }
  ['spaces:changed', 'folders:changed', 'chats:changed'].forEach(function (ev) { B.bus.on(ev, function () { if (isOpen) paint(); }); });
  B.bus.on('nav:changed', function () { if (isOpen && B.nav.depth() > 1) close(); });
  B.bus.on('auth:logout', close);
  return { open: open, close: close, attach: drag, face: face };
})();
