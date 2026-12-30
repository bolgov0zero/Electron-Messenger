// /m — сборка приложения по макету: оболочка с тремя вкладками и плавающей панелью, экран входа, навигация.
(function () {
  B.nav.init(stack);
  B.theme.init(); fit(); requestAnimationFrame(fit); setTimeout(fit, 300);
  // Значки вкладок — залитые, как в приложении на iPhone
  var GEAR = (function () {
    var p = ''; for (var i = 0; i < 32; i++) { var a = (i - .5) / 32 * 2 * Math.PI, r = i % 4 < 2 ? 11 : 8.6; p += (i ? 'L' : 'M') + (12 + r * Math.cos(a)).toFixed(2) + ' ' + (12 + r * Math.sin(a)).toFixed(2); }
    return '<path fill-rule="evenodd" d="' + p + 'ZM15.6 12a3.6 3.6 0 1 0-7.2 0 3.6 3.6 0 1 0 7.2 0Z"/>';
  })();
  var TABS = [['chats', 'Чаты', '<path d="M12 3C6.5 3 2.5 6.6 2.5 11c0 2.3 1.1 4.4 2.9 5.8-.1 1.5-.8 2.9-1.9 3.9 1.9.1 3.9-.5 5.4-1.7 1 .3 2 .4 3.1.4 5.5 0 9.5-3.7 9.5-8.4S17.5 3 12 3Z"/>'],
    ['contacts', 'Контакты', '<circle cx="8.5" cy="8" r="3.8"/><path d="M1.5 19c0-4 3-6 7-6s7 2 7 6Z"/><circle cx="17" cy="9" r="3"/><path d="M16.5 13.5c3.500 0 6 1.700 6 5.500h-5.300c0-2.300-.8-4.100-2.3-5.300.5-.1 1-.2 1.600-.2Z"/>'],
    ['settings', 'Настройки', GEAR]], shell = null, curTab = 'chats';

  function mountShell() {
    if (shell) return;
    shell = document.createElement('div'); shell.className = 'page base'; shell.hidden = true;
    shell.innerHTML = B.nav.edge + TABS.map(function (t) { return '<div class="tabview' + (t[0] === 'chats' ? ' on' : '') + '" data-tab="' + t[0] + '"></div>'; }).join('') +
      '<div class="tabbar glass" id="tabbar"><i class="tblens"></i>' + TABS.map(function (t, i) { return '<button class="tb' + (i ? '' : ' on') + '" data-tab="' + t[0] + '" aria-label="' + t[1] + '"><svg class="i fill" viewBox="0 0 24 24" aria-hidden="true">' + t[2] + '</svg><span>' + t[1] + '</span>' + (t[0] === 'chats' ? '<b class="bd" id="chbd" style="display:none"></b>' : '') + '</button>'; }).join('') + '</div>';
    B.nav.setRoot(shell);
    B.ui.chatlist.mount($('.tabview[data-tab="chats"]', shell)); B.ui.contacts.mount($('.tabview[data-tab="contacts"]', shell)); B.ui.settings.mount($('.tabview[data-tab="settings"]', shell));
    shell.addEventListener('click', function (e) { var b = e.target.closest('.tb'); if (b) setTab(b.dataset.tab); });
    B.ui.spaces.attach($('.tabview[data-tab="contacts"]', shell));
    lens($('#tabbar', shell));
  }
  // «Линза» панели вкладок: тянется пальцем и садится на ближайшую вкладку
  function lens(bar) {
    var l = $('.tblens', bar), g = null;
    function at(e) { var r = bar.getBoundingClientRect(); return Math.max(0, Math.min(TABS.length - 1, (e.clientX - r.left) / r.width * TABS.length - .5)); }
    bar.addEventListener('pointerdown', function (e) { if (e.button > 0) return; g = { x: e.clientX, id: e.pointerId, moved: false }; l.classList.add('lift'); });
    bar.addEventListener('pointermove', function (e) {
      if (!g || e.pointerId !== g.id) return;
      if (!g.moved) { if (Math.abs(e.clientX - g.x) < 6) return; g.moved = true; l.classList.add('drag'); try { bar.setPointerCapture(g.id); } catch (_) {} }
      l.style.transform = 'translateX(' + at(e) * 100 + '%)';
    });
    function end(e) {
      if (!g || e.pointerId !== g.id) return; var moved = g.moved; g = null;
      l.classList.remove('drag'); l.style.transform = '';
      if (moved && e.type === 'pointerup') setTab(TABS[Math.round(at(e))][0]);
      setTimeout(function () { if (!g) l.classList.remove('lift'); }, 260);
    }
    bar.addEventListener('pointerup', end); bar.addEventListener('pointercancel', end);
  }
  function setTab(t) {
    if (!shell) return; var prev = curTab; curTab = t;
    $('#tabbar', shell).style.setProperty('--at', TABS.findIndex(function (x) { return x[0] === t; }));
    if (prev !== t) { B.ui.chatlist.closeSwipe(); B.ui.spaces.close(); }
    $$('.tb', shell).forEach(function (b) { b.classList.toggle('on', b.dataset.tab === t); });
    $$('.tabview', shell).forEach(function (v) { var on = v.dataset.tab === t; v.classList.toggle('on', on); v.classList.toggle('out', !on && TABS.findIndex(function (x) { return x[0] === v.dataset.tab; }) < TABS.findIndex(function (x) { return x[0] === t; })); });
    if (prev !== t) hideKb();
  }
  B.setTab = setTab;
  function showShell() { mountShell(); B.ui.login.hide(); shell.hidden = false; B.ui.chatlist.render(); B.ui.settings.render(); }
  function showLogin() { if (shell) { shell.hidden = true; B.nav.popToRoot(); } B.ui.login.show(); }

  B.lightbox.init(phone);
  B.ui.login.mount(phone);
  B.bus.on('app:login', showLogin);
  B.bus.on('auth:logout', showLogin);
  B.bus.on('app:ready', showShell);
  // Нажатие на push-уведомление открывает нужный чат
  B.onOpenChat = function (id) { if (B.find(id)) B.openChat(id); };
  B.bus.on('app:ready', function () { if (B.S.pendingOpenChatId) { var id = B.S.pendingOpenChatId; B.S.pendingOpenChatId = null; if (B.find(id)) B.openChat(id); } });
  B.app.start();
})();
