// Обработчики событий без инлайн-кода (CSP без 'unsafe-inline').
// В HTML: data-on-<событие>="имя" (функция) и data-a="[аргументы]" (JSON).
// Токены в аргументах: __this — элемент, __event — событие, __value — el.value, __checked — el.checked.
// Имена __hN — тела обработчиков из actions.js: вызываются как fn(el, ev, a).
(function () {
  var BUBBLE = ['click', 'input', 'change', 'keydown', 'submit', 'mousemove', 'dragstart', 'dragover', 'dragleave', 'drop', 'contextmenu', 'mousedown', 'pointerdown', 'dblclick'];
  var NO_BUBBLE = ['error', 'blur', 'focus', 'scroll', 'mouseenter', 'mouseleave'];

  // Выполняются только обработчики, которые есть в коде приложения, и для того же события (act-allow.js строит
  // scripts/build-act-allow.js). Разметка, попавшая на страницу извне, не может вызвать произвольную функцию, а без
  // действия человека (error, focus, scroll…) — только то немногое, что вешает на эти события само приложение
  var ALLOW = Object.create(null);
  var listed = window.ACT_ALLOW || {};
  Object.keys(listed).forEach(function (type) { ALLOW[type] = new Set(listed[type]); });
  // Вычисляемое имя код регистрирует сам: actName('click', fn). Из разметки эту функцию не вызвать — её нет в списке
  Object.defineProperty(window, 'actName', { value: function (type, name) { (ALLOW[type] || (ALLOW[type] = new Set())).add(name); return name; } });

  function token(t, el, ev) {
    if (t === '__this') return el;
    if (t === '__event') return ev;
    if (t === '__value') return el.value;
    if (t === '__checked') return el.checked;
    return t;
  }

  function run(el, type, ev) {
    var name = el.getAttribute('data-on-' + type);
    if (!ALLOW[type] || !ALLOW[type].has(name)) { console.error('[act] обработчика нет в списке', type, name); return; }
    var raw = el.getAttribute('data-a-' + type) || el.getAttribute('data-a');
    var args = [];
    if (raw) {
      try { args = JSON.parse(raw); } catch (e) { console.error('[act] неверные данные', raw); return; }
    }
    // Как у нативного onclick: event.currentTarget — элемент с атрибутом (иначе это document, у которого нет getBoundingClientRect)
    try { Object.defineProperty(ev, 'currentTarget', { configurable: true, get: function () { return el; } }); } catch (e) {}
    var fn = window[name];
    if (typeof fn !== 'function') { console.error('[act] нет обработчика', name); return; }
    if (name.indexOf('__h') === 0) return fn.call(el, el, ev, args);
    return fn.apply(el, args.map(function (t) { return token(t, el, ev); }));
  }

  BUBBLE.forEach(function (type) {
    document.addEventListener(type, function (ev) {
      var el = ev.target && ev.target.nodeType === 1 ? ev.target : (ev.target && ev.target.parentElement);
      while (el && el !== document.body.parentElement) {
        if (el.hasAttribute('data-on-' + type)) {
          run(el, type, ev);
          if (ev.cancelBubble) break;
        }
        el = el.parentElement;
      }
      // Обработчик остановил всплытие (как stopPropagation в инлайн-атрибуте): остальные слушатели document
      // не должны сработать, иначе глобальный «закрыть по клику снаружи» закроет то, что только открыли
      if (ev.cancelBubble) ev.stopImmediatePropagation();
    });
  });

  // Эти события не всплывают: обработчик на самом элементе, слушаем на фазе перехвата
  NO_BUBBLE.forEach(function (type) {
    document.addEventListener(type, function (ev) {
      var el = ev.target;
      if (el && el.nodeType === 1 && el.hasAttribute('data-on-' + type)) run(el, type, ev);
    }, true);
  });
})();
