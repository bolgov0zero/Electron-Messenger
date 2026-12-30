// The small things of the pages: theme, menu, copying a command, appearance on scroll, search of the articles.
(function () {
  'use strict';
  var root = document.documentElement;
  var $ = function (s) { return document.querySelector(s); };
  var all = function (s) { return Array.prototype.slice.call(document.querySelectorAll(s)); };

  $('#theme').addEventListener('click', function () {
    var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
    root.setAttribute('data-theme', next);
    try { localStorage.setItem('theme', next); } catch (e) { /* storage is closed */ }
  });
  $('#burger').addEventListener('click', function () { $('#nav').classList.toggle('open'); });

  var check = '<svg class="ic" viewBox="0 0 24 24" aria-hidden="true"><path d="M20 6 9 17l-5-5"/></svg>';
  all('[data-copy]').forEach(function (button) {
    var icon = button.innerHTML;
    button.addEventListener('click', function () {
      if (!navigator.clipboard) return;
      navigator.clipboard.writeText(button.getAttribute('data-copy')).then(function () {
        button.innerHTML = check;
        setTimeout(function () { button.innerHTML = icon; }, 1400);
      });
    });
  });

  var blocks = all('.rv');
  var show = function (el) { el.classList.add('in'); };
  if ('IntersectionObserver' in window) {
    var reported = false;
    var observer = new IntersectionObserver(function (entries) {
      reported = true;
      entries.forEach(function (e) { if (e.isIntersecting) { show(e.target); observer.unobserve(e.target); } });
    }, { rootMargin: '0px 0px -30px' });
    blocks.forEach(function (el, i) { el.style.transitionDelay = Math.min(i, 5) * 60 + 'ms'; observer.observe(el); });
    // the content must never stay invisible: if the observer reports nothing (a page that is not painted), show it all
    setTimeout(function () { if (!reported) blocks.forEach(show); }, 700);
  } else {
    blocks.forEach(show);
  }

  // the list of articles shows the one that is open (only the list scrolls, not the page)
  var side = $('.side');
  var current = side && side.querySelector('a.on');
  if (current && side.scrollHeight > side.clientHeight) {
    side.scrollTop = current.getBoundingClientRect().top - side.getBoundingClientRect().top - side.clientHeight / 2;
  }

  var search = $('#q');
  if (search) {
    search.addEventListener('input', function () {
      var q = search.value.trim().toLowerCase();
      var found = 0;
      all('[data-find]').forEach(function (el) {
        var hit = el.textContent.toLowerCase().indexOf(q) !== -1;
        el.style.display = hit ? '' : 'none';
        if (hit) found++;
      });
      // a group with nothing left is hidden with its title
      all('.side .group, .kb .card').forEach(function (box) {
        var left = Array.prototype.some.call(box.querySelectorAll('[data-find]'), function (el) { return el.style.display !== 'none'; });
        box.style.display = left ? '' : 'none';
      });
      // on a narrow screen the list is folded away until something is searched for
      var groups = $('.side .groups');
      if (groups) groups.classList.toggle('searching', q !== '');
      $('#q-empty').style.display = found ? 'none' : 'block';
    });
  }
})();
