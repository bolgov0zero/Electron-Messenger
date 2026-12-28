// Переход от списка чатов к темам комнаты. Четыре вида на выбор («Внешний вид» → «Открытие тем в комнате»):
// сдвиг, каскад и колонка чатов — слой .stage-topics поверх списка (стили в topics-motion.css);
// раскрытие — строки тем прямо в списке, их рисует app.js. Выбор хранится на устройстве, как акцент и узор.
(function () {
  'use strict';
  var KINDS = [
    { id: 'slide', name: 'Сдвиг', about: 'Темы наезжают справа поверх списка', ms: 500 },
    { id: 'cascade', name: 'Каскад', about: 'Чаты гаснут, темы выезжают по очереди', ms: 620 },
    { id: 'unfold', name: 'Раскрытие', about: 'Темы открываются под комнатой', ms: 450 },
    { id: 'column', name: 'Колонка чатов', about: 'Чаты остаются аватарками слева', ms: 500 }
  ];

  function kind(id) { return KINDS.filter(function (k) { return k.id === id; })[0] || KINDS[0]; }
  function get() {
    // Гость по ссылке видит одну комнату: списка чатов рядом нет, и выбирать нечего
    if (document.documentElement.classList.contains('guest')) return 'slide';
    try { return kind(localStorage.getItem('topicsMotion')).id; } catch (e) { return 'slide'; }
  }
  function set(id) {
    try { localStorage.setItem('topicsMotion', kind(id).id); } catch (e) {}
    var stage = document.getElementById('side-stage');
    if (stage) stage.dataset.motion = get();
  }

  // Открыть или закрыть слой тем у любой такой разметки: боковой панели или образца в настройках
  function toggle(stage, open) {
    var was = stage.classList.contains('room-open');
    if (was === open) return;
    // На время перехода: тень у края и очередь строк «Каскада»
    stage.classList.add('moving');
    clearTimeout(stage._tm);
    stage._tm = setTimeout(function () { stage.classList.remove('moving'); }, kind(stage.dataset.motion).ms + 60);
    void stage.offsetWidth;
    stage.classList.toggle('room-open', open);
  }
  function show(open) {
    var stage = document.getElementById('side-stage');
    if (!stage) return;
    stage.dataset.motion = get();
    toggle(stage, open);
  }

  // Схема вида для карточки в настройках
  function scheme(id) {
    var row = function (cls) { return '<i class="tm-r ' + (cls || '') + '"></i>'; };
    var body = {
      slide: '<span class="tm-sc-a">' + row('dim') + row('dim') + row('dim') + '</span><span class="tm-sc-b">' + row() + row() + row() + '</span>',
      cascade: row() + row('s2') + row('s3'),
      unfold: row('off') + row('sel') + row('sub') + row('sub'),
      column: '<span class="tm-sc-col"><i></i><i class="on"></i><i></i></span><span class="tm-sc-b">' + row('sq') + row('sq') + row('sq') + '</span>'
    }[kind(id).id];
    return '<span class="tm-sc tm-sc-' + kind(id).id + '" aria-hidden="true">' + body + '</span>';
  }

  // ── Образец в настройках ──
  var demoTimer = null;
  var TOPICS = ['Межсетевой экран', 'Общие уведомления', 'Резервные копии', 'Перезагрузка', 'Доступность'];
  function av(cls, letters, extra) { return '<div class="av-wrap"' + (extra || '') + '><div class="av av-md ' + cls + '">' + letters + '</div></div>'; }
  function line(avatar, name, preview, more) {
    return '<div class="chat-item' + (more || '') + '">' + avatar + '<div class="info"><div class="ci-name">' + name + '</div><div class="ci-preview">' + preview + '</div></div></div>';
  }
  function demoHtml() {
    var id = get(), column = id === 'column';
    var subs = id === 'unfold' ? '<div class="tm-demo-subs">' + TOPICS.slice(0, 4).map(function (t) {
      return '<div class="chat-item tm-sub">' + av('av-round av-blue', '#') + '<div class="info"><div class="ci-name">' + t + '</div></div></div>';
    }).join('') + '</div>' : '';
    var chats = '<div class="chat-list-section-label">Комнаты</div>' +
      line(av('av-sq av-orange', 'Д'), 'Дизайн', 'Ирина: макет готов') +
      line(av('av-sq av-orange', 'У'), 'Уведомления', 'Zabbix: Проблема решена', ' tm-target') + subs +
      '<div class="chat-list-section-label">Все чаты</div>' +
      line(av('av-round av-green', 'АС', ' data-badge="2"'), 'Анна Смирнова', 'Вы: увидимся завтра') +
      line(av('av-round av-purple', 'ПО'), 'Павел Орлов', 'Отчёт отправил') +
      line(av('av-round av-blue', 'МВ'), 'Мария Волкова', 'Спасибо!') +
      line(av('av-round av-orange', 'ИБ'), 'Игорь Белов', 'До связи');
    var topics = (column ? '' : '<div class="chat-list-section-label">Темы</div>') + TOPICS.map(function (t) {
      return '<div class="chat-item">' + av('av-round av-blue', '#') + '<div class="info"><div class="ci-name">' + t + '</div>' +
        (column ? '<div class="tm-sender">Бот уведомлений</div>' : '') + '<div class="ci-preview">Проблема решена</div></div></div>';
    }).join('');
    return '<div class="tm-demo" inert><div class="side-stage" data-motion="' + id + '">' +
      '<div class="stage-chats"><div class="sidebar-search"><div class="search-wrap"><svg class="search-icon" width="14" height="14" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg><input placeholder="Поиск" tabindex="-1" aria-label="Поиск"></div></div>' +
      '<div class="seg chat-filter"><button type="button" class="active" tabindex="-1">Все</button><button type="button" tabindex="-1">Новые</button><button type="button" tabindex="-1">Личные</button><button type="button" tabindex="-1">Группы</button></div>' +
      '<div class="sidebar-list-wrap"><div class="chats-list">' + chats + '</div></div></div>' +
      '<div class="stage-topics"><div class="room-head"><span class="strip-back">‹</span><div class="room-title"><span class="room-title-name">Уведомления</span><span class="room-title-sub">5 тем</span></div></div>' +
      '<div class="topics-panel">' + topics + '</div></div></div></div>';
  }
  function demoToggle() {
    var stage = document.querySelector('.tm-demo .side-stage');
    if (!stage) { clearInterval(demoTimer); demoTimer = null; return; }
    var open = !stage.classList.contains('tm-open');
    stage.classList.toggle('tm-open', open);
    var target = stage.querySelector('.tm-target');
    var id = stage.dataset.motion;
    if (id === 'unfold') stage.querySelector('.tm-demo-subs').classList.toggle('open', open);
    else toggle(stage, open);
    if (target) target.classList.toggle('active', open && (id === 'unfold' || id === 'column'));
    var button = document.getElementById('cs-ap-demo');
    if (button) button.textContent = open ? 'Назад к чатам' : 'Открыть темы';
  }
  // Образец сам повторяет переход; с «уменьшить движение» — только по кнопке
  function demoStart() {
    clearInterval(demoTimer);
    demoTimer = matchMedia('(prefers-reduced-motion: reduce)').matches ? null : setInterval(demoToggle, 2200);
  }

  // «Раскрытие» и «Колонка»: комната остаётся на виду, повторное нажатие на неё закрывает темы.
  // Слушаем на самом списке: общий разбор нажатий (act.js) висит на document и тогда до него не дойдёт
  document.addEventListener('DOMContentLoaded', function () {
    var list = document.getElementById('chats-list'), search = document.getElementById('chats-search-wrap'), stage = document.getElementById('side-stage');
    if (stage) stage.dataset.motion = get();
    if (list) list.addEventListener('click', function (e) {
      var row = e.target.closest('.chat-item[data-chat-id]');
      var motion = get();
      if (!row || (motion !== 'column' && motion !== 'unfold') || typeof S === 'undefined' || +row.dataset.chatId !== S.activeRoomId) return;
      e.stopPropagation();
      window.leaveRoom();
    });
    // В колонке поиск сжат в кнопку: она возвращает список целиком
    if (search) search.addEventListener('click', function () {
      if (stage && stage.dataset.motion === 'column' && stage.classList.contains('room-open')) window.leaveRoom();
    });
  });

  window.TopicsMotion = { kinds: KINDS, get: get, set: set, show: show, scheme: scheme, demoHtml: demoHtml, demoToggle: demoToggle, demoStart: demoStart };
})();
