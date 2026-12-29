// «Печатает» внутри поля ввода (общее для веб-версии и мобильной). В пустом поле — вместо «Сообщение…»,
// при набранном тексте — значком справа, перед смайлами. Нового места это не занимает, переписка не сдвигается.
// Где показать негде (текст до самого значка, несколько строк, идёт запись), сообщает «elsewhere»:
// тогда «печатает» пишется под названием чата.
(function () {
  'use strict';

  function el(tag, cls) { var e = document.createElement(tag); if (cls) e.className = cls; return e; }

  // Три точки, а при записи голосового — пять столбиков
  function mark(voice) {
    var m = el('span', voice ? 'tf-wave' : 'tf-dots');
    for (var i = 0; i < (voice ? 5 : 3); i++) m.appendChild(el('b'));
    return m;
  }

  // Аватарки внахлёст: до трёх, дальше «+N». p = { text, cls, bg, url }
  function faces(people, total) {
    var box = el('span', 'tf-faces');
    people.slice(0, 3).forEach(function (p) {
      var f = el('span', 'tf-face' + (p.cls ? ' ' + p.cls : ''));
      if (p.bg) f.style.background = p.bg;
      f.textContent = p.text;
      if (p.url) {
        var img = el('img');
        img.alt = '';
        img.addEventListener('error', function () { img.remove(); });
        img.src = p.url;
        f.appendChild(img);
      }
      box.appendChild(f);
    });
    if (total > 3) { var more = el('span', 'tf-face tf-more'); more.textContent = '+' + (total - 3); box.appendChild(more); }
    return box;
  }

  // box — блок, в котором лежит поле; input — само поле; anchor — кнопка смайлов, левее неё встаёт значок
  function attach(box, input, anchor, onElsewhere) {
    var hint = el('span', 'tf-hint'), chip = el('span', 'tf-chip'), state = null, busy = false, key = '', text = null;
    var api = { elsewhere: false, set: set, busy: setBusy, refresh: refresh };
    hint.setAttribute('aria-hidden', 'true');
    chip.setAttribute('aria-hidden', 'true');
    box.classList.add('tf-box');
    box.appendChild(hint);
    box.appendChild(chip);
    new MutationObserver(refresh).observe(input, { childList: true, characterData: true, subtree: true });
    new ResizeObserver(refresh).observe(input);

    function set(next) {
      state = next;
      if (next) {
        // Пересобираем только при смене состава: иначе точки начинали бы прыжок заново с каждым «печатает»
        var k = JSON.stringify(next);
        if (k !== key) {
          key = k;
          text = el('span', 'tf-text');
          hint.replaceChildren();
          if (next.group) hint.appendChild(faces(next.people, next.total));
          hint.appendChild(text);
          hint.appendChild(mark(next.voice));
          chip.replaceChildren();
          if (next.group) chip.appendChild(faces(next.people, next.total));
          chip.appendChild(mark(next.voice));
          chip.classList.toggle('tf-bare', !next.group);
        }
      }
      refresh();
    }

    function setBusy(value) { busy = !!value; refresh(); }

    function isEmpty() { return !input.textContent && !input.querySelector('pre, code, img'); }

    // Правый край набранного внутри box; Infinity — строк больше одной
    function textRight() {
      var cs = getComputedStyle(input), line = parseFloat(cs.lineHeight) || 20;
      if (input.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom) > line * 1.6 || input.querySelector('pre')) return Infinity;
      var range = document.createRange();
      range.selectNodeContents(input);
      var rects = Array.prototype.slice.call(range.getClientRects());
      if (!rects.length) return input.offsetLeft;
      var right = Math.max.apply(null, rects.map(function (r) { return r.right; }));
      return right - box.getBoundingClientRect().left;
    }

    function report(value) {
      if (api.elsewhere === value) return;
      api.elsewhere = value;
      if (onElsewhere) onElsewhere();
    }

    function place() {
      var cs = getComputedStyle(input), line = parseFloat(cs.lineHeight) || 20;
      var left = parseFloat(cs.paddingLeft), top = parseFloat(cs.paddingTop);
      hint.style.left = (input.offsetLeft + left) + 'px';
      hint.style.width = Math.max(0, input.offsetWidth - left - parseFloat(cs.paddingRight)) + 'px';
      hint.style.top = (input.offsetTop + top + line / 2 - 12) + 'px';
      chip.style.right = (box.clientWidth - anchor.offsetLeft + 4) + 'px';
      chip.style.top = (input.offsetTop + input.offsetHeight / 2 - 14) + 'px';
    }

    // Узкое поле: имена не помещаются — остаются аватарки и «печатают»
    function fitLabel() {
      if (text.textContent !== state.label) text.textContent = state.label;
      if (!state.group || text.scrollWidth <= text.clientWidth) return;
      var many = state.total > 1;
      text.textContent = state.voice ? (many ? 'записывают голосовые' : 'записывает голосовое') : (many ? 'печатают' : 'печатает');
    }

    // Помещается ли значок правее набранного: сначала с аватарками, потом одними точками
    function chipFits() {
      var right = textRight() + 8;
      chip.classList.remove('tf-compact');
      if (right <= chip.offsetLeft) return true;
      chip.classList.add('tf-compact');
      return right <= chip.offsetLeft;
    }

    function refresh() {
      var empty = isEmpty();
      if (!state || busy) {
        // Кончили печатать — уходит плавно; начали набирать сами — пропадает сразу, чтобы не лечь на текст
        box.classList.toggle('tf-leave', !state && empty && !busy);
        box.classList.remove('tf-empty', 'tf-chipped');
        report(!!state);
        return;
      }
      box.classList.remove('tf-leave');
      place();
      fitLabel();
      var fits = !empty && chipFits();
      box.classList.toggle('tf-empty', empty);
      box.classList.toggle('tf-chipped', fits);
      report(!empty && !fits);
    }

    return api;
  }

  window.TypeField = { attach: attach };
})();
