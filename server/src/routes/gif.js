// «GIF через сервер»: поиск и картинки Klipy для сетей, где сам Klipy закрыт (см. gif.js). Пока переключатель
// в админке выключен, открыт только /config: по нему приложения узнают, что ходить надо напрямую.
const router = require('express').Router();
const dal = require('../dal');
const gif = require('../gif');
const { authMiddleware, signGifTicket, verifyChallengeToken } = require('../auth');

router.get('/config', authMiddleware, async (req, res) => {
  const via = await gif.viaServer();
  res.setHeader('Cache-Control', 'no-store');
  res.json({ via, ticket: via ? signGifTicket(req.user.id) : '' });
});

// Картинка или ролик. Нужны и тем, у кого модуль выключен: присланные GIF видны всем
router.get('/media', async (req, res) => {
  let id;
  try { id = verifyChallengeToken(String(req.query.t || ''), 'gif').id; } catch { return res.status(401).end(); }
  const user = await dal.get('SELECT banned FROM users WHERE id = ?', id);
  if (!user || user.banned) return res.status(401).end();
  if (!(await gif.viaServer())) return res.status(404).end();
  const url = gif.mediaUrl(String(req.query.u || ''));
  if (!url) return res.status(400).end();
  return gif.forward(req, res, url, { media: true });
});

// Поиск, темы и отметка о выбранной GIF. Ключ подставляет сервер, строка запроса уходит как пришла
async function search(req, res, path) {
  if (!(await gif.viaServer()) || !(await gif.isOn())) return res.status(409).json({ error: 'Поиск GIF через сервер выключен' });
  const q = req.originalUrl.indexOf('?');
  return gif.forward(req, res, gif.API + encodeURIComponent(await gif.getKey()) + '/' + path + (q < 0 ? '' : req.originalUrl.slice(q)),
    { body: req.method === 'POST' ? JSON.stringify(req.body || {}) : undefined });
}
for (const path of ['gifs/trending', 'gifs/search', 'gifs/categories']) router.get('/klipy/' + path, authMiddleware, (req, res) => search(req, res, path));
router.post('/klipy/gifs/share/:slug', authMiddleware, (req, res) => search(req, res, 'gifs/share/' + encodeURIComponent(req.params.slug)));

module.exports = router;
