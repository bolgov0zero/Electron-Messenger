// /m — экран входа, как в приложении на iPhone. Логику входа делает B.auth.login, здесь только вид и ввод.
B.ui = B.ui || {};
B.ui.login = {
  el: null,
  mount: function (host) {
    var el = this.el = document.createElement('div');
    el.className = 'login'; el.hidden = true;
    // Та же форма, что в приложении на iPhone; адрес сервера не спрашиваем — страница открыта с него
    var row = function (label, input) { return '<label class="lg-row"><span>' + label + '</span>' + input + '</label>'; };
    el.innerHTML = B.nav.edge +
      '<div class="login-in"><div class="lg-ic"><svg viewBox="0 0 24 24" width="40" height="40" fill="currentColor" aria-hidden="true"><path d="M12 3C6.5 3 2.5 6.6 2.5 11c0 2.3 1.1 4.4 2.9 5.8-.1 1.5-.8 2.9-1.9 3.9 1.9.1 3.9-.5 5.4-1.7 1 .3 2 .4 3.1.4 5.5 0 9.5-3.7 9.5-8.4S17.5 3 12 3Z"/></svg></div>' +
      '<h1>Electron Messenger</h1><p class="sub">Войдите в учётную запись вашего сервера</p><div class="lg-card">' +
      row('Логин', '<input id="l-user" type="text" placeholder="username" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="next">') +
      row('Пароль', '<input id="l-pass" type="password" placeholder="Обязательно" autocomplete="current-password" enterkeyhint="go">') +
      '</div><div class="err" id="l-err" role="alert"></div><button class="abtn pri" id="l-btn" type="button">Войти</button>' +
      '<div class="lg-ver">v' + B.esc((window.APP_VERSION || '').replace('?v=', '')) + '</div></div>';
    host.appendChild(el);
    var user = $('#l-user', el), pass = $('#l-pass', el), btn = $('#l-btn', el), err = $('#l-err', el);
    var submit = async function () {
      var u = user.value.trim(), p = pass.value;
      btn.disabled = true; btn.textContent = 'Подключение…'; err.textContent = '';
      var r = await B.auth.login(u, p);
      if (r.ok) { pass.value = ''; hideKb(); await B.app.enter(); } else err.textContent = r.error;
      btn.disabled = false; btn.textContent = 'Войти';
    };
    btn.addEventListener('click', submit);
    [user, pass].forEach(function (i) { i.addEventListener('focus', function () { showKb(); }); });
    user.addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); pass.focus(); } });
    pass.addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); submit(); } });
  },
  show: function () { this.el.hidden = false; },
  hide: function () { this.el.hidden = true; }
};
