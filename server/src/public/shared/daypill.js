// Прилипшая дата в ленте видна, пока лента движется, и гаснет через полторы секунды покоя, чтобы не закрывать
// текст. Дата на своём обычном месте (не прилипшая) не трогается. Копия — client/src/daypill.js.
(function () {
  const PILL = '.date-divider,.day';
  const style = document.createElement('style');
  style.textContent = '.date-divider,.day-group>.day{transition:opacity .25s}.date-divider.day-idle,.day-group>.day.day-idle{opacity:0}';
  document.head.appendChild(style);

  function settle(box) {
    const top = box.getBoundingClientRect().top;
    for (const p of box.querySelectorAll(PILL)) {
      const g = p.parentElement;
      if (!g.classList.contains('day-group')) continue;
      const r = p.getBoundingClientRect(), gr = g.getBoundingClientRect();
      // Прилипла — значит стоит ниже своего естественного места в группе дня
      const stuck = r.top - (gr.top + (parseFloat(getComputedStyle(p).marginTop) || 0)) > 2 && gr.bottom > top;
      p.classList.toggle('day-idle', stuck);
      if (stuck) box._dayHidden = p;
    }
  }
  document.addEventListener('scroll', e => {
    const box = e.target;
    // Лента: в десктопе и вебе группы дней лежат прямо в прокручиваемом блоке, в мобильном — в .msgs внутри него
    if (!box || !box.querySelector || !box.querySelector(':scope > .day-group, :scope > .msgs > .day-group')) return;
    if (box._dayHidden) { box._dayHidden.classList.remove('day-idle'); box._dayHidden = null; }
    clearTimeout(box._dayT);
    box._dayT = setTimeout(() => settle(box), 1500);
  }, true);
})();
