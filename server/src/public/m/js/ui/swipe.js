// /m — действия по смахиванию строки чата, как в приложении на iPhone: вправо — прочитать и закрепить, влево — ещё, без звука,
// удалить. Длинное смахивание сразу выполняет крайнее действие. Кнопки кладутся рядом со строкой только на время жеста,
// разметка самих строк не меняется.
B.ui = B.ui || {};
B.ui.swipe = function (host, actionsOf, onIdle) {
  var STEP = 74, cur = null, g = null, skipClick = 0;
  function btn(a, i, side) { return '<button class="swb" data-sw="' + side + i + '"><i style="background:' + a.c + '">' + I(a.i) + '</i><span>' + a.l + '</span></button>'; }
  function set(x, anim) {
    cur.x = x; cur.row.classList.toggle('swa-t', !!anim);
    cur.row.style.transform = x ? 'translateX(' + x + 'px)' : '';
  }
  // Кнопки под строкой; null — действий у строки нет
  function dress(row) {
    var a = actionsOf(row); if (!a) return null;
    var box = document.createElement('div'); box.className = 'swrow';
    box.style.top = row.offsetTop + 'px'; box.style.height = row.offsetHeight + 'px';
    box.innerHTML = '<div class="swl">' + a[0].map(function (x, i) { return btn(x, i, 'l'); }).join('') + '</div><div class="swr">' + a[1].map(function (x, i) { return btn(x, i, 'r'); }).join('') + '</div>';
    row.parentNode.insertBefore(box, row); row.classList.add('swd');
    return { row: row, box: box, a: a, id: row.dataset.id, x: 0 };
  }
  function drop(c) { c.box.remove(); c.row.classList.remove('swd', 'swa-t'); c.row.style.transform = ''; }
  function close() {
    if (!cur) return; var c = cur; set(0, true); cur = null;
    setTimeout(function () { if (!cur || cur.row !== c.row) drop(c); else c.box.remove(); if (!cur && !g && onIdle) onIdle(); }, 360);
  }
  function run(a) { close(); setTimeout(a.f, 120); }
  host.addEventListener('pointerdown', function (e) {
    if (e.button > 0 || e.target.closest('.swrow')) return;
    var row = e.target.closest('.row[data-id]');
    if (cur && cur.row !== row) { close(); skipClick = performance.now() + 500; return; }
    if (!row || row.dataset.msg) return;
    var left = (e.clientX - phone.getBoundingClientRect().left) / sc;
    g = { id: e.pointerId, x: e.clientX, y: e.clientY, row: row, base: cur ? cur.x : 0, on: false, edge: left <= 24 && !cur };
  });
  host.addEventListener('pointermove', function (e) {
    if (!g || e.pointerId !== g.id) return;
    var dx = (e.clientX - g.x) / sc, dy = (e.clientY - g.y) / sc;
    if (!g.on) {
      if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
      // Жест от самого края вправо — боковая панель, вертикальный — прокрутка
      if (Math.abs(dy) > Math.abs(dx) || (g.edge && dx > 0)) { g = null; return; }
      if (!cur) { cur = dress(g.row); if (!cur) { g = null; return; } }
      g.on = true;
      try { host.setPointerCapture(g.id); } catch (_) {}
    }
    var max = cur.a[0].length * STEP + 8, min = -(cur.a[1].length * STEP + 8), w = cur.row.offsetWidth, x = g.base + dx;
    if (!max || cur.a[0].length === 0) x = Math.min(0, x);
    // За последней кнопкой строка тянется туже; дальше 60 % ширины — действие выполнится само
    x = x > max ? max + (x - max) * .6 : x < min ? min + (x - min) * .6 : x;
    var full = Math.abs(x) > w * .6;
    if (full !== !!g.full) { g.full = full; try { navigator.vibrate && navigator.vibrate(8); } catch (_) {} }
    set(x, false);
  });
  function end(e) {
    if (!g || e.pointerId !== g.id) return; var was = g; g = null;
    if (!was.on) return;
    skipClick = performance.now() + 400;
    if (e.type === 'pointerup' && was.full) { var side = cur.x > 0 ? cur.a[0] : cur.a[1]; if (side.length) return run(side[cur.x > 0 ? 0 : side.length - 1]); }
    var max = cur.a[0].length * STEP + 8, min = -(cur.a[1].length * STEP + 8);
    if (cur.a[0].length && cur.x > 40) set(max, true); else if (cur.a[1].length && cur.x < -60) set(min, true); else close();
  }
  host.addEventListener('pointerup', end); host.addEventListener('pointercancel', end);
  // Нажатие после жеста и по открытой строке не открывает чат
  host.addEventListener('click', function (e) {
    var b = e.target.closest('[data-sw]');
    if (b && cur) { e.stopPropagation(); run(cur.a[b.dataset.sw[0] === 'l' ? 0 : 1][+b.dataset.sw.slice(1)]); return; }
    if (cur && e.target.closest('.row') === cur.row) { e.stopPropagation(); close(); return; }
    if (performance.now() < skipClick) { e.stopPropagation(); e.preventDefault(); }
  }, true);
  host.addEventListener('scroll', close, { passive: true });
  B.bus.on('nav:changed', close);
  return {
    close: close,
    dragging: function () { return !!(g && g.on); },
    // Список перерисовали: открытую строку открываем снова на том же месте
    restore: function () {
      if (!cur) return; var x = cur.x, id = cur.id; cur = null;
      var row = host.querySelector('.row[data-id="' + id + '"]:not([data-msg])'); if (!row) return;
      cur = dress(row); if (cur) set(x, false);
    }
  };
};
