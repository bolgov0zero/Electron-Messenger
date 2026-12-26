// Клавиатура и диалоги для десктопа и веб клиента (копия — client/src/a11y.js, держать одинаковыми).
//  • Enter и пробел нажимают то, что помечено role="button" tabindex="0", но не является кнопкой.
//  • Окна [id^="modal-"]: роль диалога, фокус внутрь и обратно, Tab не уходит за окно, Escape закрывает
//    той же кнопкой, что и мышь (профиль, группа и медиа разбираются с Escape сами, в app.js).
//  • Список чатов перерисовывается при новых сообщениях — фокус клавиатуры остаётся на том же чате.
(function () {
  const OWN_ESC = ['modal-media', 'modal-profile', 'modal-group'];
  const CLOSERS = ['closeModal', 'closeNewChat', 'scCancelSyncModal', 'closeForwardModal', '_confirmReject'];
  const FOCUSABLE = 'button:not([disabled]),a[href],input:not([disabled]):not([type="hidden"]):not([type="file"]),select:not([disabled]),textarea:not([disabled]),[tabindex]:not([tabindex="-1"]),[contenteditable="true"]';

  const modals = () => Array.from(document.querySelectorAll('[id^="modal-"].open:not(.closing)'));
  // Верхнее окно: больший z-index, при равном — стоящее дальше в разметке
  const top = () => modals().reduce((best, m) => (!best || (+getComputedStyle(m).zIndex || 0) >= (+getComputedStyle(best).zIndex || 0) ? m : best), null);
  const box = m => m.querySelector('.modal') || m;
  const shown = el => el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden';

  function closer(m) {
    return Array.from(m.querySelectorAll('[data-on-click]')).find(b => {
      const fn = b.getAttribute('data-on-click');
      return CLOSERS.includes(fn) && (fn !== 'closeModal' || (b.getAttribute('data-a-click') || '').includes(m.id));
    });
  }

  document.addEventListener('keydown', e => {
    if (e.defaultPrevented) return;
    const m = top();
    if (e.key === 'Escape') {
      if (!m || OWN_ESC.includes(m.id)) return;
      const b = closer(m);
      if (!b) return;   // обязательное окно (обновление) Escape не закрывает
      e.preventDefault(); e.stopImmediatePropagation();
      b.click();
    } else if (e.key === 'Tab' && m) {
      const list = Array.from(m.querySelectorAll(FOCUSABLE)).filter(shown);
      if (!list.length) { e.preventDefault(); return; }
      const i = list.indexOf(document.activeElement);
      if (i === -1 || (e.shiftKey && i === 0) || (!e.shiftKey && i === list.length - 1)) {
        e.preventDefault();
        list[e.shiftKey ? list.length - 1 : 0].focus();
      }
    }
  }, true);

  document.addEventListener('keydown', e => {
    if ((e.key !== 'Enter' && e.key !== ' ') || e.defaultPrevented || e.repeat || e.ctrlKey || e.metaKey || e.altKey) return;
    const el = e.target;
    if (!el.matches || !el.matches('[role="button"][tabindex]') || el.matches('button,a,input,textarea')) return;
    e.preventDefault();
    el.click();
  });

  function watchModal(m) {
    let open = false, back = null;
    const sync = () => {
      const now = m.classList.contains('open') && !m.classList.contains('closing');
      if (now === open) return;
      open = now;
      const d = box(m);
      if (now) {
        back = m.contains(document.activeElement) ? null : document.activeElement;
        d.setAttribute('role', 'dialog');
        d.setAttribute('aria-modal', 'true');
        if (!d.hasAttribute('tabindex')) d.setAttribute('tabindex', '-1');
        d.style.outline = 'none';
        // Содержимое окна часть экранов дорисовывает после открытия, и своё поле окно фокусирует само
        setTimeout(() => {
          if (!open) return;
          const h = m.querySelector('.modal-hdr > span, h1, h2, h3');
          if (h && h.textContent.trim()) d.setAttribute('aria-label', h.textContent.trim());
          if (!m.contains(document.activeElement)) d.focus({ preventScroll: true });
        }, 80);
      } else {
        const a = document.activeElement;
        if (back && back.isConnected && back !== document.body && (!a || a === document.body || m.contains(a))) back.focus({ preventScroll: true });
        back = null;
      }
    };
    new MutationObserver(sync).observe(m, { attributes: true, attributeFilter: ['class'] });
    sync();
  }

  function keepListFocus(list) {
    let last = null;
    const key = el => { const r = el.closest && el.closest('.chat-item[data-chat-id],.chat-item[data-topic-id]'); return r ? (r.dataset.chatId ? '[data-chat-id="' + r.dataset.chatId + '"]' : '[data-topic-id="' + r.dataset.topicId + '"]') : null; };
    document.addEventListener('focusin', e => { last = list.contains(e.target) && e.target.matches(':focus-visible') ? { el: e.target, sel: key(e.target) } : null; });
    new MutationObserver(() => {
      if (!last || !last.sel || last.el.isConnected || document.activeElement !== document.body) return;
      const el = list.querySelector('.chat-item' + last.sel);
      if (el) el.focus({ preventScroll: true });
    }).observe(list, { childList: true, subtree: true });
  }

  function init() {
    document.querySelectorAll('[id^="modal-"]').forEach(watchModal);
    const list = document.getElementById('chats-list');
    if (list) keepListFocus(list);
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
