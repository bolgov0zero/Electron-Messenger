// Записи о звонках в переписке веб- и мобильной версии: не пузырь, а блок посередине. Звонки подряд сворачиваются в один.
// Каждая запись остаётся своим сообщением в ленте (прочитанность, переходы, меню работают как у всех), а в блок их
// складывает reflow: соседние строки с data-cn. То же в приложении — client-flutter/lib/ui/call_note.dart.
(function () {
  'use strict';
  var opened = {};        // номера записей раскрытых серий
  var quiet = 0;          // щелчок сразу после долгого нажатия — не звонок
  var P = {
    phone: '<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"/>',
    video: '<path d="m16 13 5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5"/><rect x="2" y="6" width="14" height="12" rx="2"/>',
    out: '<path d="M7 17 17 7"/><path d="M9 7h8v8"/>', inc: '<path d="M17 7 7 17"/><path d="M15 17H7V9"/>', down: '<path d="m6 9 6 6 6-6"/>',
  };
  function svg(name, cls) { return '<svg class="' + (cls || '') + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + P[name] + '</svg>'; }
  function two(n) { return (n < 10 ? '0' : '') + n; }
  function time(t) { var d = new Date(t * 1000); return two(d.getHours()) + ':' + two(d.getMinutes()); }
  function words(s) { var h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60); return h ? h + ' ч ' + m + ' мин' : (m ? m + ' мин ' : '') + s % 60 + ' с'; }
  function clock(s) { var h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60); return (h ? h + ':' + two(m) : m) + ':' + two(s % 60); }

  // Что написать тому, кто смотрит: mine — звонил он сам; bad — выделить красным
  function labels(c) {
    var kind = c.video ? 'видеозвонок' : 'аудиозвонок', capital = c.video ? 'Видеозвонок' : 'Аудиозвонок';
    if (c.group) return { title: 'Групповой ' + kind, note: words(c.duration) };
    if (c.result === 'cancelled') return c.mine ? { title: 'Отменённый ' + kind, note: 'не дождались ответа' } : { title: 'Пропущенный ' + kind, note: 'перезвонить', bad: true };
    if (c.result === 'missed') return c.mine ? { title: capital + ' без ответа', note: 'не ответили' } : { title: 'Пропущенный ' + kind, note: 'перезвонить', bad: true };
    if (c.result === 'declined') return { title: 'Отклонённый ' + kind, note: c.mine ? 'собеседник отклонил' : 'вы отклонили', bad: c.mine };
    return { title: (c.mine ? 'Исходящий ' : 'Входящий ') + kind, note: words(c.duration) };
  }

  function of(m) { return m && !m.deleted && m.call ? m.call : null; }
  // Атрибут строки сообщения: всё, что нужно, чтобы нарисовать запись
  function attr(m, mine) {
    var c = of(m);
    return c ? ' data-cn="' + [c.video ? 1 : 0, c.group ? 1 : 0, String(c.result).replace(/[^a-z]/g, ''), Math.max(0, Number(c.duration) || 0), mine ? 1 : 0, Number(m.sent_at) || 0, Number(m.id) || 0].join(',') + '"' : '';
  }
  function read(el) {
    var a = el.getAttribute('data-cn').split(',');
    return { video: a[0] === '1', group: a[1] === '1', result: a[2], duration: +a[3], mine: a[4] === '1', at: +a[5], id: +a[6] };
  }
  // Пустая оболочка: содержимое ставит reflow. inner — реакции и прочее под записью
  function box(inner) { return '<div class="cn-box"><div class="cn-main"></div>' + (inner || '') + '</div>'; }

  function circle(c, bad) { return '<span class="cn-ic' + (bad ? ' cn-bad' : '') + '">' + svg(c.video ? 'video' : 'phone') + '</span>'; }
  function card(c) {
    var l = labels(c);
    return '<button type="button" class="cn-card' + (l.bad ? ' cn-red' : '') + '" data-cn-act="call">' + circle(c, l.bad) +
      '<span class="cn-txt"><span class="cn-t">' + l.title + '</span><span class="cn-s">' + time(c.at) + ' · ' + l.note + '</span></span></button>';
  }
  function head(list, open) {
    var last = list[list.length - 1], talk = list.reduce(function (s, c) { return s + c.duration; }, 0), from = time(list[0].at), to = time(last.at);
    return '<button type="button" class="cn-head" data-cn-act="toggle" aria-expanded="' + open + '">' + circle(last) +
      '<span class="cn-txt"><span class="cn-t">Звонки: ' + list.length + '</span><span class="cn-s">' + (from === to ? from : from + '–' + to) + (talk ? ' · разговор ' + words(talk) : '') + '</span></span>' +
      svg('down', 'cn-chev') + '</button>';
  }
  function line(c) {
    var l = labels(c), icon = c.group ? (c.video ? 'video' : 'phone') : c.mine ? 'out' : 'inc';   // в группе направления нет
    return '<button type="button" class="cn-line' + (l.bad ? ' cn-red' : '') + '" data-cn-act="call">' + svg(icon, 'cn-dir') +
      '<span class="cn-txt">' + l.title + (c.result === 'ok' || c.group ? ' · ' + clock(c.duration) : '') + '</span><span class="cn-time">' + time(c.at) + '</span></button>';
  }

  function draw(run) {
    var list = run.map(read), many = run.length > 1, open = many && list.some(function (c) { return opened[c.id]; });
    run.forEach(function (el, i) {
      var html = !many ? card(list[i]) : (i === 0 ? head(list, open) : '') + (open ? line(list[i]) : '');
      el.classList.toggle('cn-top', i === 0);
      el.classList.toggle('cn-bottom', open ? i === run.length - 1 : i === 0);
      el.classList.toggle('cn-shut', many && !open && i > 0);
      el.classList.toggle('cn-open', open);
      var main = el.querySelector('.cn-main');
      if (main && (el._cn !== html || !main.firstChild)) { el._cn = html; main.innerHTML = html; }
    });
  }
  function reflow(root) {
    if (!root) return;
    var run = [];
    Array.prototype.forEach.call(root.querySelectorAll('[data-cn]'), function (el) {
      if (run.length && el.previousElementSibling !== run[run.length - 1]) { draw(run); run = []; }
      run.push(el);
    });
    if (run.length) draw(run);
  }
  function runOf(el) {
    var run = [el], x = el;
    while ((x = x.previousElementSibling) && x.hasAttribute('data-cn')) run.unshift(x);
    x = el;
    while ((x = x.nextElementSibling) && x.hasAttribute('data-cn')) run.push(x);
    return run;
  }
  function set(el, on) {
    var run = runOf(el);
    run.forEach(function (r) { var id = read(r).id; if (on) opened[id] = 1; else delete opened[id]; });
    draw(run);
  }
  // Перед переходом к записи внутри свёрнутой серии раскрываем её
  function open(el) { if (el && el.hasAttribute && el.hasAttribute('data-cn') && runOf(el).length > 1) set(el, true); }

  var api = { of: of, attr: attr, box: box, reflow: reflow, open: open, labels: labels, swallow: function () { quiet = Date.now() + 900; }, onCall: null };
  window.CallNote = api;

  document.addEventListener('click', function (e) {
    var b = e.target.closest && e.target.closest('[data-cn-act]');
    if (!b) return;
    var row = b.closest('[data-cn]');
    if (!row || Date.now() < quiet) return;
    if (b.getAttribute('data-cn-act') === 'toggle') set(row, !row.classList.contains('cn-open'));
    else if (api.onCall) api.onCall(read(row).video, row);
  });
  // У шапки серии своего сообщения нет — и меню сообщения тоже
  document.addEventListener('contextmenu', function (e) {
    if (e.target.closest && e.target.closest('.cn-head')) { e.preventDefault(); e.stopPropagation(); }
  }, true);
})();
