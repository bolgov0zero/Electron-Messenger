// Цвета аватарок для мобильного клиента и админки — те же, что в десктопе и веб клиенте
// (userAvatarColor в app.js и классы .av-* в style.css): по тегу человека, без тега — по идентификатору,
// комната оранжевая, группа зелёная. Меняя палитру там, меняйте и здесь.
(function (g) {
  // --tag-1-av … --tag-14-av
  const TAGS = ['#394374', '#309130', '#a16436', '#388a84', '#a13664', '#8436a1', '#617439',
    '#367da1', '#743939', '#2b8251', '#2b2b82', '#917e30', '#743972', '#a14436'];
  const DEF = ['#4f46e5', '#059669', '#7c3aed', '#d97706'];   // av-blue, av-green, av-purple, av-orange
  const people = new Map(), byName = new Map();

  // Номер цвета тега (1…14), как senderNameClass в клиентах; без тега — 0
  function tagIndex(tag) {
    const t = String(tag || '').trim().toLowerCase();
    if (!t) return 0;
    let h = 2166136261;
    for (const ch of t) { h ^= ch.codePointAt(0); h = Math.imul(h, 16777619) >>> 0; }
    return h % TAGS.length + 1;
  }
  const darker = hex => '#' + [1, 3, 5].map(i => Math.round(parseInt(hex.slice(i, i + 2), 16) * 0.65).toString(16).padStart(2, '0')).join('');
  const grad = c => `linear-gradient(135deg,${c},${darker(c)})`;

  function person(id, tag) {
    const n = tagIndex(tag === undefined || tag === null ? people.get(Number(id)) : tag);
    return grad(n ? TAGS[n - 1] : DEF[(Number(id) || 0) % DEF.length]);
  }
  // Списки людей, по которым известны теги (там, где на руках только идентификатор или имя)
  function remember(users) {
    if (!Array.isArray(users)) return;
    for (const u of users) {
      if (!u || !u.id) continue;
      people.set(Number(u.id), u.tag || '');
      if (u.display_name) byName.set(u.display_name, Number(u.id));
    }
  }
  const forName = name => (byName.has(name) ? person(byName.get(name)) : null);

  g.AvColor = { person, remember, forName, tagIndex, room: grad(DEF[3]), group: grad(DEF[1]) };
})(typeof window !== 'undefined' ? window : globalThis);
